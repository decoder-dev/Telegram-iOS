import Foundation
import UIKit
import AVFoundation
import CoreMedia
import CoreVideo
import SwiftSignalKit
import DeviceModel
import Camera
import TelegramCore
import os.log

private let cameraCaptureLog = OSLog(subsystem: "org.telegram.CameraNeo", category: "Capture")

private enum CaptureInitializationStatus {
    case pending
    case ready
    case failed(CameraRecordingError)
}

private enum CameraLifecycleState: String {
    case idle
    case initializing
    case ready
    case running
    case stopping
    case interrupted
    case error
    case disposing
    case disposed
}

/// Per-recording completion box. Unlike a hot `ValuePipe`, a subscriber that
/// arrives after the terminal result still receives it, and a stop that races
/// decoration prepare cannot lose the event.
private final class RecordingSession {
    let operationId: Int
    private let lock = NSLock()
    private var terminal: VideoCaptureResult?
    private var waiters: [(VideoCaptureResult) -> Void] = []

    init(operationId: Int) {
        self.operationId = operationId
    }

    func complete(_ result: VideoCaptureResult) {
        self.lock.lock()
        guard self.terminal == nil else {
            self.lock.unlock()
            return
        }
        self.terminal = result
        let waiters = self.waiters
        self.waiters.removeAll()
        self.lock.unlock()
        for waiter in waiters {
            waiter(result)
        }
    }

    func subscribe(_ waiter: @escaping (VideoCaptureResult) -> Void) {
        self.lock.lock()
        if let terminal = self.terminal {
            self.lock.unlock()
            waiter(terminal)
            return
        }
        self.waiters.append(waiter)
        self.lock.unlock()
    }

    func signal() -> Signal<VideoCaptureResult, NoError> {
        return Signal { [weak self] subscriber in
            guard let self else {
                subscriber.putCompletion()
                return EmptyDisposable
            }
            self.subscribe { result in
                subscriber.putNext(result)
                subscriber.putCompletion()
            }
            return EmptyDisposable
        }
    }
}

/// Snapshot of owned capture resources. Teardown closures retain this object so
/// cleanup cannot be abandoned if `CameraNeo` deinitializes mid-flight.
private final class CameraNeoTeardownResources {
    let session: AVCaptureSession
    let previewView: CameraPreviewView?
    let secondaryPreviewView: CameraPreviewView?
    private let lock = NSLock()
    var primaryVideoOutput: AVCaptureVideoDataOutput?
    var secondaryVideoOutput: AVCaptureVideoDataOutput?
    var audioOutput: AVCaptureAudioDataOutput?
    var stabilizationObservers: [NSKeyValueObservation]
    var recorder: VideoRecorder?
    var didTearDownSession: Bool
    let lifecycleState: Atomic<CameraLifecycleState>
    let operationId: Int
    let startedAt: CFTimeInterval

    init(
        session: AVCaptureSession,
        previewView: CameraPreviewView?,
        secondaryPreviewView: CameraPreviewView?,
        primaryVideoOutput: AVCaptureVideoDataOutput?,
        secondaryVideoOutput: AVCaptureVideoDataOutput?,
        audioOutput: AVCaptureAudioDataOutput?,
        stabilizationObservers: [NSKeyValueObservation],
        recorder: VideoRecorder?,
        didTearDownSession: Bool,
        lifecycleState: Atomic<CameraLifecycleState>,
        operationId: Int,
        startedAt: CFTimeInterval
    ) {
        self.session = session
        self.previewView = previewView
        self.secondaryPreviewView = secondaryPreviewView
        self.primaryVideoOutput = primaryVideoOutput
        self.secondaryVideoOutput = secondaryVideoOutput
        self.audioOutput = audioOutput
        self.stabilizationObservers = stabilizationObservers
        self.recorder = recorder
        self.didTearDownSession = didTearDownSession
        self.lifecycleState = lifecycleState
        self.operationId = operationId
        self.startedAt = startedAt
    }

    func adoptSessionOwnedState(
        primaryVideoOutput: AVCaptureVideoDataOutput?,
        secondaryVideoOutput: AVCaptureVideoDataOutput?,
        audioOutput: AVCaptureAudioDataOutput?,
        stabilizationObservers: [NSKeyValueObservation],
        didTearDownSession: Bool
    ) {
        self.lock.lock()
        self.primaryVideoOutput = primaryVideoOutput
        self.secondaryVideoOutput = secondaryVideoOutput
        self.audioOutput = audioOutput
        self.stabilizationObservers = stabilizationObservers
        self.didTearDownSession = didTearDownSession
        self.lock.unlock()
    }

    func adoptRecorder(_ recorder: VideoRecorder?) {
        self.lock.lock()
        if self.recorder == nil {
            self.recorder = recorder
        }
        self.lock.unlock()
    }

    func tearDownSessionOnSessionQueue() {
        self.lock.lock()
        self.stabilizationObservers.removeAll()
        if self.primaryVideoOutput != nil || self.secondaryVideoOutput != nil || self.audioOutput != nil {
            self.primaryVideoOutput?.setSampleBufferDelegate(nil, queue: nil)
            self.secondaryVideoOutput?.setSampleBufferDelegate(nil, queue: nil)
            self.audioOutput?.setSampleBufferDelegate(nil, queue: nil)
        } else {
            for output in self.session.outputs {
                (output as? AVCaptureVideoDataOutput)?.setSampleBufferDelegate(nil, queue: nil)
                (output as? AVCaptureAudioDataOutput)?.setSampleBufferDelegate(nil, queue: nil)
            }
        }
        if self.session.isRunning {
            self.session.stopRunning()
        }
        if !self.didTearDownSession {
            self.didTearDownSession = true
            self.session.beginConfiguration()
            for connection in self.session.connections {
                self.session.removeConnection(connection)
            }
            for output in self.session.outputs {
                self.session.removeOutput(output)
            }
            for input in self.session.inputs {
                self.session.removeInput(input)
            }
            self.session.commitConfiguration()
        }
        self.primaryVideoOutput = nil
        self.secondaryVideoOutput = nil
        self.audioOutput = nil
        self.lock.unlock()
        let elapsedMs = Int((CACurrentMediaTime() - self.startedAt) * 1000.0)
        let _ = self.lifecycleState.swap(.disposed)
        Logger.shared.log("CameraNeo", "opId=\(self.operationId) disposing -> disposed elapsedMs=\(elapsedMs)")
    }

    func detachPreviewLayersOnMain() {
        dispatchPrecondition(condition: .onQueue(.main))
        self.previewView?.invalidate()
        self.secondaryPreviewView?.invalidate()
    }

    func cancelRecorderOnMediaQueue() {
        self.lock.lock()
        let recorder = self.recorder
        self.recorder = nil
        self.lock.unlock()
        recorder?.cancel()
    }
}

final class CameraNeo: NSObject, CameraProtocol {
    private let configuration: Camera.Configuration
    private let useMultiCam: Bool
    private let roundVideoMode: NeoCameraImpl.RoundVideoMode
    private let log: ((String) -> Void)?
    private let previewView: CameraPreviewView?
    private let secondaryPreviewView: CameraPreviewView?
    private let previewLayer: AVCaptureVideoPreviewLayer?
    private let secondaryPreviewLayer: AVCaptureVideoPreviewLayer?

    private let sessionQueue = DispatchQueue(label: "Camera.Session", qos: .userInitiated)
    private let mediaQueue = DispatchQueue(label: "Camera.Media", qos: .userInitiated)
    private let sessionQueueKey = DispatchSpecificKey<Void>()
    private let mediaQueueKey = DispatchSpecificKey<Void>()

    private let session: AVCaptureSession
    private var wantsRunning = false
    private var isConfigured = false
    private let isInvalidatedFlag = Atomic<Bool>(value: false)
    private var isInvalidated: Bool {
        get {
            return self.isInvalidatedFlag.with { $0 }
        }
        set {
            let _ = self.isInvalidatedFlag.modify { _ in newValue }
        }
    }
    private var didTearDownSession = false
    private let lifecycleState = Atomic<CameraLifecycleState>(value: .idle)
    private let lifecycleOperationId = Atomic<Int>(value: 0)
    private let lifecycleEnteredAt = Atomic<CFTimeInterval>(value: CACurrentMediaTime())
    private let pendingTeardownResources = Atomic<CameraNeoTeardownResources?>(value: nil)

    private var backDevice: AVCaptureDevice?
    private var frontDevice: AVCaptureDevice?
    private var singleVideoInput: AVCaptureDeviceInput?
    private var backVideoInput: AVCaptureDeviceInput?
    private var frontVideoInput: AVCaptureDeviceInput?
    private var audioInput: AVCaptureDeviceInput?

    private var primaryVideoOutput: AVCaptureVideoDataOutput?
    private var secondaryVideoOutput: AVCaptureVideoDataOutput?
    private var audioOutput: AVCaptureAudioDataOutput?
    private var stabilizationObservers: [NSKeyValueObservation] = []
    private let secondaryVideoOutputIdentity = Atomic<ObjectIdentifier?>(value: nil)
    private let audioOutputIdentity = Atomic<ObjectIdentifier?>(value: nil)

    private var singleFramesEnabled = true
    private var singleMediaPosition: Camera.Position
    private var recordingOrientation: AVCaptureVideoOrientation = .portrait

    private var frameProcessor: RoundVideoFrameProcessor?
    private var recorder: VideoRecorder?
    private let recordingActive = Atomic<Bool>(value: false)
    private let recordingStopRequested = Atomic<Bool>(value: false)
    private let recordingDuration = Atomic<Double>(value: 0.0)
    private let singleCameraSwitchGeneration = Atomic<Int>(value: 0)
    private let recordingSession = Atomic<RecordingSession?>(value: nil)
    private let recordingOperationId = Atomic<Int>(value: 0)
    private let captureInitializationStatus = Atomic<CaptureInitializationStatus>(value: .pending)

    private var mainVideoOutput: CameraVideoOutput?
    private var additionalVideoOutput: CameraVideoOutput?

    private let positionValue: Atomic<Camera.Position>
    private let positionPromise: ValuePromise<Camera.Position>
    private let flashModePromise = ValuePromise<Camera.FlashMode>(.off)
    private let hasTorchPromise = ValuePromise<Bool>(false)
    private let isFlashActivePromise = ValuePromise<Bool>(false)
    private let transitionImagePromise = ValuePromise<UIImage?>(nil)
    private let modeChangePromise = ValuePromise<Camera.ModeChange>(.none)

    let metrics: Camera.Metrics

    init(
        configuration: Camera.Configuration,
        previewView: CameraPreviewView?,
        secondaryPreviewView: CameraPreviewView?,
        useMultiCam: Bool,
        roundVideoMode: NeoCameraImpl.RoundVideoMode,
        log: ((String) -> Void)?
    ) {
        self.configuration = configuration
        self.previewView = previewView
        self.secondaryPreviewView = secondaryPreviewView
        self.useMultiCam = useMultiCam
        self.roundVideoMode = roundVideoMode
        self.log = log
        self.singleMediaPosition = configuration.position
        self.positionValue = Atomic<Camera.Position>(value: configuration.position)
        self.positionPromise = ValuePromise<Camera.Position>(configuration.position)
        self.metrics = Camera.Metrics(model: DeviceModel.current)

        if useMultiCam, #available(iOS 13.0, *) {
            self.session = AVCaptureMultiCamSession()
        } else {
            self.session = AVCaptureSession()
        }

        // Capture preview layers on the main thread once. sessionQueue must never
        // touch UIView.layer (`videoPreviewLayer`) afterwards.
        if Thread.isMainThread {
            self.previewLayer = previewView?.videoPreviewLayer
            self.secondaryPreviewLayer = secondaryPreviewView?.videoPreviewLayer
        } else {
            var capturedPreviewLayer: AVCaptureVideoPreviewLayer?
            var capturedSecondaryPreviewLayer: AVCaptureVideoPreviewLayer?
            DispatchQueue.main.sync {
                capturedPreviewLayer = previewView?.videoPreviewLayer
                capturedSecondaryPreviewLayer = secondaryPreviewView?.videoPreviewLayer
            }
            self.previewLayer = capturedPreviewLayer
            self.secondaryPreviewLayer = capturedSecondaryPreviewLayer
        }

        super.init()

        self.session.usesApplicationAudioSession = true
        self.session.automaticallyConfiguresApplicationAudioSession = false

        self.sessionQueue.setSpecific(key: self.sessionQueueKey, value: ())
        self.mediaQueue.setSpecific(key: self.mediaQueueKey, value: ())
        self.previewView?.setSession(self.session, automaticallyConnect: !useMultiCam)
        if useMultiCam {
            self.secondaryPreviewView?.setSession(self.session, automaticallyConnect: false)
        }

        NotificationCenter.default.addObserver(
            self,
            selector: #selector(self.sessionRuntimeError(_:)),
            name: .AVCaptureSessionRuntimeError,
            object: self.session
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(self.sessionWasInterrupted(_:)),
            name: .AVCaptureSessionWasInterrupted,
            object: self.session
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(self.sessionInterruptionEnded(_:)),
            name: .AVCaptureSessionInterruptionEnded,
            object: self.session
        )
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(self.sessionDidStartRunning(_:)),
            name: .AVCaptureSessionDidStartRunning,
            object: self.session
        )

        self.transitionLifecycle(to: .initializing)
        self.sessionQueue.async { [weak self] in
            self?.configureSession()
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)

        let state = self.lifecycleState.with { $0 }
        if state == .disposed {
            return
        }
        if state == .disposing {
            // stopCapture already scheduled teardown without reading queue-owned
            // state on the caller thread. deinit is exclusive, so snapshot now
            // in case sessionQueue/mediaQueue have not yet adopted live outputs.
            if let resources = self.pendingTeardownResources.with({ $0 }) {
                resources.adoptSessionOwnedState(
                    primaryVideoOutput: self.primaryVideoOutput,
                    secondaryVideoOutput: self.secondaryVideoOutput,
                    audioOutput: self.audioOutput,
                    stabilizationObservers: self.stabilizationObservers,
                    didTearDownSession: self.didTearDownSession
                )
                resources.adoptRecorder(self.recorder)
            }
            return
        }

        // Never invalidate preview layers, and never wait on sessionQueue or
        // mediaQueue, from deinit. Capture owned resources and run the same
        // async teardown as stopCapture(invalidate: true).
        let _ = self.beginDisposingTransition()
        let resources = self.makeTeardownResources(snapshotQueueOwnedState: true)
        let _ = self.pendingTeardownResources.swap(resources)
        self.scheduleInvalidatingTeardown(resources: resources, captureLiveOutputsOnSessionQueue: false)
    }

    func startCapture() {
        self.sessionQueue.async { [weak self] in
            guard let self, self.canMutateSession() else {
                return
            }
            self.wantsRunning = true
            if !self.isConfigured {
                self.configureSession()
            }
            if self.canMutateSession(), self.isConfigured && !self.session.isRunning {
                self.session.startRunning()
                self.transitionLifecycle(to: .running)
            }
        }
    }

    func stopCapture(invalidate: Bool) {
        if invalidate {
            guard self.beginDisposingTransition() else {
                return
            }
            // Do not read sessionQueue/mediaQueue-owned properties on the caller
            // thread. sessionQueue adopts outputs/observers; mediaQueue adopts
            // the recorder. sessionQueue is serialized after in-flight work.
            let resources = self.makeTeardownResources(snapshotQueueOwnedState: false)
            let _ = self.pendingTeardownResources.swap(resources)
            self.scheduleInvalidatingTeardown(resources: resources, captureLiveOutputsOnSessionQueue: true)
        } else {
            self.sessionQueue.async { [weak self] in
                guard let self, self.canMutateSession() else {
                    return
                }
                self.transitionLifecycle(to: .stopping)
                self.wantsRunning = false
                if self.session.isRunning {
                    self.session.stopRunning()
                }
                if self.canMutateSession() {
                    self.transitionLifecycle(to: self.isConfigured ? .ready : .idle)
                }
            }
        }
    }

    private func canMutateSession() -> Bool {
        let state = self.lifecycleState.with { $0 }
        return !self.isInvalidated && state != .disposing && state != .disposed
    }

    @discardableResult
    private func beginDisposingTransition() -> Bool {
        var started = false
        var previous = CameraLifecycleState.idle
        let _ = self.lifecycleState.modify { current in
            previous = current
            if current == .disposing || current == .disposed {
                return current
            }
            started = true
            return .disposing
        }
        if started {
            self.isInvalidated = true
            let opId = self.lifecycleOperationId.modify { $0 + 1 }
            self.logLifecycle(opId: opId, from: previous, to: .disposing)
        }
        return started
    }

    private func transitionLifecycle(to next: CameraLifecycleState) {
        var previous = CameraLifecycleState.idle
        var changed = false
        let _ = self.lifecycleState.modify { current in
            previous = current
            if current == next || current == .disposing || current == .disposed {
                return current
            }
            changed = true
            return next
        }
        if changed {
            let opId = self.lifecycleOperationId.with { $0 }
            self.logLifecycle(opId: opId, from: previous, to: next)
        }
    }

    private func logLifecycle(opId: Int, from: CameraLifecycleState, to: CameraLifecycleState) {
        let now = CACurrentMediaTime()
        let previousEnteredAt = self.lifecycleEnteredAt.swap(now)
        let elapsedMs = Int((now - previousEnteredAt) * 1000.0)
        let message = "opId=\(opId) \(from.rawValue) -> \(to.rawValue) elapsedMs=\(elapsedMs)"
        Logger.shared.log("CameraNeo", message)
        self.log?(message)
    }

    private func makeTeardownResources(snapshotQueueOwnedState: Bool) -> CameraNeoTeardownResources {
        return CameraNeoTeardownResources(
            session: self.session,
            previewView: self.previewView,
            secondaryPreviewView: self.secondaryPreviewView,
            primaryVideoOutput: snapshotQueueOwnedState ? self.primaryVideoOutput : nil,
            secondaryVideoOutput: snapshotQueueOwnedState ? self.secondaryVideoOutput : nil,
            audioOutput: snapshotQueueOwnedState ? self.audioOutput : nil,
            stabilizationObservers: snapshotQueueOwnedState ? self.stabilizationObservers : [],
            recorder: snapshotQueueOwnedState ? self.recorder : nil,
            didTearDownSession: snapshotQueueOwnedState ? self.didTearDownSession : false,
            lifecycleState: self.lifecycleState,
            operationId: self.lifecycleOperationId.with { $0 },
            startedAt: CACurrentMediaTime()
        )
    }

    private func scheduleInvalidatingTeardown(resources: CameraNeoTeardownResources, captureLiveOutputsOnSessionQueue: Bool) {
        let sessionQueue = self.sessionQueue
        let mediaQueue = self.mediaQueue
        sessionQueue.async { [weak self] in
            if captureLiveOutputsOnSessionQueue, let self {
                resources.adoptSessionOwnedState(
                    primaryVideoOutput: self.primaryVideoOutput,
                    secondaryVideoOutput: self.secondaryVideoOutput,
                    audioOutput: self.audioOutput,
                    stabilizationObservers: self.stabilizationObservers,
                    didTearDownSession: self.didTearDownSession
                )
                self.wantsRunning = false
                self.isInvalidated = true
                self.stabilizationObservers.removeAll()
            }
            resources.tearDownSessionOnSessionQueue()
            if let self {
                self.wantsRunning = false
                self.isInvalidated = true
                self.didTearDownSession = true
                self.isConfigured = false
                self.primaryVideoOutput = nil
                self.secondaryVideoOutput = nil
                self.audioOutput = nil
                self.stabilizationObservers.removeAll()
                let _ = self.secondaryVideoOutputIdentity.modify { _ in nil }
                let _ = self.audioOutputIdentity.modify { _ in nil }
                self.singleVideoInput = nil
                self.backVideoInput = nil
                self.frontVideoInput = nil
                self.audioInput = nil
                self.backDevice = nil
                self.frontDevice = nil
            }
            DispatchQueue.main.async {
                resources.detachPreviewLayersOnMain()
            }
        }
        mediaQueue.async { [weak self] in
            if let self {
                resources.adoptRecorder(self.recorder)
            }
            resources.cancelRecorderOnMediaQueue()
            self?.recorder = nil
            self?.frameProcessor = nil
            self?.mainVideoOutput = nil
            self?.additionalVideoOutput = nil
            let _ = self?.recordingActive.modify { _ in false }
            let _ = self?.recordingStopRequested.modify { _ in false }
            self?.recordingSession.with({ $0 })?.complete(.failed)
        }
    }

    var position: Signal<Camera.Position, NoError> {
        return self.positionPromise.get()
    }

    func togglePosition() {
        let currentPosition = self.positionValue.with { $0 }
        self.setPosition(currentPosition == .front ? .back : .front)
    }

    func setPosition(_ position: Camera.Position) {
        let previousPosition = self.positionValue.swap(position)
        guard previousPosition != position else {
            return
        }

        let switchGeneration = self.useMultiCam ? 0 : self.singleCameraSwitchGeneration.modify { $0 + 1 }

        self.modeChangePromise.set(.position)
        self.positionPromise.set(position)
        self.mediaQueue.async { [weak self] in
            guard let self else {
                return
            }
            if !self.useMultiCam {
                self.recorder?.beginSingleCameraSwitch(
                    generation: switchGeneration,
                    from: previousPosition,
                    to: position
                )
            }
            self.recorder?.beginPositionChange(to: position)
            if !self.useMultiCam {
                self.singleFramesEnabled = false
            }
        }

        self.sessionQueue.async { [weak self] in
            guard let self, self.isConfigured, self.canMutateSession() else {
                return
            }
            if previousPosition == .back, position == .front, let backDevice = self.backDevice {
                self.withLockedDevice(backDevice) { device in
                    if device.isTorchModeSupported(.off) {
                        device.torchMode = .off
                    }
                }
            }
            if self.useMultiCam {
                self.updateActiveDeviceState()
            } else {
                self.switchSingleCamera(to: position, generation: switchGeneration)
            }
            self.sessionQueue.asyncAfter(deadline: .now() + 0.2) { [weak self] in
                guard let self, self.canMutateSession() else {
                    return
                }
                self.modeChangePromise.set(.none)
            }
        }
    }

    func setDualCameraEnabled(_ enabled: Bool) {
    }

    func setCaptureMode(_ mode: CameraCaptureMode) -> Signal<Void, NoError> {
        return .single(Void())
    }

    func setZoomScale(_ zoomScale: CGFloat) {
    }

    func startRecording(captureMode: CameraCaptureMode) -> Signal<CameraRecordingData, CameraRecordingError> {
        return self.startRecording()
    }

    func beginExposureTargetBiasChange() {
    }

    func setExposureTargetBias(_ bias: CGFloat) {
    }

    func endExposureTargetBiasChange() {
    }

    func setCaptureOrientation(_ orientation: CameraVideoOrientation?) {
    }

    func takePhoto() -> Signal<PhotoCaptureResult, NoError> {
        return .complete()
    }

    var activeRecordingDuration: Double {
        guard self.recordingActive.with({ $0 }) else {
            return 0.0
        }
        return self.recordingDuration.with { $0 }
    }

    func startRecording() -> Signal<CameraRecordingData, CameraRecordingError> {
        guard self.configuration.isRoundVideo else {
            return .complete()
        }
        if case let .failed(error) = self.captureInitializationStatus.with({ $0 }) {
            return .fail(error)
        }

        var wasActive = false
        let _ = self.recordingActive.modify { current in
            wasActive = current
            return true
        }
        guard !wasActive else {
            return .complete()
        }
        let _ = self.recordingStopRequested.modify { _ in false }

        let outputUrl = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString).appendingPathExtension("mp4")
        let orientation: AVCaptureVideoOrientation
        if cameraRecordsRoundVideoInPreviewOrientation {
            orientation = self.previewView?.captureOrientation ?? .portrait
        } else {
            orientation = .portrait
        }
        let _ = self.recordingDuration.modify { _ in 0.0 }
        self.transitionImagePromise.set(nil)

        let recordingOpId = self.recordingOperationId.modify { $0 + 1 }
        let recordingSession = RecordingSession(operationId: recordingOpId)
        let _ = self.recordingSession.swap(recordingSession)

        return Signal { [weak self] subscriber in
            guard let self else {
                subscriber.putCompletion()
                return EmptyDisposable
            }

            let subscriberActive = Atomic<Bool>(value: true)
            let recordingPrepared = Atomic<Bool>(value: false)
            let beginRecording: (RoundVideoDecorationResources?) -> Void = { [weak self] decorationResources in
                guard let self else {
                    recordingSession.complete(.failed)
                    return
                }
                self.mediaQueue.async { [weak self] in
                    guard let self else {
                        recordingSession.complete(.failed)
                        return
                    }
                    // Decoration preparation may finish after a stop and a new press.
                    guard self.recordingSession.with({ $0 }) === recordingSession else {
                        recordingSession.complete(.failed)
                        if subscriberActive.swap(false) {
                            subscriber.putCompletion()
                        }
                        return
                    }
                    if self.recordingStopRequested.with({ $0 }) || !self.recordingActive.with({ $0 }) {
                        let _ = self.recordingActive.modify { _ in false }
                        let _ = self.recordingStopRequested.modify { _ in false }
                        recordingSession.complete(.failed)
                        if subscriberActive.swap(false) {
                            subscriber.putCompletion()
                        }
                        return
                    }
                    if case let .failed(error) = self.captureInitializationStatus.with({ $0 }) {
                        let _ = self.recordingActive.modify { _ in false }
                        let _ = self.recordingStopRequested.modify { _ in false }
                        recordingSession.complete(.failed)
                        if subscriberActive.swap(false) {
                            subscriber.putError(error)
                        }
                        return
                    }

                    let processor: RoundVideoFrameProcessor
                    if let current = self.frameProcessor {
                        processor = current
                    } else if let decorationResources, let current = RoundVideoFrameProcessor(mediaQueue: self.mediaQueue, decorationResources: decorationResources, mode: self.roundVideoMode) {
                        self.frameProcessor = current
                        processor = current
                    } else {
                        guard let current = RoundVideoFrameProcessor(mediaQueue: self.mediaQueue, decorationResources: nil, mode: self.roundVideoMode) else {
                            let _ = self.recordingActive.modify { _ in false }
                            let _ = self.recordingStopRequested.modify { _ in false }
                            recordingSession.complete(.failed)
                            if subscriberActive.swap(false) {
                                subscriber.putError(.videoRecorderInitializationError)
                            }
                            return
                        }
                        self.frameProcessor = current
                        processor = current
                    }

                    self.recordingOrientation = orientation
                    let recorder = VideoRecorder(
                        mediaQueue: self.mediaQueue,
                        processor: processor,
                        url: outputUrl,
                        hasAudio: self.configuration.audio,
                        initialPosition: self.positionValue.with { $0 },
                        mode: self.roundVideoMode,
                        usesMultiCam: self.useMultiCam,
                        log: self.log,
                        durationUpdated: { [weak self] duration in
                            guard let self else {
                                return
                            }
                            let _ = self.recordingDuration.modify { _ in duration }
                        },
                        transitionImageUpdated: { [weak self] image in
                            self?.transitionImagePromise.set(image)
                        },
                        runtimeFailure: { error in
                            let wasActive = subscriberActive.swap(false)
                            if wasActive {
                                subscriber.putError(error)
                            }
                        },
                        completion: { [weak self] result in
                            if let self, self.recordingSession.with({ $0 }) === recordingSession {
                                self.recorder = nil
                                let _ = self.recordingActive.modify { _ in false }
                                let _ = self.recordingStopRequested.modify { _ in false }
                            }
                            switch result {
                            case let .success(url, thumbnail, duration, positionChangeTimestamps):
                                recordingSession.complete(.finished(
                                    main: VideoCaptureResult.Result(
                                        path: url.path,
                                        thumbnail: thumbnail ?? UIImage(),
                                        isMirrored: false,
                                        dimensions: CGSize(width: RoundVideoFrameProcessor.outputWidth, height: RoundVideoFrameProcessor.outputHeight)
                                    ),
                                    additional: nil,
                                    duration: duration,
                                    positionChangeTimestamps: positionChangeTimestamps.map { ($0.0 == .front, $0.1) },
                                    captureTimestamp: CACurrentMediaTime()
                                ))
                            case .failed:
                                recordingSession.complete(.failed)
                            }
                        }
                    )
                    self.recorder = recorder
                    let _ = recordingPrepared.modify { _ in true }
                    if self.recordingStopRequested.with({ $0 }) {
                        recorder.stop()
                    }
                }
            }

            RoundVideoDecorationProvider.shared.prepare(completion: beginRecording)

            let timer = SwiftSignalKit.Timer(timeout: 0.09, repeat: true, completion: { [weak self] in
                guard let self, subscriberActive.with({ $0 }), recordingPrepared.with({ $0 }) else {
                    return
                }
                subscriber.putNext(CameraRecordingData(
                    duration: self.recordingDuration.with { $0 },
                    filePath: outputUrl.path
                ))
            }, queue: Queue.mainQueue())
            timer.start()

            return ActionDisposable {
                let _ = subscriberActive.modify { _ in false }
                timer.invalidate()
            }
        }
    }

    func stopRecording() -> Signal<VideoCaptureResult, NoError> {
        guard self.recordingActive.with({ $0 }) else {
            if let recordingSession = self.recordingSession.with({ $0 }) {
                return recordingSession.signal()
            }
            return .complete()
        }
        let _ = self.recordingStopRequested.modify { _ in true }
        let recordingSession: RecordingSession
        if let current = self.recordingSession.with({ $0 }) {
            recordingSession = current
        } else {
            recordingSession = RecordingSession(operationId: self.recordingOperationId.with { $0 })
            let _ = self.recordingSession.swap(recordingSession)
        }
        // Subscribe before recorder.stop() so a terminal result that already
        // arrived is delivered immediately, and a later result cannot be lost.
        self.log?("stop requested opId=\(recordingSession.operationId)")
        let resultSignal = recordingSession.signal()
        self.mediaQueue.async { [weak self] in
            guard let self, self.recordingSession.with({ $0 }) === recordingSession else {
                recordingSession.complete(.failed)
                return
            }
            if let recorder = self.recorder {
                recorder.stop()
            } else {
                // Prepare is still in flight, or the recorder never started.
                // Fail the session now so stopRecording cannot hang; beginRecording
                // observes recordingStopRequested and will not create a recorder.
                let _ = self.recordingActive.modify { _ in false }
                recordingSession.complete(.failed)
            }
        }
        return resultSignal
    }

    func focus(at point: CGPoint, autoFocus: Bool) {
        self.sessionQueue.async { [weak self] in
            guard let self, self.canMutateSession(), let device = self.activeDevice else {
                return
            }
            self.withLockedDevice(device) { device in
                let focusMode: AVCaptureDevice.FocusMode = autoFocus ? .continuousAutoFocus : .autoFocus
                let exposureMode: AVCaptureDevice.ExposureMode = autoFocus ? .continuousAutoExposure : .autoExpose
                if device.isFocusPointOfInterestSupported && device.isFocusModeSupported(focusMode) {
                    device.focusPointOfInterest = point
                    device.focusMode = focusMode
                }
                if device.isExposurePointOfInterestSupported && device.isExposureModeSupported(exposureMode) {
                    device.exposurePointOfInterest = point
                    device.exposureMode = exposureMode
                }
                device.isSubjectAreaChangeMonitoringEnabled = true
            }
        }
    }

    func setFps(_ fps: Double) {
        self.sessionQueue.async { [weak self] in
            guard let self, self.canMutateSession() else {
                return
            }
            self.session.beginConfiguration()
            if self.useMultiCam {
                if let backDevice = self.backDevice, let backVideoInput = self.backVideoInput {
                    self.configureFrameRate(fps, device: backDevice, input: backVideoInput)
                }
                if let frontDevice = self.frontDevice, let frontVideoInput = self.frontVideoInput {
                    self.configureFrameRate(fps, device: frontDevice, input: frontVideoInput)
                }
            } else if let activeDevice = self.activeDevice, let singleVideoInput = self.singleVideoInput {
                self.configureFrameRate(fps, device: activeDevice, input: singleVideoInput)
            }
            self.session.commitConfiguration()
            self.configureVideoStabilization()
        }
    }

    func setFlashMode(_ flashMode: Camera.FlashMode) {
        self.flashModePromise.set(flashMode)
    }

    func setZoomLevel(_ zoomLevel: CGFloat) {
        self.updateZoom { device in
            return 1.0 + zoomLevel
        }
    }

    func setZoomDelta(_ zoomDelta: CGFloat) {
        self.updateZoom { device in
            return device.videoZoomFactor * zoomDelta
        }
    }

    func rampZoom(_ zoomLevel: CGFloat, rate: CGFloat) {
        self.sessionQueue.async { [weak self] in
            guard let self, self.canMutateSession(), let device = self.activeDevice else {
                return
            }
            self.withLockedDevice(device) { device in
                device.ramp(toVideoZoomFactor: self.clampedZoom(zoomLevel, device: device), withRate: Float(rate))
            }
        }
    }

    func setTorchActive(_ active: Bool) {
        self.sessionQueue.async { [weak self] in
            guard let self, self.canMutateSession(), let device = self.activeDevice else {
                return
            }
            var effectiveActive = false
            self.withLockedDevice(device) { device in
                let mode: AVCaptureDevice.TorchMode = active ? .on : .off
                if device.isTorchModeSupported(mode) {
                    device.torchMode = mode
                    effectiveActive = active
                }
            }
            self.isFlashActivePromise.set(effectiveActive)
        }
    }

    var hasTorch: Signal<Bool, NoError> {
        return self.hasTorchPromise.get()
    }

    var isFlashActive: Signal<Bool, NoError> {
        return self.isFlashActivePromise.get()
    }

    var flashMode: Signal<Camera.FlashMode, NoError> {
        return self.flashModePromise.get()
    }

    func setMainVideoOutput(_ output: CameraVideoOutput?) {
        self.mediaQueue.async { [weak self] in
            self?.mainVideoOutput = output
        }
    }

    func setAdditionalVideoOutput(_ output: CameraVideoOutput?) {
        self.mediaQueue.async { [weak self] in
            self?.additionalVideoOutput = output
        }
    }

    func attachSimplePreviewView(_ view: CameraSimplePreviewView) {
    }

    var detectedCodes: Signal<[CameraCode], NoError> {
        return .never()
    }

    var audioLevel: Signal<Float, NoError> {
        return .never()
    }

    var transitionImage: Signal<UIImage?, NoError> {
        return self.transitionImagePromise.get()
    }

    var modeChange: Signal<Camera.ModeChange, NoError> {
        return self.modeChangePromise.get()
    }

    private var activeDevice: AVCaptureDevice? {
        if self.positionValue.with({ $0 }) == .front {
            return self.frontDevice
        } else {
            return self.backDevice
        }
    }

    private func configureSession() {
        dispatchPrecondition(condition: .onQueue(self.sessionQueue))
        guard !self.isConfigured, self.canMutateSession() else {
            return
        }
        self.transitionLifecycle(to: .initializing)
        self.didTearDownSession = false

        self.session.beginConfiguration()
        self.session.sessionPreset = .inputPriority
        var videoConfigured: Bool
        if self.useMultiCam {
            videoConfigured = self.configureMultiCamVideo()
        } else {
            videoConfigured = self.configureSingleCameraVideo(position: self.positionValue.with { $0 }, addOutput: true)
        }
        let audioConfigured = !self.configuration.audio || self.configureAudio()
        if !audioConfigured {
            // The camera fails as before; the route says which audio device was in it (#288).
            self.log?("audio input not configured: \(CameraAudioRoute.current.description)")
        }
        self.session.commitConfiguration()
        self.configureVideoStabilization()
        if videoConfigured && self.useMultiCam {
            videoConfigured = self.configureSupportedMultiCamCosts()
        }
        self.logCaptureState(reason: "configured")

        self.isConfigured = videoConfigured && audioConfigured
        if self.isConfigured {
            self.transitionLifecycle(to: .ready)
        } else {
            self.transitionLifecycle(to: .error)
        }
        let initializationStatus: CaptureInitializationStatus
        if !videoConfigured {
            initializationStatus = .failed(.videoRecorderInitializationError)
        } else if !audioConfigured {
            initializationStatus = .failed(.audioInitializationError)
        } else {
            initializationStatus = .ready
        }
        let _ = self.captureInitializationStatus.modify { _ in initializationStatus }
        if !self.isConfigured {
            self.tearDownSession()
            if case let .failed(error) = initializationStatus {
                self.mediaQueue.async { [weak self] in
                    self?.recorder?.failInitialization(error)
                }
            }
        }
        if !self.canMutateSession() {
            self.tearDownSession()
            return
        }
        self.updateActiveDeviceState()
        DispatchQueue.main.async { [weak self] in
            self?.previewView?.updateOrientation()
            self?.secondaryPreviewView?.updateOrientation()
        }
    }

    private func configureSingleCameraVideo(position: Camera.Position, addOutput: Bool) -> Bool {
        guard let device = self.makeVideoDevice(position: position) else {
            return false
        }
        guard self.configureCaptureFormat(device: device) else {
            return false
        }

        let videoInput: AVCaptureDeviceInput
        do {
            videoInput = try AVCaptureDeviceInput(device: device)
        } catch {
            return false
        }
        guard self.session.canAddInput(videoInput) else {
            return false
        }
        self.session.addInput(videoInput)
        self.configureFrameRate(roundVideoCaptureFrameRate, device: device, input: videoInput)

        if addOutput {
            guard let output = self.makeVideoOutput(), self.session.canAddOutput(output) else {
                self.session.removeInput(videoInput)
                return false
            }
            self.session.addOutput(output)
            self.primaryVideoOutput = output
        }

        self.singleVideoInput = videoInput
        if position == .front {
            self.frontDevice = device
        } else {
            self.backDevice = device
        }
        return true
    }

    private func configureMultiCamVideo() -> Bool {
        guard #available(iOS 13.0, *),
              let multiCamSession = self.session as? AVCaptureMultiCamSession,
              let backDevice = self.makeVideoDevice(position: .back),
              let frontDevice = self.makeVideoDevice(position: .front) else {
            return false
        }
        guard self.configureCaptureFormat(device: backDevice), self.configureCaptureFormat(device: frontDevice) else {
            return false
        }

        guard let backInput = try? AVCaptureDeviceInput(device: backDevice),
              let frontInput = try? AVCaptureDeviceInput(device: frontDevice),
              multiCamSession.canAddInput(backInput),
              multiCamSession.canAddInput(frontInput),
              let backOutput = self.makeVideoOutput(),
              let frontOutput = self.makeVideoOutput(),
              multiCamSession.canAddOutput(backOutput),
              multiCamSession.canAddOutput(frontOutput) else {
            return false
        }

        multiCamSession.addInputWithNoConnections(backInput)
        multiCamSession.addInputWithNoConnections(frontInput)
        self.configureFrameRate(roundVideoCaptureFrameRate, device: backDevice, input: backInput)
        self.configureFrameRate(roundVideoCaptureFrameRate, device: frontDevice, input: frontInput)
        multiCamSession.addOutputWithNoConnections(backOutput)
        multiCamSession.addOutputWithNoConnections(frontOutput)

        guard self.connectVideo(
            input: backInput,
            output: backOutput,
            previewLayer: self.previewLayer,
            mirrored: false
        ), self.connectVideo(
            input: frontInput,
            output: frontOutput,
            previewLayer: self.secondaryPreviewLayer,
            mirrored: true
        ) else {
            return false
        }

        self.backDevice = backDevice
        self.frontDevice = frontDevice
        self.backVideoInput = backInput
        self.frontVideoInput = frontInput
        self.primaryVideoOutput = backOutput
        self.secondaryVideoOutput = frontOutput
        let _ = self.secondaryVideoOutputIdentity.modify { _ in ObjectIdentifier(frontOutput) }
        return true
    }

    @available(iOS 13.0, *)
    private func connectVideo(
        input: AVCaptureDeviceInput,
        output: AVCaptureVideoDataOutput,
        previewLayer: AVCaptureVideoPreviewLayer?,
        mirrored: Bool
    ) -> Bool {
        let videoPorts = input.ports.filter { $0.mediaType == .video }
        guard !videoPorts.isEmpty else {
            return false
        }

        let outputConnection = AVCaptureConnection(inputPorts: videoPorts, output: output)
        outputConnection.automaticallyAdjustsVideoMirroring = false
        if outputConnection.isVideoMirroringSupported {
            outputConnection.isVideoMirrored = false
        }
        guard self.session.canAddConnection(outputConnection) else {
            return false
        }
        self.session.addConnection(outputConnection)

        if let previewLayer, let port = videoPorts.first {
            let previewConnection = AVCaptureConnection(inputPort: port, videoPreviewLayer: previewLayer)
            previewConnection.automaticallyAdjustsVideoMirroring = false
            if previewConnection.isVideoMirroringSupported {
                previewConnection.isVideoMirrored = mirrored
            }
            guard self.session.canAddConnection(previewConnection) else {
                return false
            }
            self.session.addConnection(previewConnection)
        }
        return true
    }

    // The log lines name no device: its name can carry the owner's (the route's port types are logged instead, #288).
    private func configureAudio() -> Bool {
        guard let audioDevice = AVCaptureDevice.default(for: .audio) else {
            self.log?("audio input: no audio capture device")
            return false
        }
        let input: AVCaptureDeviceInput
        do {
            input = try AVCaptureDeviceInput(device: audioDevice)
        } catch {
            // The domain and code only: an AVFoundation error's user info can describe the device.
            let nsError = error as NSError
            self.log?("audio input: not opened (\(nsError.domain) \(nsError.code))")
            return false
        }
        let output = AVCaptureAudioDataOutput()
        output.setSampleBufferDelegate(self, queue: self.mediaQueue)

        if self.useMultiCam, #available(iOS 13.0, *), let multiCamSession = self.session as? AVCaptureMultiCamSession {
            guard multiCamSession.canAddInput(input), multiCamSession.canAddOutput(output) else {
                self.log?("audio input: not added (canAddInput \(multiCamSession.canAddInput(input)), canAddOutput \(multiCamSession.canAddOutput(output)))")
                return false
            }
            multiCamSession.addInputWithNoConnections(input)
            multiCamSession.addOutputWithNoConnections(output)
            let audioPorts = input.ports.filter { $0.mediaType == .audio }
            guard !audioPorts.isEmpty else {
                self.log?("audio input: no audio ports")
                return false
            }
            let connection = AVCaptureConnection(inputPorts: audioPorts, output: output)
            guard multiCamSession.canAddConnection(connection) else {
                self.log?("audio input: not connected (\(audioPorts.count) audio ports)")
                return false
            }
            multiCamSession.addConnection(connection)
        } else {
            guard self.session.canAddInput(input), self.session.canAddOutput(output) else {
                self.log?("audio input: not added (canAddInput \(self.session.canAddInput(input)), canAddOutput \(self.session.canAddOutput(output)))")
                return false
            }
            self.session.addInput(input)
            self.session.addOutput(output)
        }

        self.audioInput = input
        self.audioOutput = output
        let _ = self.audioOutputIdentity.modify { _ in ObjectIdentifier(output) }
        return true
    }

    private func makeVideoOutput() -> AVCaptureVideoDataOutput? {
        let output = AVCaptureVideoDataOutput()
        let formats = output.availableVideoPixelFormatTypes
        let pixelFormat: OSType
        if formats.contains(kCVPixelFormatType_420YpCbCr8BiPlanarFullRange) {
            pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        } else if formats.contains(kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) {
            pixelFormat = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        } else {
            return nil
        }
        output.videoSettings = [
            kCVPixelBufferPixelFormatTypeKey as String: pixelFormat
        ]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: self.mediaQueue)
        return output
    }

    private func makeVideoDevice(position: Camera.Position) -> AVCaptureDevice? {
        if let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position) {
            return device
        }
        return AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .builtInTrueDepthCamera],
            mediaType: .video,
            position: position
        ).devices.first
    }

    private func configureCaptureFormat(device: AVCaptureDevice) -> Bool {
        guard let selectedFormat = roundVideoCaptureFormat(for: device, requiresMultiCam: self.useMultiCam, mode: self.roundVideoMode) else {
            return false
        }
        return self.applyCaptureFormat(selectedFormat, device: device)
    }

    private func applyCaptureFormat(_ format: AVCaptureDevice.Format, device: AVCaptureDevice) -> Bool {
        do {
            try device.lockForConfiguration()
            defer { device.unlockForConfiguration() }
            device.activeFormat = format
            if device.isLowLightBoostSupported {
                device.automaticallyEnablesLowLightBoostWhenAvailable = true
            }
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
            return true
        } catch {
            return false
        }
    }

    private func configureSupportedMultiCamCosts() -> Bool {
        dispatchPrecondition(condition: .onQueue(self.sessionQueue))
        guard #available(iOS 13.0, *), let session = self.session as? AVCaptureMultiCamSession,
              let backDevice = self.backDevice, let frontDevice = self.frontDevice,
              let backInput = self.backVideoInput, let frontInput = self.frontVideoInput else {
            return false
        }

        let initialProfile: RoundVideoCaptureProfile = self.roundVideoMode == .vga ? .vga : .high
        for maximumProfile in RoundVideoCaptureProfile.allCases where maximumProfile.rawValue >= initialProfile.rawValue {
            if maximumProfile != initialProfile {
                guard let backFormat = roundVideoCaptureFormat(for: backDevice, requiresMultiCam: true, mode: self.roundVideoMode, maximumProfile: maximumProfile),
                      let frontFormat = roundVideoCaptureFormat(for: frontDevice, requiresMultiCam: true, mode: self.roundVideoMode, maximumProfile: maximumProfile) else {
                    continue
                }
                session.beginConfiguration()
                let backConfigured = self.applyCaptureFormat(backFormat, device: backDevice)
                let frontConfigured = self.applyCaptureFormat(frontFormat, device: frontDevice)
                self.configureFrameRate(roundVideoCaptureFrameRate, device: backDevice, input: backInput)
                self.configureFrameRate(roundVideoCaptureFrameRate, device: frontDevice, input: frontInput)
                session.commitConfiguration()
                guard backConfigured && frontConfigured else {
                    return false
                }
                self.configureVideoStabilization()
            }
            self.logCaptureState(reason: "MultiCam budget")
            if roundVideoCaptureCostsAreSupported(hardwareCost: session.hardwareCost, systemPressureCost: session.systemPressureCost) {
                return true
            }
        }
        return false
    }

    private func configureFrameRate(_ fps: Double, device: AVCaptureDevice, input: AVCaptureDeviceInput) {
        guard fps.isFinite, fps > 0.0 else {
            return
        }
        guard let range = device.activeFormat.videoSupportedFrameRateRanges.first(where: { $0.minFrameRate <= fps && $0.maxFrameRate >= fps }) else {
            return
        }
        let effectiveFps = min(range.maxFrameRate, max(range.minFrameRate, fps))
        let duration = CMTime(seconds: 1.0 / effectiveFps, preferredTimescale: 60_000)
        self.withLockedDevice(device) { device in
            if #available(iOS 18.0, *), device.activeFormat.isAutoVideoFrameRateSupported, device.isAutoVideoFrameRateEnabled {
                device.isAutoVideoFrameRateEnabled = false
            }
            device.activeVideoMinFrameDuration = duration
            device.activeVideoMaxFrameDuration = duration
        }
        input.videoMinFrameDurationOverride = duration
    }

    private func configureVideoStabilization() {
        dispatchPrecondition(condition: .onQueue(self.sessionQueue))
        self.stabilizationObservers.removeAll()
        for (output, device) in [
            (self.primaryVideoOutput, self.useMultiCam ? self.backDevice : self.activeDevice),
            (self.secondaryVideoOutput, self.frontDevice)
        ] {
            guard let connection = output?.connection(with: .video), let device else {
                continue
            }
            let supportsStandard = connection.isVideoStabilizationSupported && device.activeFormat.isVideoStabilizationModeSupported(.standard)
            connection.preferredVideoStabilizationMode = supportsStandard ? .standard : .off
            self.stabilizationObservers.append(connection.observe(\.activeVideoStabilizationMode, options: [.new]) { [weak self, weak connection] _, _ in
                self?.sessionQueue.async { [weak self, weak connection] in
                    guard let self, self.canMutateSession(), let connection,
                          connection === self.primaryVideoOutput?.connection(with: .video) || connection === self.secondaryVideoOutput?.connection(with: .video) else {
                        return
                    }
                    self.logCaptureState(reason: "stabilization changed")
                }
            })
        }
    }

    private func logCaptureState(reason: String) {
        dispatchPrecondition(condition: .onQueue(self.sessionQueue))
        for (output, device, previewLayer) in [
            (self.primaryVideoOutput, self.useMultiCam ? self.backDevice : self.activeDevice, self.previewLayer),
            (self.secondaryVideoOutput, self.frontDevice, self.secondaryPreviewLayer)
        ] {
            guard let connection = output?.connection(with: .video), let device else {
                continue
            }
            let format = device.activeFormat
            let previewMode = previewLayer?.connection?.activeVideoStabilizationMode.rawValue ?? -1
            let message = "\(reason): mode=\(self.roundVideoMode.rawValue), position=\(device.position.rawValue), format=\(format), frameDuration=\(device.activeVideoMinFrameDuration.seconds), standardSupported=\(format.isVideoStabilizationModeSupported(.standard)), requested=\(connection.preferredVideoStabilizationMode.rawValue), active=\(connection.activeVideoStabilizationMode.rawValue), previewActive=\(previewMode), zoom=\(device.videoZoomFactor), upscaleThreshold=\(format.videoZoomFactorUpscaleThreshold)"
            os_log("%{public}@", log: cameraCaptureLog, type: .info, message)
            self.log?(message)
        }
        if #available(iOS 13.0, *), let session = self.session as? AVCaptureMultiCamSession {
            let message = "\(reason): hardwareCost=\(session.hardwareCost), systemPressureCost=\(session.systemPressureCost)"
            os_log("%{public}@", log: cameraCaptureLog, type: .info, message)
            self.log?(message)
        }
    }

    private func switchSingleCamera(to position: Camera.Position, generation: Int) {
        dispatchPrecondition(condition: .onQueue(self.sessionQueue))
        self.session.beginConfiguration()
        if let singleVideoInput = self.singleVideoInput {
            self.session.removeInput(singleVideoInput)
        }
        self.singleVideoInput = nil
        let configured = self.configureSingleCameraVideo(position: position, addOutput: false)
        self.session.commitConfiguration()
        self.configureVideoStabilization()
        self.logCaptureState(reason: "camera switched")

        if !configured {
            let error = CameraRecordingError.videoRecorderInitializationError
            let _ = self.captureInitializationStatus.modify { _ in .failed(error) }
            if self.session.isRunning {
                self.session.stopRunning()
            }
            self.tearDownSession()
            self.mediaQueue.async { [weak self] in
                self?.recorder?.noteSingleCameraSwitchCommitted(generation: generation)
                self?.singleFramesEnabled = false
                self?.recorder?.failInitialization(error)
            }
            self.updateActiveDeviceState()
            return
        }

        self.mediaQueue.async { [weak self] in
            self?.recorder?.noteSingleCameraSwitchCommitted(generation: generation)
            self?.singleMediaPosition = position
            self?.singleFramesEnabled = true
        }
        self.updateActiveDeviceState()
        // The new input gives the preview a new connection, which starts in portrait (not the body's orientation on
        // iPhone Duo's inner screen).
        DispatchQueue.main.async { [weak self] in
            self?.previewView?.updateOrientation()
        }
    }

    private func updateActiveDeviceState() {
        guard let device = self.activeDevice else {
            self.hasTorchPromise.set(false)
            self.isFlashActivePromise.set(false)
            return
        }
        self.hasTorchPromise.set(device.hasTorch && device.isTorchAvailable)
        self.isFlashActivePromise.set(device.torchMode == .on)
    }

    private func updateZoom(_ value: @escaping (AVCaptureDevice) -> CGFloat) {
        self.sessionQueue.async { [weak self] in
            guard let self, self.canMutateSession(), let device = self.activeDevice else {
                return
            }
            self.withLockedDevice(device) { device in
                device.videoZoomFactor = self.clampedZoom(value(device), device: device)
            }
        }
    }

    private func clampedZoom(_ value: CGFloat, device: AVCaptureDevice) -> CGFloat {
        let minimum = max(1.0, device.minAvailableVideoZoomFactor)
        let maximum = max(minimum, device.maxAvailableVideoZoomFactor)
        return min(maximum, max(minimum, value))
    }

    private func withLockedDevice(_ device: AVCaptureDevice, _ update: (AVCaptureDevice) -> Void) {
        do {
            try device.lockForConfiguration()
            update(device)
            device.unlockForConfiguration()
        } catch {
        }
    }

    private func tearDownSession() {
        dispatchPrecondition(condition: .onQueue(self.sessionQueue))
        guard !self.didTearDownSession else {
            return
        }
        self.didTearDownSession = true
        self.stabilizationObservers.removeAll()
        self.primaryVideoOutput?.setSampleBufferDelegate(nil, queue: nil)
        self.secondaryVideoOutput?.setSampleBufferDelegate(nil, queue: nil)
        self.audioOutput?.setSampleBufferDelegate(nil, queue: nil)

        self.session.beginConfiguration()
        for connection in self.session.connections {
            self.session.removeConnection(connection)
        }
        for output in self.session.outputs {
            self.session.removeOutput(output)
        }
        for input in self.session.inputs {
            self.session.removeInput(input)
        }
        self.session.commitConfiguration()

        self.primaryVideoOutput = nil
        self.secondaryVideoOutput = nil
        self.audioOutput = nil
        let _ = self.secondaryVideoOutputIdentity.modify { _ in nil }
        let _ = self.audioOutputIdentity.modify { _ in nil }
        self.singleVideoInput = nil
        self.backVideoInput = nil
        self.frontVideoInput = nil
        self.audioInput = nil
        self.backDevice = nil
        self.frontDevice = nil
        self.isConfigured = false
    }

    @objc private func sessionDidStartRunning(_ notification: Notification) {
        self.sessionQueue.async { [weak self] in
            guard let self, self.canMutateSession() else {
                return
            }
            self.transitionLifecycle(to: .running)
            self.logCaptureState(reason: "started")
        }
    }

    @objc private func sessionWasInterrupted(_ notification: Notification) {
        self.sessionQueue.async { [weak self] in
            guard let self, self.canMutateSession() else {
                return
            }
            self.transitionLifecycle(to: .interrupted)
        }
    }

    @objc private func sessionRuntimeError(_ notification: Notification) {
        guard let errorValue = notification.userInfo?[AVCaptureSessionErrorKey] as? NSError,
              AVError(_nsError: errorValue).code == .mediaServicesWereReset else {
            return
        }
        let state = self.lifecycleState.with { $0 }
        guard state != .disposing && state != .disposed else {
            return
        }
        // Tear the session down on sessionQueue BEFORE preview layers drop the
        // session on the main thread, then reconfigure if capture is still wanted.
        self.sessionQueue.async { [weak self] in
            guard let self, self.canMutateSession() else {
                return
            }
            let shouldRestart = self.wantsRunning
            let previewView = self.previewView
            let secondaryPreviewView = self.secondaryPreviewView
            let _ = self.captureInitializationStatus.modify { _ in .pending }
            if self.session.isRunning {
                self.session.stopRunning()
            }
            self.tearDownSession()
            DispatchQueue.main.async { [weak self] in
                previewView?.invalidate()
                secondaryPreviewView?.invalidate()
                guard let self, shouldRestart, self.canMutateSession() else {
                    return
                }
                // Multi-cam preview connections are added in configureSession
                // with automaticallyConnect: false, so the layer must own the
                // session again before those connections are created.
                self.previewView?.setSession(self.session, automaticallyConnect: !self.useMultiCam)
                if self.useMultiCam {
                    self.secondaryPreviewView?.setSession(self.session, automaticallyConnect: false)
                }
                self.sessionQueue.async { [weak self] in
                    guard let self, self.canMutateSession() else {
                        return
                    }
                    self.didTearDownSession = false
                    self.configureSession()
                    if self.canMutateSession(), self.isConfigured {
                        self.session.startRunning()
                        self.transitionLifecycle(to: .running)
                    }
                }
            }
        }
    }

    @objc private func sessionInterruptionEnded(_ notification: Notification) {
        self.sessionQueue.async { [weak self] in
            guard let self, self.canMutateSession(), self.wantsRunning, self.isConfigured, !self.session.isRunning else {
                return
            }
            self.session.startRunning()
            self.transitionLifecycle(to: .running)
        }
    }
}

extension CameraNeo: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didDrop sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        dispatchPrecondition(condition: .onQueue(self.mediaQueue))
        let position: Camera.Position
        if self.useMultiCam {
            position = self.secondaryVideoOutputIdentity.with({ $0 }) == ObjectIdentifier(output) ? .front : .back
        } else {
            position = self.singleMediaPosition
        }
        self.recorder?.noteDroppedVideoSampleBuffer(sampleBuffer, position: position)
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        dispatchPrecondition(condition: .onQueue(self.mediaQueue))

        let outputIdentity = ObjectIdentifier(output)
        if self.audioOutputIdentity.with({ $0 }) == outputIdentity {
            self.recorder?.appendAudioSampleBuffer(sampleBuffer)
            return
        }

        let position: Camera.Position
        if self.useMultiCam {
            if self.secondaryVideoOutputIdentity.with({ $0 }) == outputIdentity {
                position = .front
            } else {
                position = .back
            }
        } else {
            position = self.singleMediaPosition
        }

        if !self.useMultiCam, !self.singleFramesEnabled {
            return
        }

        self.recorder?.appendVideoSampleBuffer(
            sampleBuffer,
            position: position,
            orientation: self.recordingOrientation
        )

        if self.useMultiCam {
            if position == .front {
                self.additionalVideoOutput?.push(sampleBuffer, mirror: true)
            } else {
                self.mainVideoOutput?.push(sampleBuffer, mirror: false)
            }
        } else {
            self.mainVideoOutput?.push(sampleBuffer, mirror: position == .front)
        }
    }

}

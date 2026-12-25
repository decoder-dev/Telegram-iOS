import Foundation
import AVFoundation
import CoreImage
import ImageIO
import AccountContext
import TelegramVoip
import SwiftSignalKit

/// Records call media only. A screen share is encoded as one of the call's video streams.
final class CallVideoRecording {
    private let queue = DispatchQueue(label: "CallVideoRecording", qos: .userInitiated)
    private let stateDisposable = MetaDisposable()
    private let incoming = MetaDisposable()
    private let outgoing = MetaDisposable()
    private var incomingState: PresentationCallState.RemoteVideoState?
    private var outgoingState: PresentationCallState.VideoState?
    private let context = CIContext()
    private let startedAt = ProcessInfo.processInfo.systemUptime
    private let url: URL
    private let size = CGSize(width: 1280, height: 720)
    private var writer: AVAssetWriter?
    private var input: AVAssetWriterInput?
    private var adaptor: AVAssetWriterInputPixelBufferAdaptor?
    private var remote: OngoingGroupCallContext.VideoFrameData?
    private var local: OngoingGroupCallContext.VideoFrameData?
    private var localSharesScreen = false
    private var firstFrameTime: CMTime?
    private var timer: DispatchSourceTimer?
    private var isFinished = false

    init(url: URL, call: PresentationCallImpl) {
        self.url = url
        self.stateDisposable.set((call.state |> deliverOnMainQueue).start(next: { [weak self, weak call] state in
            guard let self, let call else {
                return
            }
            self.updateIncoming(call: call, state: state.remoteVideoState)
            self.updateOutgoing(call: call, state: state.videoState)
        }))
        let timer = DispatchSource.makeTimerSource(queue: self.queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(67), leeway: .milliseconds(10))
        timer.setEventHandler { [weak self] in self?.renderFrame() }
        self.timer = timer
        timer.resume()
    }

    private func updateIncoming(call: PresentationCallImpl, state: PresentationCallState.RemoteVideoState, attempt: Int = 0) {
        guard attempt > 0 || self.incomingState != state else {
            return
        }
        self.incomingState = state
        self.queue.async { [weak self] in self?.remote = nil }
        guard case .active = state else {
            self.incoming.set(nil)
            return
        }
        // Signalling can announce a camera or screen share before its capturer is ready.
        guard let incomingSignal = call.video(isIncoming: true) else {
            self.incoming.set(nil)
            if attempt < 8 {
                self.incoming.set((Signal<Void, NoError>.single(())
                |> delay(0.5, queue: Queue.mainQueue())).start(next: { [weak self, weak call] in
                    guard let self, let call, self.incomingState == state else { return }
                    self.updateIncoming(call: call, state: state, attempt: attempt + 1)
                }))
            }
            return
        }
        self.incoming.set((incomingSignal |> deliverOnMainQueue).start(next: { [weak self] frame in
            self?.queue.async { [weak self] in self?.remote = frame }
        }))
    }

    private func updateOutgoing(call: PresentationCallImpl, state: PresentationCallState.VideoState, attempt: Int = 0) {
        guard attempt > 0 || self.outgoingState != state else {
            return
        }
        self.outgoingState = state
        let sharesScreen: Bool
        switch state {
        case let .active(isScreencast, _), let .paused(isScreencast, _):
            sharesScreen = isScreencast
        case .inactive, .notAvailable:
            sharesScreen = false
        }
        self.queue.async { [weak self] in
            self?.local = nil
            self?.localSharesScreen = sharesScreen
        }
        guard case .active = state else {
            self.outgoing.set(nil)
            return
        }
        // Signalling can announce a camera or screen share before its capturer is ready.
        guard let outgoingSignal = sharesScreen ? call.screencastVideoForRecording() : call.video(isIncoming: false) else {
            self.outgoing.set(nil)
            if attempt < 8 {
                self.outgoing.set((Signal<Void, NoError>.single(())
                |> delay(0.5, queue: Queue.mainQueue())).start(next: { [weak self, weak call] in
                    guard let self, let call, self.outgoingState == state else { return }
                    self.updateOutgoing(call: call, state: state, attempt: attempt + 1)
                }))
            }
            return
        }
        self.outgoing.set((outgoingSignal |> deliverOnMainQueue).start(next: { [weak self] frame in
            self?.queue.async { [weak self] in self?.local = frame }
        }))
    }

    private func renderFrame() {
        guard !self.isFinished else {
            return
        }
        let primary = self.localSharesScreen ? self.local ?? self.remote : self.remote ?? self.local
        guard let primary, let primaryImage = Self.image(primary) else {
            return
        }
        let time = CMTime(seconds: ProcessInfo.processInfo.systemUptime - self.startedAt, preferredTimescale: 600)
        if self.writer == nil {
            guard let writer = try? AVAssetWriter(outputURL: self.url, fileType: .mp4) else {
                self.finishWithWriterError()
                return
            }
            let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: Int(self.size.width),
                AVVideoHeightKey: Int(self.size.height)
            ])
            input.expectsMediaDataInRealTime = true
            guard writer.canAdd(input) else {
                self.finishWithWriterError()
                return
            }
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: Int(self.size.width),
                kCVPixelBufferHeightKey as String: Int(self.size.height)
            ])
            writer.add(input)
            guard writer.startWriting() else {
                self.finishWithWriterError()
                return
            }
            writer.startSession(atSourceTime: .zero)
            self.writer = writer
            self.input = input
            self.adaptor = adaptor
        }
        guard let input = self.input, input.isReadyForMoreMediaData, let adaptor = self.adaptor,
              let pool = adaptor.pixelBufferPool else {
            return
        }
        var output: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(nil, pool, &output) == kCVReturnSuccess, let output else {
            return
        }
        let canvas = CGRect(origin: .zero, size: self.size)
        let background = CIImage(color: .black).cropped(to: canvas)
        var image = Self.fit(primaryImage, in: canvas).composited(over: background)
        if self.remote != nil, self.local != nil,
           let secondary = self.localSharesScreen ? self.remote : self.local,
           let secondaryImage = Self.image(secondary) {
            let inset = CGRect(x: self.size.width - 248, y: 16, width: 232, height: 148)
            image = Self.fit(secondaryImage, in: inset).composited(over: image)
        }
        self.context.render(image, to: output, bounds: canvas, colorSpace: CGColorSpaceCreateDeviceRGB())
        let origin = self.firstFrameTime ?? time
        if adaptor.append(output, withPresentationTime: time - origin) {
            self.firstFrameTime = origin
        } else if self.writer?.status == .failed {
            self.finishWithWriterError()
        }
    }

    private func finishWithWriterError() {
        self.timer?.cancel()
        self.timer = nil
        self.isFinished = true
        if self.writer?.status == .writing {
            self.writer?.cancelWriting()
        }
    }

    deinit {
        self.timer?.cancel()
        self.timer = nil
        self.stateDisposable.dispose()
        self.incoming.dispose()
        self.outgoing.dispose()
        if !self.isFinished, self.writer?.status == .writing {
            self.writer?.cancelWriting()
        }
    }

    private static func fit(_ image: CIImage, in rect: CGRect) -> CIImage {
        let bounds = image.extent
        let scale = min(rect.width / bounds.width, rect.height / bounds.height)
        return image
            .transformed(by: CGAffineTransform(translationX: -bounds.minX, y: -bounds.minY))
            .transformed(by: CGAffineTransform(scaleX: scale, y: scale))
            .transformed(by: CGAffineTransform(translationX: rect.midX - bounds.width * scale / 2, y: rect.midY - bounds.height * scale / 2))
    }

    private static func image(_ frame: OngoingGroupCallContext.VideoFrameData) -> CIImage? {
        let pixelBuffer: CVPixelBuffer
        switch frame.buffer {
        case let .argb(buffer), let .bgra(buffer), let .native(buffer):
            pixelBuffer = buffer.pixelBuffer
        case let .i420(buffer):
            var converted: CVPixelBuffer?
            guard CVPixelBufferCreate(nil, buffer.width, buffer.height, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, nil, &converted) == kCVReturnSuccess,
                  let converted, copyI420BufferToNV12Buffer(buffer: buffer, pixelBuffer: converted) else {
                return nil
            }
            pixelBuffer = converted
        case let .nv12(buffer):
            var converted: CVPixelBuffer?
            guard CVPixelBufferCreate(nil, buffer.width, buffer.height, kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, nil, &converted) == kCVReturnSuccess,
                  let converted, CVPixelBufferLockBaseAddress(converted, []) == kCVReturnSuccess else {
                return nil
            }
            defer { CVPixelBufferUnlockBaseAddress(converted, []) }
            let planes = [(buffer.y, buffer.strideY), (buffer.uv, buffer.strideUV)]
            for (index, plane) in planes.enumerated() {
                let (data, fromStride) = plane
                let height = CVPixelBufferGetHeightOfPlane(converted, index)
                let toStride = CVPixelBufferGetBytesPerRowOfPlane(converted, index)
                guard fromStride > 0, data.count / fromStride >= height, let destination = CVPixelBufferGetBaseAddressOfPlane(converted, index) else {
                    return nil
                }
                data.withUnsafeBytes { bytes in
                    if let source = bytes.baseAddress {
                        for row in 0 ..< height {
                            memcpy(destination.advanced(by: row * toStride), source.advanced(by: row * fromStride), min(fromStride, toStride))
                        }
                    }
                }
            }
            pixelBuffer = converted
        }
        let orientation: CGImagePropertyOrientation
        switch frame.deviceRelativeOrientation ?? frame.orientation {
        case .rotation0: orientation = .up
        case .rotation90: orientation = .right
        case .rotation180: orientation = .down
        case .rotation270: orientation = .left
        }
        var image = CIImage(cvPixelBuffer: pixelBuffer).oriented(orientation)
        if frame.mirrorHorizontally || frame.mirrorVertically {
            image = image.transformed(by: CGAffineTransform(scaleX: frame.mirrorHorizontally ? -1 : 1, y: frame.mirrorVertically ? -1 : 1))
        }
        return image
    }

    func finish(completion: @escaping (URL?, CMTime) -> Void) {
        self.stateDisposable.dispose()
        self.incoming.dispose()
        self.outgoing.dispose()
        self.queue.async {
            self.timer?.cancel()
            self.timer = nil
            self.isFinished = true
            guard let writer = self.writer, writer.status == .writing, let firstFrameTime = self.firstFrameTime else {
                if self.writer?.status == .writing {
                    self.writer?.cancelWriting()
                }
                completion(nil, .zero)
                return
            }
            self.input?.markAsFinished()
            writer.finishWriting {
                completion(writer.status == .completed ? writer.outputURL : nil, firstFrameTime)
            }
        }
    }
}

@available(iOS 15.0, *)
func combineCallVideo(videoURL: URL, audioURL: URL, audioStart: CMTime, outputURL: URL) async throws {
    let video = AVURLAsset(url: videoURL)
    let audio = AVURLAsset(url: audioURL)
    let composition = AVMutableComposition()
    guard let videoSource = try await video.loadTracks(withMediaType: .video).first,
          let audioSource = try await audio.loadTracks(withMediaType: .audio).first,
          let videoTrack = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
          let audioTrack = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
        throw CocoaError(.fileReadCorruptFile)
    }
    // Keep the entire conversation, including audio before the first frame and after the camera stops.
    let videoRange = try await videoSource.load(.timeRange)
    let audioRange = try await audioSource.load(.timeRange)
    guard audioStart.isNumeric, audioStart >= .zero, videoRange.duration > .zero, audioRange.duration > .zero else {
        throw CocoaError(.fileReadCorruptFile)
    }
    try audioTrack.insertTimeRange(audioRange, of: audioSource, at: .zero)
    try videoTrack.insertTimeRange(videoRange, of: videoSource, at: audioStart)
    guard let export = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetPassthrough) else {
        throw CocoaError(.fileWriteUnknown)
    }
    if #available(iOS 18.0, *) {
        try await export.export(to: outputURL, as: .mp4)
    } else {
        export.outputURL = outputURL
        export.outputFileType = .mp4
        await export.export()
        guard export.status == .completed else {
            throw export.error ?? CocoaError(.fileWriteUnknown)
        }
    }
}

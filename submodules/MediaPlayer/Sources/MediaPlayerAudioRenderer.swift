import Foundation
import SwiftSignalKit
import CoreMedia
// UnsafeMutableAudioBufferListPointer is the CoreAudio overlay's: AVFoundation re-exports it on iOS but not on Mac Catalyst.
import CoreAudio
import AVFoundation
import TelegramCore
import TelegramAudio

private enum AudioPlayerRendererState {
    case paused
    case playing(rate: Double, didSetRate: Bool)
}

private final class AudioPlayerRendererBufferContext {
    var state: AudioPlayerRendererState = .paused
    let timebase: CMTimebase
    let buffer: RingByteBuffer
    var audioLevelPeak: Int16 = 0
    var audioLevelPeakCount: Int = 0
    var audioLevelPeakUpdate: Double = 0.0
    var bufferMaxChannelSampleIndex: Int64 = 0
    var lowWaterSize: Int
    var notifyLowWater: () -> Void
    var updatedRate: () -> Void
    var updatedLevel: (Float) -> Void
    var notifiedLowWater = false
    var renderTimestampTick: Int64 = 0
    #if targetEnvironment(simulator)
    var traceRoundOutput = false
    var outputFrames = 0
    #endif
    /// Fork (Ghostgram): this renderer's playback equalizer; nil for service sounds (`ForkPlaybackEqualizer`).
    var forkEqualizer: ForkPlaybackEqualizer?
    
    init(timebase: CMTimebase, buffer: RingByteBuffer, lowWaterSize: Int, notifyLowWater: @escaping () -> Void, updatedRate: @escaping () -> Void, updatedLevel: @escaping (Float) -> Void) {
        self.timebase = timebase
        self.buffer = buffer
        self.lowWaterSize = lowWaterSize
        self.notifyLowWater = notifyLowWater
        self.updatedRate = updatedRate
        self.updatedLevel = updatedLevel
    }
}

private let audioPlayerRendererBufferContextMap = Atomic<[Int32: Atomic<AudioPlayerRendererBufferContext>]>(value: [:])
private let audioPlayerRendererQueue = Queue()

private var _nextPlayerRendererBufferContextId: Int32 = 1
private func registerPlayerRendererBufferContext(_ context: Atomic<AudioPlayerRendererBufferContext>) -> Int32 {
    var id: Int32 = 0
    
    let _ = audioPlayerRendererBufferContextMap.modify { contextMap in
        id = _nextPlayerRendererBufferContextId
        _nextPlayerRendererBufferContextId += 1
        
        var contextMap = contextMap
        contextMap[id] = context
        return contextMap
    }
    return id
}

private func unregisterPlayerRendererBufferContext(_ id: Int32) {
    let _ = audioPlayerRendererBufferContextMap.modify { contextMap in
        var contextMap = contextMap
        let _ = contextMap.removeValue(forKey: id)
        return contextMap
    }
}

private func withPlayerRendererBuffer(_ id: Int32, _ f: (Atomic<AudioPlayerRendererBufferContext>) -> Void) {
    audioPlayerRendererBufferContextMap.with { contextMap in
        if let context = contextMap[id] {
            f(context)
        }
    }
}

private let kOutputBus: UInt32 = 0
private let kInputBus: UInt32 = 1

private func rendererInputProc(refCon: UnsafeMutableRawPointer, ioActionFlags: UnsafeMutablePointer<AudioUnitRenderActionFlags>, inTimeStamp: UnsafePointer<AudioTimeStamp>, inBusNumber: UInt32, inNumberFrames: UInt32, ioData: UnsafeMutablePointer<AudioBufferList>?) -> OSStatus {
    guard let ioData = ioData else {
        return noErr
    }
    
    let bufferList = UnsafeMutableAudioBufferListPointer(ioData)
    
    var rendererFillOffset = (0, 0)
    var notifyLowWater: (() -> Void)?
    var updatedRate: (() -> Void)?
    
    withPlayerRendererBuffer(Int32(intptr_t(bitPattern: refCon)), { context in
        context.with { context in
            switch context.state {
                case let .playing(rate, didSetRate):
                    if context.buffer.availableBytes != 0 {
                        let sampleIndex = context.bufferMaxChannelSampleIndex - Int64(context.buffer.availableBytes / (2 *
                            2))
                        
                        if !didSetRate {
                            context.state = .playing(rate: rate, didSetRate: true)
                            let masterClock = CMTimebaseCopySource(context.timebase)
                            let anchorTime = CMTimeMake(value: sampleIndex, timescale: 44100)
                            let immediateSourceTime = CMSyncGetTime(masterClock)
                            if anchorTime.seconds < CMTimebaseGetTime(context.timebase).seconds - 0.5 {
                                assert(true)
                            }
                            CMTimebaseSetRateAndAnchorTime(context.timebase, rate: rate, anchorTime: anchorTime, immediateSourceTime: immediateSourceTime)
                            updatedRate = context.updatedRate
                        } else {
                            context.renderTimestampTick += 1
                            if context.renderTimestampTick % 1000 == 0 {
                                let delta = (Double(sampleIndex) / 44100.0) - CMTimeGetSeconds(CMTimebaseGetTime(context.timebase))
                                if delta > 0.01 {
                                    CMTimebaseSetTime(context.timebase, time: CMTimeMake(value: sampleIndex, timescale: 44100))
                                    updatedRate = context.updatedRate
                                }
                            }
                        }
                        
                        let rendererBuffer = context.buffer
                        
                        while rendererFillOffset.0 < bufferList.count {
                            if let bufferData = bufferList[rendererFillOffset.0].mData {
                                let bufferDataSize = Int(bufferList[rendererFillOffset.0].mDataByteSize)
                                
                                let dataOffset = rendererFillOffset.1
                                if dataOffset == bufferDataSize {
                                    rendererFillOffset = (rendererFillOffset.0 + 1, 0)
                                    continue
                                }
                                
                                let consumeCount = bufferDataSize - dataOffset
                                
                                let actualConsumedCount = rendererBuffer.dequeue(bufferData.advanced(by: dataOffset), count: consumeCount)
                                #if targetEnvironment(simulator)
                                if context.traceRoundOutput && actualConsumedCount >= 4 {
                                    // Count only decoded stereo PCM consumed by AudioUnit, never padded silence.
                                    context.outputFrames += actualConsumedCount / 4
                                    if context.outputFrames >= 22050 {
                                        let clock = CMTimebaseGetTime(context.timebase).seconds
                                        if clock.isFinite && clock >= 0.5 && CMTimebaseGetRate(context.timebase) > 0 {
                                            let frames = context.outputFrames
                                            context.traceRoundOutput = false
                                            audioPlayerRendererQueue.async {
                                                FileHandle.standardError.write(Data("[SimulatorRound] renderedPCM=\(frames) hz=44100 clock=\(clock)\n".utf8))
                                            }
                                        }
                                    }
                                }
                                #endif
                                // Fork (Ghostgram): the playback equalizer, in place (44.1 kHz stereo Int16).
                                context.forkEqualizer?.process(samples: bufferData.advanced(by: dataOffset), byteCount: actualConsumedCount, channels: 2, sampleRate: 44100)
                                
                                var samplePtr = bufferData.advanced(by: dataOffset).assumingMemoryBound(to: Int16.self)
                                for _ in 0 ..< actualConsumedCount / 4 {
                                    var sample: Int16 = samplePtr.pointee
                                    if sample < 0 {
                                        if sample <= -32768 {
                                            sample = Int16.max
                                        } else {
                                            sample = -sample
                                        }
                                    }
                                    samplePtr = samplePtr.advanced(by: 2)
                                    
                                    if context.audioLevelPeak < sample {
                                        context.audioLevelPeak = sample
                                    }
                                    context.audioLevelPeakCount += 1
                                    
                                    if context.audioLevelPeakCount >= 1200 {
                                        let level = Float(context.audioLevelPeak) / (4000.0)
                                        /*let timestamp = CFAbsoluteTimeGetCurrent()
                                        if !context.audioLevelPeakUpdate.isZero {
                                            let delta = timestamp - context.audioLevelPeakUpdate
                                            print("level = \(level), delta = \(delta)")
                                        }
                                        context.audioLevelPeakUpdate = timestamp*/
                                        context.updatedLevel(level)
                                        context.audioLevelPeak = 0
                                        context.audioLevelPeakCount = 0
                                    }
                                }
                                
                                rendererFillOffset.1 += actualConsumedCount
                                
                                if actualConsumedCount == 0 {
                                    break
                                }
                            } else {
                                break
                            }
                        }
                    } else {
                        #if DEBUG
                        print("No audio data")
                        #endif
                    }
                
                    if !context.notifiedLowWater {
                        let availableBytes = context.buffer.availableBytes
                        if availableBytes <= context.lowWaterSize {
                            context.notifiedLowWater = true
                            notifyLowWater = context.notifyLowWater
                        }
                    }
                case .paused:
                    break
            }
        }
    })
    
    for i in rendererFillOffset.0 ..< bufferList.count {
        var dataOffset = 0
        if i == rendererFillOffset.0 {
            dataOffset = rendererFillOffset.1
        }
        if let data = bufferList[i].mData {
            memset(data.advanced(by: dataOffset), 0, Int(bufferList[i].mDataByteSize) - dataOffset)
        }
    }
    
    if let notifyLowWater = notifyLowWater {
        notifyLowWater()
    }
    
    if let updatedRate = updatedRate {
        updatedRate()
    }
    
    return noErr
}

private final class RequestingFramesContext {
    let queue: DispatchQueue
    let takeFrame: () -> MediaTrackFrameResult
    var takingFrame = false

    init(queue: DispatchQueue, takeFrame: @escaping () -> MediaTrackFrameResult) {
        self.queue = queue
        self.takeFrame = takeFrame
    }
}

#if targetEnvironment(simulator)
// On a headless Mac AURemoteIO can abort inside AUGraphInitialize before it
// returns an OSStatus. Use the same AVFoundation output as chunked video for
// music in Simulator. Its audio timebase, not a wall timer, drives the player.
private final class SimulatorMusicOutput {
    let renderer = AVSampleBufferAudioRenderer()
    let synchronizer = AVSampleBufferRenderSynchronizer()
    private var timeObserver: Any?
    private let traceEnabled = CommandLine.arguments.contains("--ui-test-playback")
    private var reportedProgress = false
    private var appliedRate: Float = 0.0
    private var hasSamples = false
    var sessionActive = false
    var playing = false

    init(muted: Bool, updatedRate: @escaping () -> Void) {
        self.renderer.isMuted = muted
        self.synchronizer.addRenderer(self.renderer)
        // MediaTrackFrameBuffer already enforces preroll. A second, independent
        // AVFoundation threshold can stall playback behind the player's low water mark.
        if #available(iOS 14.5, *) {
            self.synchronizer.delaysRateChangeUntilHasSufficientMediaData = false
        }
        // A requested rate change can precede the first rendered sample. Drive
        // UI progress from actual renderer time, including after a seek or resume.
        self.timeObserver = self.synchronizer.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 4), queue: audioPlayerRendererQueue.queue) { [weak self] time in
            guard let self else { return }
            if self.traceEnabled && !self.reportedProgress && self.playing && time.seconds >= 0.5 {
                self.reportedProgress = true
                self.trace("clock=\(time.seconds) status=\(self.renderer.status.rawValue)")
            }
            updatedRate()
        }
    }

    deinit {
        if let timeObserver = self.timeObserver {
            self.synchronizer.removeTimeObserver(timeObserver)
        }
        self.renderer.stopRequestingMediaData()
        self.synchronizer.setRate(0, time: .invalid)
        self.renderer.flush()
    }

    func trace(_ message: @autoclosure () -> String) {
        guard self.traceEnabled else { return }
        FileHandle.standardError.write(Data("[SimulatorMusic] \(message())\n".utf8))
    }

    func seek(to timestamp: CMTime) {
        self.trace("seek=\(timestamp.seconds)")
        self.reportedProgress = false
        self.hasSamples = false
        self.appliedRate = 0
        self.synchronizer.setRate(0, time: timestamp)
        self.renderer.flush()
    }

    func enqueue(_ sample: CMSampleBuffer, baseRate: Double) {
        self.renderer.enqueue(sample)
        if !self.hasSamples {
            self.trace("first PCM pts=\(CMSampleBufferGetPresentationTimeStamp(sample).seconds) frames=\(CMSampleBufferGetNumSamples(sample))")
            self.hasSamples = true
        }
        self.updateRate(baseRate)
    }

    func updateRate(_ baseRate: Double) {
        let rate: Float = self.sessionActive && self.playing && self.hasSamples ? Float(baseRate) : 0
        if self.appliedRate != rate {
            self.appliedRate = rate
            self.trace("request rate=\(rate) status=\(self.renderer.status.rawValue)")
            self.synchronizer.setRate(rate, time: .invalid)
        }
    }
}
#endif

private final class AudioPlayerRendererContext {
    #if targetEnvironment(simulator)
    var musicOutput: SimulatorMusicOutput?
    #endif
    let audioStreamDescription: AudioStreamBasicDescription
    let bufferSizeInSeconds: Int = 5
    let lowWaterSizeInSeconds: Int = 2
    
    let audioSession: MediaPlayerAudioSessionControl
    let forAudioVideoMessage: Bool
    let useVoiceProcessingMode: Bool
    let controlTimebase: CMTimebase
    let updatedRate: () -> Void
    let audioPaused: () -> Void
    
    var paused = true
    var baseRate: Double
    
    let audioLevelPipe: ValuePipe<Float>
    /// The on-demand analysis tap (the profile's beat analysis): fed every decoded frame while someone listens.
    let audioFeatureTap: MediaPlayerAudioFeatureTap?
    /// The tap's start of listening the held audio was handed to.
    private var audioFeatureTapPrimedActivation = -1
    
    var audioGraph: AUGraph?
    var timePitchAudioUnit: AudioComponentInstance?
    var mixerAudioUnit: AudioComponentInstance?
    var equalizerAudioUnit: AudioComponentInstance?
    var outputAudioUnit: AudioComponentInstance?
    
    var bufferContextId: Int32!
    let bufferContext: Atomic<AudioPlayerRendererBufferContext>
    
    var requestingFramesContext: RequestingFramesContext?
    private var pendingSamples: PendingAudioSamples?
    
    let audioSessionDisposable = MetaDisposable()
    var audioSessionControl: ManagedAudioSessionControl?
    /// The session deactivated this renderer temporarily (a recording that mixes with others joined), and it
    /// kept its graph running on purpose. The next activation must not restart that graph.
    private var keptRenderingThroughTemporaryDeactivation = false
    private var pendingGraphRetry: UUID?
    let playAndRecord: Bool
    var soundMuted: Bool
    var ambient: Bool
    var volume: Double = 1.0
    let mixWithOthers: Bool
    var forceAudioToSpeaker: Bool {
        didSet {
            if self.forceAudioToSpeaker != oldValue {
                if let audioSessionControl = self.audioSessionControl {
                    audioSessionControl.setOutputMode(self.forceAudioToSpeaker ? .speakerIfNoHeadphones : .system)
                }
                if let equalizerAudioUnit = self.equalizerAudioUnit, self.forAudioVideoMessage && !self.ambient {
                    AudioUnitSetParameter(equalizerAudioUnit, kAUNBandEQParam_GlobalGain, kAudioUnitScope_Global, 0, self.forceAudioToSpeaker ? 0.0 : 5.0, 0)
                }
            }
        }
    }
    
    init(controlTimebase: CMTimebase, audioSession: MediaPlayerAudioSessionControl, forAudioVideoMessage: Bool, playAndRecord: Bool, useVoiceProcessingMode: Bool, soundMuted: Bool, ambient: Bool, mixWithOthers: Bool, forceAudioToSpeaker: Bool, baseRate: Double, audioLevelPipe: ValuePipe<Float>, audioFeatureTap: MediaPlayerAudioFeatureTap?, updatedRate: @escaping () -> Void, audioPaused: @escaping () -> Void, forkEqualizerKind: ForkPlaybackEqualizerKind?) {
        assert(audioPlayerRendererQueue.isCurrent())
        
        self.audioSession = audioSession
        self.forAudioVideoMessage = forAudioVideoMessage
        self.forceAudioToSpeaker = forceAudioToSpeaker
        self.baseRate = baseRate
        self.audioLevelPipe = audioLevelPipe
        self.audioFeatureTap = audioFeatureTap
        
        self.controlTimebase = controlTimebase
        self.updatedRate = updatedRate
        self.audioPaused = audioPaused
        
        self.playAndRecord = playAndRecord
        self.useVoiceProcessingMode = useVoiceProcessingMode
        self.soundMuted = soundMuted
        self.ambient = ambient
        self.mixWithOthers = mixWithOthers
        
        self.audioStreamDescription = audioRendererNativeStreamDescription()
        
        let bufferSize = Int(self.audioStreamDescription.mSampleRate) * self.bufferSizeInSeconds * Int(self.audioStreamDescription.mBytesPerFrame)
        let lowWaterSize = Int(self.audioStreamDescription.mSampleRate) * self.lowWaterSizeInSeconds * Int(self.audioStreamDescription.mBytesPerFrame)
        
        var notifyLowWater: () -> Void = { }
        
        self.bufferContext = Atomic(value: AudioPlayerRendererBufferContext(timebase: controlTimebase, buffer: RingByteBuffer(size: bufferSize), lowWaterSize: lowWaterSize, notifyLowWater: {
            notifyLowWater()
        }, updatedRate: {
            updatedRate()
        }, updatedLevel: { level in
            audioLevelPipe.putNext(level)
        }))
        if let forkEqualizer = ForkPlaybackEqualizer(kind: forkEqualizerKind) {
            self.bufferContext.with { $0.forkEqualizer = forkEqualizer }
        }
        #if targetEnvironment(simulator)
        if forkEqualizerKind == .roundVideo && CommandLine.arguments.contains("--ui-test-playback") {
            self.bufferContext.with { $0.traceRoundOutput = true }
        }
        #endif
        self.bufferContextId = registerPlayerRendererBufferContext(self.bufferContext)
        
        notifyLowWater = { [weak self] in
            audioPlayerRendererQueue.async {
                if let strongSelf = self {
                    strongSelf.checkBuffer()
                }
            }
        }
    }
    
    deinit {
        assert(audioPlayerRendererQueue.isCurrent())
        
        self.audioSessionDisposable.dispose()
        
        unregisterPlayerRendererBufferContext(self.bufferContextId)
        
        self.closeAudioUnit()
    }
    
    fileprivate func setBaseRate(_ baseRate: Double) {
        #if targetEnvironment(simulator)
        if let output = self.musicOutput {
            self.baseRate = baseRate
            output.updateRate(baseRate)
            return
        }
        #endif
        if let timePitchAudioUnit = self.timePitchAudioUnit, !self.baseRate.isEqual(to: baseRate) {
            self.baseRate = baseRate
            AudioUnitSetParameter(timePitchAudioUnit, kTimePitchParam_Rate, kAudioUnitScope_Global, 0, Float32(baseRate), 0)
            self.bufferContext.with { context in
                if case .playing = context.state {
                    context.state = .playing(rate: baseRate, didSetRate: false)
                }
            }
        }
    }
    
    fileprivate func setVolume(_ volume: Double) {
        self.volume = volume
        #if targetEnvironment(simulator)
        self.musicOutput?.renderer.volume = Float(volume)
        #endif
        
        if let mixerAudioUnit = self.mixerAudioUnit {
            AudioUnitSetParameter(mixerAudioUnit, kMultiChannelMixerParam_Volume, kAudioUnitScope_Input, 0, Float32(volume) * (self.soundMuted ? 0.0 : 1.0), 0)
        }
    }
    
    fileprivate func setRate(_ rate: Double) {
        assert(audioPlayerRendererQueue.isCurrent())
        
        if !rate.isZero && self.paused {
            self.start()
        }
        
        #if targetEnvironment(simulator)
        if let output = self.musicOutput {
            let playing = !rate.isZero
            if output.playing != playing {
                output.playing = playing
                output.trace("play=\(output.playing) session=\(output.sessionActive)")
            }
            output.updateRate(self.baseRate)
            return
        }
        #endif
        let baseRate = self.baseRate
        
        self.bufferContext.with { context in
            if !rate.isZero {
                if case .playing = context.state {
                } else {
                    context.state = .playing(rate: baseRate, didSetRate: false)
                }
            } else {
                context.state = .paused
                CMTimebaseSetRate(context.timebase, rate: 0.0)
            }
        }
    }
    
    fileprivate func setSoundMuted(soundMuted: Bool) {
        #if targetEnvironment(simulator)
        self.musicOutput?.renderer.isMuted = soundMuted
        #endif
        self.soundMuted = soundMuted
        
        if let mixerAudioUnit = self.mixerAudioUnit {
            AudioUnitSetParameter(mixerAudioUnit, kMultiChannelMixerParam_Volume, kAudioUnitScope_Input, 0, Float32(self.volume) * (self.soundMuted ? 0.0 : 1.0), 0)
        }
    }
    
    fileprivate func reconfigureAudio(ambient: Bool) {
        self.ambient = ambient
        
        if let audioGraph = self.audioGraph {
            var isRunning: DarwinBoolean = false
            AUGraphIsRunning(audioGraph, &isRunning)
            if isRunning.boolValue {
                AUGraphStop(audioGraph)
            }
        }
        self.audioSessionControl?.setType(self.managedAudioSessionType, completion: { [weak self] in
            audioPlayerRendererQueue.async {
                guard let self else {
                    return
                }
                if let audioGraph = self.audioGraph {
                    AUGraphStart(audioGraph)
                }
            }
        })
    }
    
    fileprivate func flushBuffers(at timestamp: CMTime, completion: () -> Void) {
        assert(audioPlayerRendererQueue.isCurrent())
        
        self.endRequestingFrames()
        self.pendingSamples = nil
        self.audioFeatureTapPrimedActivation = -1
        #if targetEnvironment(simulator)
        if let output = self.musicOutput {
            output.seek(to: timestamp)
            completion()
            return
        }
        #endif
        self.bufferContext.with { context in
            context.buffer.clear()
            context.bufferMaxChannelSampleIndex = 0
            context.notifiedLowWater = false
            CMTimebaseSetTime(context.timebase, time: timestamp)
            
            switch context.state {
                case let .playing(rate, _):
                    context.state = .playing(rate: rate, didSetRate: false)
                case .paused:
                    break
            }
        }
        
        completion()
    }
    
    fileprivate func start() {
        assert(audioPlayerRendererQueue.isCurrent())
        
        if self.paused {
            self.paused = false
            self.acquireAudioSession()
        }
    }
    
    fileprivate func stop() {
        assert(audioPlayerRendererQueue.isCurrent())
        
        self.pendingGraphRetry = nil
        if !self.paused {
            self.paused = true
            #if targetEnvironment(simulator)
            self.musicOutput?.sessionActive = false
            #endif
            self.setRate(0.0)
            self.closeAudioUnit()
        }
    }
    
    private var managedAudioSessionType: ManagedAudioSessionType {
        if self.ambient {
            return .ambient
        } else if self.playAndRecord {
            return self.mixWithOthers ? .playWithPossiblePortOverrideAndMixWithOthers : .playWithPossiblePortOverride
        } else {
            return .play(mixWithOthers: self.mixWithOthers)
        }
    }

    private func acquireAudioSession() {
        switch self.audioSession {
            case let .manager(manager):
                self.audioSessionDisposable.set(manager.push(audioSessionType: self.managedAudioSessionType, outputMode: self.forceAudioToSpeaker ? .speakerIfNoHeadphones : .system, once: self.ambient, manualActivate: { [weak self] control in
                    audioPlayerRendererQueue.async {
                        if let strongSelf = self {
                            strongSelf.audioSessionControl = control
                            if !strongSelf.paused {
                                control.setup()
                                control.setOutputMode(strongSelf.forceAudioToSpeaker ? .speakerIfNoHeadphones : .system)
                                control.activate({ _ in
                                    audioPlayerRendererQueue.async {
                                        if let strongSelf = self, !strongSelf.paused, strongSelf.audioSessionControl === control {
                                            strongSelf.audioSessionAcquired()
                                        }
                                    }
                                })
                            }
                        }
                    }
                }, deactivate: { [weak self] temporary in
                    return Signal { subscriber in
                        audioPlayerRendererQueue.async {
                            if let strongSelf = self {
                                strongSelf.audioSessionControl = nil
                                strongSelf.pendingGraphRetry = nil
                                strongSelf.keptRenderingThroughTemporaryDeactivation = temporary
                                if !temporary {
                                    strongSelf.audioPaused()
                                    strongSelf.stop()
                                }
                                subscriber.putCompletion()
                            }
                        }
                        
                        return EmptyDisposable
                    }
                }, headsetConnectionStatusChanged: { [weak self] value in
                    audioPlayerRendererQueue.async {
                        if let strongSelf = self, !value {
                            strongSelf.audioPaused()
                        }
                    }
                }))
            case let .custom(request):
                self.audioSessionDisposable.set(request(MediaPlayerAudioSessionCustomControl(activate: { [weak self] in
                    audioPlayerRendererQueue.async {
                        if let strongSelf = self {
                            if !strongSelf.paused {
                                strongSelf.audioSessionAcquired()
                            }
                        }
                    }
                }, deactivate: { [weak self] in
                    audioPlayerRendererQueue.async {
                        if let strongSelf = self {
                            strongSelf.audioSessionControl = nil
                            strongSelf.audioPaused()
                            strongSelf.stop()
                        }
                    }
                })))
        }
    }
    
    private func startAudioUnit() {
        assert(audioPlayerRendererQueue.isCurrent())
        
        if self.audioGraph == nil {
            let startTime = CFAbsoluteTimeGetCurrent()
            
            var maybeAudioGraph: AUGraph?
            guard NewAUGraph(&maybeAudioGraph) == noErr, let audioGraph = maybeAudioGraph else {
                return
            }
            
            // Every early return during graph setup must release the partial graph.
            defer {
                if self.audioGraph == nil {
                    DisposeAUGraph(audioGraph)
                }
            }
            var converterNode: AUNode = 0
            var converterDescription = AudioComponentDescription()
            converterDescription.componentType = kAudioUnitType_FormatConverter
            converterDescription.componentSubType = kAudioUnitSubType_AUConverter
            converterDescription.componentManufacturer = kAudioUnitManufacturer_Apple
            guard AUGraphAddNode(audioGraph, &converterDescription, &converterNode) == noErr else {
                return
            }
            
            var timePitchNode: AUNode = 0
            var timePitchDescription = AudioComponentDescription()
            timePitchDescription.componentType = kAudioUnitType_FormatConverter
            timePitchDescription.componentSubType = kAudioUnitSubType_AUiPodTimeOther
            timePitchDescription.componentManufacturer = kAudioUnitManufacturer_Apple
            guard AUGraphAddNode(audioGraph, &timePitchDescription, &timePitchNode) == noErr else {
                return
            }
            
            var mixerNode: AUNode = 0
            var mixerDescription = AudioComponentDescription()
            mixerDescription.componentType = kAudioUnitType_Mixer
            mixerDescription.componentSubType = kAudioUnitSubType_MultiChannelMixer
            mixerDescription.componentManufacturer = kAudioUnitManufacturer_Apple
            guard AUGraphAddNode(audioGraph, &mixerDescription, &mixerNode) == noErr else {
                return
            }
            
            var equalizerNode: AUNode = 0
            var equalizerDescription = AudioComponentDescription()
            equalizerDescription.componentType = kAudioUnitType_Effect
            equalizerDescription.componentSubType = kAudioUnitSubType_NBandEQ
            equalizerDescription.componentManufacturer = kAudioUnitManufacturer_Apple
            guard AUGraphAddNode(audioGraph, &equalizerDescription, &equalizerNode) == noErr else {
                return
            }
            
            var outputNode: AUNode = 0
            var outputDesc = AudioComponentDescription()
            outputDesc.componentType = kAudioUnitType_Output
            if self.useVoiceProcessingMode {
                outputDesc.componentSubType = kAudioUnitSubType_VoiceProcessingIO
            } else {
                outputDesc.componentSubType = kAudioUnitSubType_RemoteIO
            }
            outputDesc.componentFlags = 0
            outputDesc.componentFlagsMask = 0
            outputDesc.componentManufacturer = kAudioUnitManufacturer_Apple
            guard AUGraphAddNode(audioGraph, &outputDesc, &outputNode) == noErr else {
                return
            }
            
            guard AUGraphOpen(audioGraph) == noErr else {
                return
            }
            
            guard AUGraphConnectNodeInput(audioGraph, converterNode, 0, timePitchNode, 0) == noErr else {
                return
            }
            
            guard AUGraphConnectNodeInput(audioGraph, timePitchNode, 0, mixerNode, 0) == noErr else {
                return
            }
            
            guard AUGraphConnectNodeInput(audioGraph, mixerNode, 0, equalizerNode, 0) == noErr else {
                return
            }
            
            guard AUGraphConnectNodeInput(audioGraph, equalizerNode, 0, outputNode, 0) == noErr else {
                return
            }
            
            var maybeConverterAudioUnit: AudioComponentInstance?
            guard AUGraphNodeInfo(audioGraph, converterNode, &converterDescription, &maybeConverterAudioUnit) == noErr, let converterAudioUnit = maybeConverterAudioUnit else {
                return
            }
            
            var maybeTimePitchAudioUnit: AudioComponentInstance?
            guard AUGraphNodeInfo(audioGraph, timePitchNode, &timePitchDescription, &maybeTimePitchAudioUnit) == noErr, let timePitchAudioUnit = maybeTimePitchAudioUnit else {
                return
            }
            AudioUnitSetParameter(timePitchAudioUnit, kTimePitchParam_Rate, kAudioUnitScope_Global, 0, Float32(self.baseRate), 0)
            
            var maybeMixerAudioUnit: AudioComponentInstance?
            guard AUGraphNodeInfo(audioGraph, mixerNode, &mixerDescription, &maybeMixerAudioUnit) == noErr, let mixerAudioUnit = maybeMixerAudioUnit else {
                return
            }
            
            var maybeEqualizerAudioUnit: AudioComponentInstance?
            guard AUGraphNodeInfo(audioGraph, equalizerNode, &equalizerDescription, &maybeEqualizerAudioUnit) == noErr, let equalizerAudioUnit = maybeEqualizerAudioUnit else {
                return
            }
  
            if self.forAudioVideoMessage && !self.ambient {
                AudioUnitSetParameter(equalizerAudioUnit, kAUNBandEQParam_GlobalGain, kAudioUnitScope_Global, 0, self.forceAudioToSpeaker ? 0.0 : 12.0, 0)
            } else if self.soundMuted {
                AudioUnitSetParameter(equalizerAudioUnit, kAUNBandEQParam_GlobalGain, kAudioUnitScope_Global, 0, 0.0, 0)
            }
            
            var maybeOutputAudioUnit: AudioComponentInstance?
            guard AUGraphNodeInfo(audioGraph, outputNode, &outputDesc, &maybeOutputAudioUnit) == noErr, let outputAudioUnit = maybeOutputAudioUnit else {
                return
            }
            
            var outputAudioFormat = audioRendererNativeStreamDescription()
            
            AudioUnitSetProperty(converterAudioUnit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &outputAudioFormat, UInt32(MemoryLayout<AudioStreamBasicDescription>.size))
            
            var streamFormat = AudioStreamBasicDescription()
            AudioUnitSetProperty(converterAudioUnit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Output, 0, &streamFormat, UInt32(MemoryLayout<AudioStreamBasicDescription>.size))
            AudioUnitSetProperty(timePitchAudioUnit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &streamFormat, UInt32(MemoryLayout<AudioStreamBasicDescription>.size))
            AudioUnitSetProperty(mixerAudioUnit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &streamFormat, UInt32(MemoryLayout<AudioStreamBasicDescription>.size))
            AudioUnitSetProperty(equalizerAudioUnit, kAudioUnitProperty_StreamFormat, kAudioUnitScope_Input, 0, &streamFormat, UInt32(MemoryLayout<AudioStreamBasicDescription>.size))
            
            var callbackStruct = AURenderCallbackStruct()
            callbackStruct.inputProc = rendererInputProc
            callbackStruct.inputProcRefCon = UnsafeMutableRawPointer(bitPattern: intptr_t(self.bufferContextId))
            
            guard AUGraphSetNodeInputCallback(audioGraph, converterNode, 0, &callbackStruct) == noErr else {
                return
            }
            
            var one: UInt32 = 1
            guard AudioUnitSetProperty(outputAudioUnit, kAudioOutputUnitProperty_EnableIO, kAudioUnitScope_Output, kOutputBus, &one, 4) == noErr else {
                return
            }
            
            var maximumFramesPerSlice: UInt32 = 4096
            AudioUnitSetProperty(converterAudioUnit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maximumFramesPerSlice, 4)
            AudioUnitSetProperty(timePitchAudioUnit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maximumFramesPerSlice, 4)
            AudioUnitSetProperty(mixerAudioUnit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maximumFramesPerSlice, 4)
            AudioUnitSetProperty(equalizerAudioUnit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maximumFramesPerSlice, 4)
            AudioUnitSetProperty(outputAudioUnit, kAudioUnitProperty_MaximumFramesPerSlice, kAudioUnitScope_Global, 0, &maximumFramesPerSlice, 4)
            
            AudioUnitSetParameter(mixerAudioUnit, kMultiChannelMixerParam_Volume, kAudioUnitScope_Input, 0, Float32(self.volume) * (self.soundMuted ? 0.0 : 1.0), 0)
                        
            guard AUGraphInitialize(audioGraph) == noErr else {
                return
            }
            
            print("\(CFAbsoluteTimeGetCurrent()) MediaPlayerAudioRenderer initialize audio unit: \((CFAbsoluteTimeGetCurrent() - startTime) * 1000.0) ms")
            
            self.audioGraph = audioGraph
            self.timePitchAudioUnit = timePitchAudioUnit
            self.mixerAudioUnit = mixerAudioUnit
            self.equalizerAudioUnit = equalizerAudioUnit
            self.outputAudioUnit = outputAudioUnit
        }
    }
    
    private func audioSessionAcquired(retrying: Bool = false) {
        assert(audioPlayerRendererQueue.isCurrent())
        self.pendingGraphRetry = nil
        #if targetEnvironment(simulator)
        if let output = self.musicOutput {
            output.sessionActive = true
            output.trace("session active")
            self.keptRenderingThroughTemporaryDeactivation = false
            output.updateRate(self.baseRate)
            self.checkBuffer()
            return
        }
        #endif
        self.startAudioUnit()
        
        let keptRenderingThroughTemporaryDeactivation = self.keptRenderingThroughTemporaryDeactivation
        self.keptRenderingThroughTemporaryDeactivation = false
        
        if let audioGraph = self.audioGraph {
            let startTime = CFAbsoluteTimeGetCurrent()
            
            // The graph thinks it is running, but the system may have stopped its I/O with the session
            // (CallKit's deactivation at a call's end), and starting a running graph does nothing. Restart
            // it, unless it kept rendering through a temporary deactivation on purpose.
            var isRunning: DarwinBoolean = false
            if !keptRenderingThroughTemporaryDeactivation, AUGraphIsRunning(audioGraph, &isRunning) == noErr, isRunning.boolValue {
                let status = AUGraphStop(audioGraph)
                if status != noErr {
                    Logger.shared.log("AudioPlayerRenderer", "AUGraphStop before restart error \(status)")
                }
                // While the I/O was stopped the timebase ran on without audio. Have the first render after
                // the restart anchor it to the audio again (as flushBuffers does), or video and the end of
                // the track would run ahead of the sound.
                self.bufferContext.with { context in
                    if case let .playing(rate, _) = context.state {
                        context.state = .playing(rate: rate, didSetRate: false)
                    }
                }
            }
            
            let status = AUGraphStart(audioGraph)
            if status == noErr {
                print("\(CFAbsoluteTimeGetCurrent()) MediaPlayerAudioRenderer start audio unit: \((CFAbsoluteTimeGetCurrent() - startTime) * 1000.0) ms")
                return
            }
            Logger.shared.log("AudioPlayerRenderer", "AUGraphStart error \(status)")
            self.closeAudioUnit()
        } else {
            Logger.shared.log("AudioPlayerRenderer", "Audio graph setup failed")
        }

        // A route change may briefly leave the output unavailable. Retry once
        // on the same activation, then let the UI offer playback again.
        if retrying {
            self.stop()
            self.audioPaused()
        } else {
            let token = UUID()
            self.pendingGraphRetry = token
            audioPlayerRendererQueue.after(0.3) { [weak self] in
                guard let self, !self.paused, self.pendingGraphRetry == token else {
                    return
                }
                self.audioSessionAcquired(retrying: true)
            }
        }
    }
    
    private func closeAudioUnit() {
        assert(audioPlayerRendererQueue.isCurrent())
        
        if let audioGraph = self.audioGraph {
            var status = noErr
            
            // A graph restart reuses the decoder. Only a seek discards its queued PCM.
            status = AUGraphStop(audioGraph)
            if status != noErr {
                Logger.shared.log("AudioPlayerRenderer", "AUGraphStop error \(status)")
            }
            
            status = AUGraphUninitialize(audioGraph)
            if status != noErr {
                Logger.shared.log("AudioPlayerRenderer", "AUGraphUninitialize error \(status)")
            }
            
            status = AUGraphClose(audioGraph)
            if status != noErr {
                Logger.shared.log("AudioPlayerRenderer", "AUGraphClose error \(status)")
            }
            
            status = DisposeAUGraph(audioGraph)
            if status != noErr {
                Logger.shared.log("AudioPlayerRenderer", "DisposeAUGraph error \(status)")
            }
            
            self.audioGraph = nil
            self.timePitchAudioUnit = nil
            self.mixerAudioUnit = nil
            self.equalizerAudioUnit = nil
            self.outputAudioUnit = nil
        }
    }
    
    func checkBuffer() {
        assert(audioPlayerRendererQueue.isCurrent())

        guard let request = self.requestingFramesContext, !request.takingFrame else {
            return
        }

        #if targetEnvironment(simulator)
        if let output = self.musicOutput {
            guard output.sessionActive else { return }
            if output.renderer.status == .failed {
                output.trace("failed code=\((output.renderer.error as NSError?)?.code ?? 0)")
                Logger.shared.log("AudioPlayerRenderer", "Music renderer failed: \(String(describing: output.renderer.error))")
                self.endRequestingFrames()
                self.stop()
                self.audioPaused()
                return
            }
            if !output.renderer.isReadyForMoreMediaData {
                request.takingFrame = true
                output.renderer.requestMediaDataWhenReady(on: audioPlayerRendererQueue.queue) { [weak self, weak request] in
                    guard let self, let request, self.requestingFramesContext === request else { return }
                    self.musicOutput?.renderer.stopRequestingMediaData()
                    request.takingFrame = false
                    self.checkBuffer()
                }
                return
            }
        }
        #endif
        // The reader may signal low water while a frame is being decoded. Drain it
        // and rearm the notification under the same lock, without re-entering it.
        var writeFailed = false
        let needsFrame = self.bufferContext.with { context -> Bool in
            if var samples = self.pendingSamples {
                let capacity = context.buffer.size - context.buffer.availableBytes
                if capacity >= PendingAudioSamples.bytesPerFrame {
                    guard samples.drain(capacity: capacity, write: { context.buffer.enqueue($0, count: $1) }) else {
                        writeFailed = true
                        return false
                    }
                    context.bufferMaxChannelSampleIndex = samples.nextSampleIndex
                    self.pendingSamples = samples.isEmpty ? nil : samples
                }
            }
            if context.buffer.availableBytes > context.lowWaterSize || self.pendingSamples != nil {
                context.notifiedLowWater = false
                return false
            }
            return true
        }
        if writeFailed {
            Logger.shared.log("AudioPlayerRenderer", "Failed to enqueue decoded PCM")
            self.endRequestingFrames()
            self.stop()
            self.audioPaused()
            return
        }
        guard needsFrame else {
            return
        }

        request.takingFrame = true
        request.queue.async { [weak self] in
            let result = request.takeFrame()
            audioPlayerRendererQueue.async {
                guard let self, self.requestingFramesContext === request else {
                    return
                }
                request.takingFrame = false
                switch result {
                case let .frame(frame):
                    self.prepareSamples(frame.sampleBuffer)
                case .restoreState, .skipFrame:
                    break
                case .noFrames, .finished:
                    #if targetEnvironment(simulator)
                    self.musicOutput?.trace("frame queue drained")
                    #endif
                    self.endRequestingFrames()
                    return
                }
                self.checkBuffer()
            }
        }
    }

    private func prepareSamples(_ buffer: CMSampleBuffer) {
        guard let block = CMSampleBufferGetDataBuffer(buffer) else {
            return
        }
        let length = CMBlockBufferGetDataLength(block)
        let pts = CMTimeConvertScale(CMSampleBufferGetPresentationTimeStamp(buffer), timescale: 44100, method: .roundAwayFromZero)
        guard pts.isNumeric, length > 0, length.isMultiple(of: PendingAudioSamples.bytesPerFrame),
              pts.value >= Int64.min + Int64(self.bufferSizeInSeconds * 44100) else {
            return
        }
        var data = Data(count: length)
        let copied = data.withUnsafeMutableBytes { bytes -> Bool in
            guard let base = bytes.baseAddress else {
                return false
            }
            return CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: base) == kCMBlockBufferNoErr
        }
        guard copied, let samples = PendingAudioSamples(data: data, sampleIndex: pts.value) else {
            return
        }
        #if targetEnvironment(simulator)
        if let output = self.musicOutput {
            let equalizer = self.bufferContext.with { $0.forkEqualizer }
            equalizer?.process(sampleBuffer: buffer)
            output.enqueue(buffer, baseRate: self.baseRate)
            let peak = data.withUnsafeBytes { bytes in
                bytes.bindMemory(to: Int16.self).reduce(0) { max($0, abs(Int($1))) }
            }
            self.audioLevelPipe.putNext(Float(peak) / 4000.0)
        } else {
            self.pendingSamples = samples
        }
        #else
        self.pendingSamples = samples
        #endif

        guard let tap = self.audioFeatureTap, tap.isActive else {
            return
        }
        if tap.activation != self.audioFeatureTapPrimedActivation {
            self.audioFeatureTapPrimedActivation = tap.activation
            // The sole writer is this queue. Copy the held audio outside the render lock.
            let (span, tailIndex) = self.bufferContext.with { context in
                let span = context.buffer.tailSpan()
                return (span, context.bufferMaxChannelSampleIndex - Int64(span.count / PendingAudioSamples.bytesPerFrame))
            }
            if let bytes = span.bytes, span.count > 0 {
                tap.feed(Data(bytes: bytes, count: span.count), sampleIndex: tailIndex, restart: true)
            }
        }
        tap.feed(data, sampleIndex: pts.value)
    }

    fileprivate func beginRequestingFrames(queue: DispatchQueue, takeFrame: @escaping () -> MediaTrackFrameResult) {
        assert(audioPlayerRendererQueue.isCurrent())
        
        if let _ = self.requestingFramesContext {
            return
        }
        
        self.requestingFramesContext = RequestingFramesContext(queue: queue, takeFrame: takeFrame)
        
        self.checkBuffer()
    }
    
    func endRequestingFrames() {
        assert(audioPlayerRendererQueue.isCurrent())
        
        #if targetEnvironment(simulator)
        self.musicOutput?.renderer.stopRequestingMediaData()
        #endif
        self.requestingFramesContext = nil
    }
}

private func audioRendererNativeStreamDescription() -> AudioStreamBasicDescription {
    var canonicalBasicStreamDescription = AudioStreamBasicDescription()
    canonicalBasicStreamDescription.mSampleRate = 44100.00
    canonicalBasicStreamDescription.mFormatID = kAudioFormatLinearPCM
    canonicalBasicStreamDescription.mFormatFlags = kAudioFormatFlagIsSignedInteger | kAudioFormatFlagsNativeEndian | kAudioFormatFlagIsPacked
    canonicalBasicStreamDescription.mFramesPerPacket = 1
    canonicalBasicStreamDescription.mChannelsPerFrame = 2
    canonicalBasicStreamDescription.mBytesPerFrame = 2 * 2
    canonicalBasicStreamDescription.mBitsPerChannel = 8 * 2
    canonicalBasicStreamDescription.mBytesPerPacket = 2 * 2
    return canonicalBasicStreamDescription
}

public final class MediaPlayerAudioSessionCustomControl {
    public let activate: () -> Void
    public let deactivate: () -> Void
    
    public init(activate: @escaping () -> Void, deactivate: @escaping () -> Void) {
        self.activate = activate
        self.deactivate = deactivate
    }
}

public enum MediaPlayerAudioSessionControl {
    case manager(ManagedAudioSession)
    case custom((MediaPlayerAudioSessionCustomControl) -> Disposable)
}

public final class MediaPlayerAudioRenderer {
    private var contextRef: Unmanaged<AudioPlayerRendererContext>?
    
    private let audioClock: CMClock
    public let audioTimebase: CMTimebase
    
    public init(audioSession: MediaPlayerAudioSessionControl, forAudioVideoMessage: Bool = false, playAndRecord: Bool, useVoiceProcessingMode: Bool = false, soundMuted: Bool, ambient: Bool, mixWithOthers: Bool, forceAudioToSpeaker: Bool, baseRate: Double, audioLevelPipe: ValuePipe<Float>, audioFeatureTap: MediaPlayerAudioFeatureTap? = nil, updatedRate: @escaping () -> Void, audioPaused: @escaping () -> Void, forkEqualizerKind: ForkPlaybackEqualizerKind? = nil) {
        var audioClock: CMClock?
        CMAudioClockCreate(allocator: nil, clockOut: &audioClock)
        if audioClock == nil {
            audioClock = CMClockGetHostTimeClock()
        }
        self.audioClock = audioClock!
        
        var audioTimebase: CMTimebase?
        #if os(macOS)
        CMTimebaseCreateWithMasterClock(allocator: nil, masterClock: audioClock!, timebaseOut: &audioTimebase)
        #else
        CMTimebaseCreateWithSourceClock(allocator: nil, sourceClock: audioClock!, timebaseOut: &audioTimebase)
        #endif
        #if targetEnvironment(simulator)
        let musicOutput: SimulatorMusicOutput?
        if forkEqualizerKind == .audio && !forAudioVideoMessage && !playAndRecord && !useVoiceProcessingMode {
            let output = SimulatorMusicOutput(muted: soundMuted, updatedRate: updatedRate)
            musicOutput = output
            audioTimebase = output.synchronizer.timebase
        } else {
            musicOutput = nil
        }
        #endif
        self.audioTimebase = audioTimebase!
        
        audioPlayerRendererQueue.async {
            let context = AudioPlayerRendererContext(controlTimebase: audioTimebase!, audioSession: audioSession, forAudioVideoMessage: forAudioVideoMessage, playAndRecord: playAndRecord, useVoiceProcessingMode: useVoiceProcessingMode, soundMuted: soundMuted, ambient: ambient, mixWithOthers: mixWithOthers, forceAudioToSpeaker: forceAudioToSpeaker, baseRate: baseRate, audioLevelPipe: audioLevelPipe, audioFeatureTap: audioFeatureTap, updatedRate: updatedRate, audioPaused: audioPaused, forkEqualizerKind: forkEqualizerKind)
            #if targetEnvironment(simulator)
            context.musicOutput = musicOutput
            #endif
            self.contextRef = Unmanaged.passRetained(context)
        }
    }
    
    deinit {
        let contextRef = self.contextRef
        audioPlayerRendererQueue.async {
            contextRef?.release()
        }
    }
    
    public func start() {
        audioPlayerRendererQueue.async {
            if let contextRef = self.contextRef {
                let context = contextRef.takeUnretainedValue()
                context.start()
            }
        }
    }
    
    public func stop() {
        audioPlayerRendererQueue.async {
            if let contextRef = self.contextRef {
                let context = contextRef.takeUnretainedValue()
                context.stop()
            }
        }
    }
    
    public func setSoundMuted(soundMuted: Bool) {
        audioPlayerRendererQueue.async {
            if let contextRef = self.contextRef {
                let context = contextRef.takeUnretainedValue()
                context.setSoundMuted(soundMuted: soundMuted)
            }
        }
    }
    
    public func reconfigureAudio(ambient: Bool) {
        audioPlayerRendererQueue.async {
            if let contextRef = self.contextRef {
                let context = contextRef.takeUnretainedValue()
                context.reconfigureAudio(ambient: ambient)
            }
        }
    }
    
    public func setRate(_ rate: Double) {
        audioPlayerRendererQueue.async {
            if let contextRef = self.contextRef {
                let context = contextRef.takeUnretainedValue()
                context.setRate(rate)
            }
        }
    }
    
    public func setBaseRate(_ baseRate: Double) {
        audioPlayerRendererQueue.async {
            if let contextRef = self.contextRef {
                let context = contextRef.takeUnretainedValue()
                context.setBaseRate(baseRate)
            }
        }
    }
    
    public func setVolume(_ volume: Double) {
        audioPlayerRendererQueue.async {
            if let contextRef = self.contextRef {
                let context = contextRef.takeUnretainedValue()
                context.setVolume(volume)
            }
        }
    }
    
    public func beginRequestingFrames(queue: DispatchQueue, takeFrame: @escaping () -> MediaTrackFrameResult) {
        audioPlayerRendererQueue.async {
            if let contextRef = self.contextRef {
                let context = contextRef.takeUnretainedValue()
                context.beginRequestingFrames(queue: queue, takeFrame: takeFrame)
            }
        }
    }
    
    public func flushBuffers(at timestamp: CMTime, completion: @escaping () -> Void) {
        audioPlayerRendererQueue.async {
            if let contextRef = self.contextRef {
                let context = contextRef.takeUnretainedValue()
                context.flushBuffers(at: timestamp, completion: completion)
            }
        }
    }
    
    public func setForceAudioToSpeaker(_ value: Bool) {
        audioPlayerRendererQueue.async {
            if let contextRef = self.contextRef {
                let context = contextRef.takeUnretainedValue()
                context.forceAudioToSpeaker = value
            }
        }
    }
}

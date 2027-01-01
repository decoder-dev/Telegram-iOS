import AVFoundation
import CoreMedia
import CoreVideo
import DualRoundVideoModel
import Foundation
import ImageIO

public final class DualRoundVideoExportArtifact {
    public let movieURL: URL
    public let thumbnailURL: URL
    private let directory: URL
    fileprivate init(directory: URL) {
        self.directory = directory
        movieURL = directory.appendingPathComponent("visible.mp4")
        thumbnailURL = directory.appendingPathComponent("visible.jpg")
    }
    /// Hold the artifact until Photos/share-sheet completion, not merely until presentation.
    public func remove() { try? FileManager.default.removeItem(at: directory) }
    deinit { remove() }
}

public final class DualRoundVideoExportJob {
    private let lock = NSLock()
    private var cancelled = false
    public func cancel() { lock.lock(); cancelled = true; lock.unlock() }
    fileprivate var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
}

public enum DualRoundVideoSafeExporter {
    /// Requires authorized *local*, non-protected media and the exact validated events of that same message.
    /// The caller must still enforce noforwards/view-once/lock rules before calling and before presentation.
    /// Completion (once) and monotonic, throttled progress run on the main queue. No egress integration by default.
    @discardableResult public static func start(source: URL, events: DualRoundVideoDisplayEvents,
        progress: @escaping (Double) -> Void, completion: @escaping (Result<DualRoundVideoExportArtifact, Error>) -> Void
    ) -> DualRoundVideoExportJob {
        let run = SafeExportRun(source, events, progress, completion)
        run.queue.async { run.begin() }
        return run.job
    }
}

private final class SafeExportRun {
    let queue = DispatchQueue(label: "BananaGram.visible-round-export", qos: .utility)
    private static let slot=DispatchSemaphore(value:1)
    private var ownsSlot=false
    private func releaseSlot() { if ownsSlot { ownsSlot=false; Self.slot.signal() } }
    let job = DualRoundVideoExportJob()
    let source: URL; let events: DualRoundVideoDisplayEvents
    let progress: (Double) -> Void; let completion: (Result<DualRoundVideoExportArtifact, Error>) -> Void
    var asset: AVURLAsset?; var reader: AVAssetReader?; var writer: AVAssetWriter?
    var videoIn: AVAssetWriterInput?; var audioIn: AVAssetWriterInput?
    var videoOut: AVAssetReaderTrackOutput?; var audioOut: AVAssetReaderTrackOutput?
    var adapter: AVAssetWriterInputPixelBufferAdaptor?; var raster: DisplayRaster?
    var artifact: DualRoundVideoExportArtifact?
    var timeRange = CMTimeRange.invalid
    var videoCount = 0; var audioCount = 0; var lastAudio: CMTime?; var lastProgress = -0.05
    var videoDone = false; var audioDone = false; var finished = false
    let deadline = ProcessInfo.processInfo.systemUptime + 300
    init(_ source: URL, _ events: DualRoundVideoDisplayEvents, _ progress: @escaping (Double)->Void,
         _ completion: @escaping (Result<DualRoundVideoExportArtifact, Error>)->Void) {
        self.source=source; self.events=events; self.progress=progress; self.completion=completion
    }

    func check() throws {
        if job.isCancelled { throw SafeExportFailure.cancelled }
        if ProcessInfo.processInfo.systemUptime > deadline { throw SafeExportFailure.timeout }
    }

    func begin() {
        do {
            try check()
            guard Self.slot.wait(timeout:.now()) == .success else { throw SafeExportFailure.busy }
            ownsSlot=true
            guard source.isFileURL else { throw SafeExportFailure.unsupportedTrack }
            let file=try source.resourceValues(forKeys:[.isRegularFileKey,.fileSizeKey])
            guard file.isRegularFile == true, let bytes=file.fileSize, (1...134217728).contains(bytes),
                  (1...1024).contains(events.events.count) else { throw SafeExportFailure.unsupportedTrack }
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("visible-round-"+String(ProcessInfo.processInfo.processIdentifier)+"-"+UUID().uuidString,isDirectory:true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories:false, attributes:[.posixPermissions: 0o700])
            let owned = DualRoundVideoExportArtifact(directory:dir); artifact=owned
            let a = AVURLAsset(url:source, options:[AVURLAssetPreferPreciseDurationAndTimingKey:true,
                AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue])
            self.asset = a
            guard !a.hasProtectedContent, a.tracks(withMediaType:.video).count == 1, let video = a.tracks(withMediaType:.video).first,
                  a.tracks(withMediaType:.audio).count <= 1, video.isEnabled,
                  video.formatDescriptions.count == 1 else { throw SafeExportFailure.unsupportedTrack }
            // Events/rects are in coded pixel space. Ambiguous rotated, mirrored, anamorphic, cropped or scaled
            // source tracks are rejected, NOT corrected by rotating the packed atlas and then applying stale rects.
            let desc = video.formatDescriptions[0] as! CMVideoFormatDescription
            let dimensions = CMVideoFormatDescriptionGetDimensions(desc)
            let aperture = CMVideoFormatDescriptionGetCleanAperture(desc, originIsAtTopLeft:true)
            let bounds = CGRect(x:0,y:0,width:events.frameWidth,height:events.frameHeight)
            guard Int(dimensions.width) == events.frameWidth, Int(dimensions.height) == events.frameHeight,
                  video.naturalSize == bounds.size, video.preferredTransform == .identity, aperture == bounds,
                  CMVideoFormatDescriptionGetPresentationDimensions(desc, usePixelAspectRatio:true, useCleanAperture:true) == bounds.size else { throw SafeExportFailure.unsupportedTrack }
            timeRange = video.timeRange
            guard timeRange.isValid, timeRange.start.isNumeric, timeRange.start >= .zero,
                  timeRange.start.epoch == 0, timeRange.duration.epoch == 0,
                  abs(a.duration.seconds-timeRange.end.seconds) <= 0.05 else { throw SafeExportFailure.badClock }
            let side = 384
            raster = try DisplayRaster(events:events, scale:video.naturalTimeScale,duration:timeRange.duration,side:side)
            let r = try AVAssetReader(asset:a)
            let w = try AVAssetWriter(outputURL:owned.movieURL,fileType:.mp4)
            reader = r; writer = w
            let vo = AVAssetReaderTrackOutput(track:video,outputSettings:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA])
            vo.alwaysCopiesSampleData = false
            let vi = AVAssetWriterInput(mediaType:.video,outputSettings:[AVVideoCodecKey:AVVideoCodecType.h264,
                AVVideoWidthKey:side,AVVideoHeightKey:side,AVVideoCompressionPropertiesKey:[
                    AVVideoAverageBitRateKey:1500000,AVVideoAllowFrameReorderingKey:false]])
            vi.mediaTimeScale = video.naturalTimeScale
            vi.expectsMediaDataInRealTime = false
            let pa = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput:vi,sourcePixelBufferAttributes:[
                kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String:side,kCVPixelBufferHeightKey as String:side])
            guard r.canAdd(vo), w.canAdd(vi) else { throw SafeExportFailure.encode }
            r.add(vo); w.add(vi); videoIn=vi; videoOut=vo; adapter=pa
            if let audio = a.tracks(withMediaType:.audio).first {
                guard audio.isEnabled, audio.formatDescriptions.count == 1,
                      let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(audio.formatDescriptions[0] as! CMAudioFormatDescription)?.pointee,
                      (1...2).contains(asbd.mChannelsPerFrame), (8000...48000).contains(asbd.mSampleRate),
                      audio.timeRange.start >= timeRange.start, audio.timeRange.end <= timeRange.end else { throw SafeExportFailure.unsupportedTrack }
                let ao = AVAssetReaderTrackOutput(track:audio,outputSettings:[AVFormatIDKey:kAudioFormatLinearPCM,
                    AVLinearPCMBitDepthKey:16,AVLinearPCMIsFloatKey:false,AVLinearPCMIsBigEndianKey:false,AVLinearPCMIsNonInterleaved:false])
                let ai = AVAssetWriterInput(mediaType:.audio,outputSettings:[AVFormatIDKey:kAudioFormatMPEG4AAC,
                    AVSampleRateKey:asbd.mSampleRate,AVNumberOfChannelsKey:Int(asbd.mChannelsPerFrame),AVEncoderBitRateKey:64000])
                guard r.canAdd(ao), w.canAdd(ai) else { throw SafeExportFailure.encode }
                r.add(ao); w.add(ai); audioIn=ai; audioOut=ao
            } else { audioDone = true }
            // Only re-encoded pixels and PCM-derived sound enter the new file. No text, alternate tracks,
            // timed metadata, source chapters, thumbnail, codec packets, or raw URL are copied out.
            guard w.startWriting(), r.startReading() else { throw SafeExportFailure.decode }
            w.startSession(atSourceTime:timeRange.start)
            pump()
        } catch { fail(error) }
    }
    func pump() {
        guard !finished else { return }
        do {
            try check()
            guard let r=reader, let w=writer, let vo=videoOut, let vi=videoIn, let pa=adapter, let raster,
                  w.status == .writing, r.status == .reading || r.status == .completed else { throw SafeExportFailure.encode }
            var worked = false
            for _ in 0..<4 {
                try autoreleasepool {
                    if !videoDone && vi.isReadyForMoreMediaData {
                        if let sample = vo.copyNextSampleBuffer() {
                            let pts = CMSampleBufferGetPresentationTimeStamp(sample)
                            guard pts.isNumeric, pts.epoch == 0, CMSampleBufferGetNumSamples(sample)==1, pts >= timeRange.start,
                                  pts < timeRange.end, videoCount < 4000, let src = CMSampleBufferGetImageBuffer(sample),
                                  let pool = pa.pixelBufferPool else { throw SafeExportFailure.decode }
                            var output: CVPixelBuffer?
                            guard CVPixelBufferPoolCreatePixelBufferWithAuxAttributes(nil,pool,[kCVPixelBufferPoolAllocationThresholdKey:8] as CFDictionary,&output)==kCVReturnSuccess, let output else { throw SafeExportFailure.encode }
                            let elapsed = CMTimeSubtract(pts,timeRange.start)
                            try raster.render(src,elapsed:elapsed,into:output,isCancelled:{ self.job.isCancelled })
                            guard pa.append(output,withPresentationTime:pts) else { throw SafeExportFailure.encode }
                            videoCount += 1; worked = true
                            let value = min(0.98,elapsed.seconds/timeRange.duration.seconds)
                            if value-lastProgress >= 0.025 {
                                lastProgress = value; DispatchQueue.main.async { self.progress(value) }
                            }
                        } else { vi.markAsFinished(); videoDone = true }
                    }
                    if !audioDone, let ai=audioIn, let ao=audioOut, ai.isReadyForMoreMediaData {
                        if let sample=ao.copyNextSampleBuffer() {
                            let pts=CMSampleBufferGetPresentationTimeStamp(sample)
                            guard pts.isNumeric, pts.epoch == 0, pts >= timeRange.start, pts < timeRange.end,
                                  lastAudio.map({pts > $0}) ?? true, CMSampleBufferGetNumSamples(sample)>0,
                                  audioCount < 20000, ai.append(sample) else { throw SafeExportFailure.encode }
                            lastAudio=pts; audioCount+=1; worked=true
                        } else { ai.markAsFinished(); audioDone = true }
                    }
                }
            }
            if videoDone && audioDone {
                guard r.status == .completed, videoCount>0, audioIn == nil || audioCount>0 else { throw SafeExportFailure.decode }
                w.endSession(atSourceTime:timeRange.end)
                w.finishWriting { self.queue.async { self.verify() } }
                // Writer finalization is asynchronous. Cancellation and timeout must still tear down partials.
                watchWriter()
            } else if worked { queue.async { self.pump() } }
            else { queue.asyncAfter(deadline:.now()+0.01){ self.pump() } }
        } catch { fail(error) }
    }
    func watchWriter() {
        guard !finished else { return }
        do { try check() } catch { fail(error); return }
        queue.asyncAfter(deadline:.now()+0.25){ self.watchWriter() }
    }
    func verify() {
        guard !finished else { return }
        do {
            try check()
            guard writer?.status == .completed, let art=artifact, let raster else { throw SafeExportFailure.encode }
            let clean = AVURLAsset(url:art.movieURL)
            let vs = clean.tracks(withMediaType:.video), a = clean.tracks(withMediaType:.audio)
            guard vs.count == 1, a.count == (audioIn == nil ? 0:1), clean.tracks.count == vs.count+a.count,
                  vs[0].naturalSize == CGSize(width:raster.side,height:raster.side), vs[0].preferredTransform == .identity,
                  abs(clean.duration.seconds-timeRange.duration.seconds)<0.08,
                  let vd=vs[0].formatDescriptions.first, CMFormatDescriptionGetMediaSubType(vd as! CMFormatDescription)==kCMVideoCodecType_H264
            else { throw SafeExportFailure.invalidResult }
            if let track=a.first {
                guard let ad=track.formatDescriptions.first, CMFormatDescriptionGetMediaSubType(ad as! CMFormatDescription)==kAudioFormatMPEG4AAC,
                      let original=asset?.tracks(withMediaType:.audio).first,
                      abs(track.timeRange.duration.seconds-original.timeRange.duration.seconds)<0.08,
                      abs(track.timeRange.start.seconds-(original.timeRange.start.seconds-timeRange.start.seconds))<0.08
                else { throw SafeExportFailure.invalidResult }
            }
            // The first decoded frame of the FINISHED square movie, never the atlas or its metadata thumbnail.
            let generator=AVAssetImageGenerator(asset:clean)
            generator.requestedTimeToleranceBefore = .zero; generator.requestedTimeToleranceAfter = .zero
            generator.maximumSize = CGSize(width:192,height:192)
            let image=try generator.copyCGImage(at:.zero,actualTime:nil)
            guard let target=CGImageDestinationCreateWithURL(art.thumbnailURL as CFURL,"public.jpeg" as CFString,1,nil) else { throw SafeExportFailure.invalidResult }
            CGImageDestinationAddImage(target,image,[kCGImageDestinationLossyCompressionQuality:0.86] as CFDictionary)
            guard CGImageDestinationFinalize(target) else { throw SafeExportFailure.invalidResult }
            try check(); finished=true; artifact=nil; releaseSlot()
            DispatchQueue.main.async {
                if self.job.isCancelled { art.remove(); self.completion(.failure(SafeExportFailure.cancelled)) }
                else { self.progress(1); self.completion(.success(art)) }
            }
        } catch { fail(error) }
    }
    func fail(_ error: Error) {
        guard !finished else { return }; finished=true
        if reader?.status == .reading { reader?.cancelReading() }
        if writer?.status == .writing { writer?.cancelWriting() }
        artifact?.remove(); artifact=nil; releaseSlot()
        DispatchQueue.main.async { self.completion(.failure(error)) }
    }
}

import AVFoundation
import CoreGraphics
import DualRoundVideoModel
import Foundation

/// Standalone, local AVFoundation proof. No account, entitlement switch or enqueue code.
@main
struct GalleryMaskProof {
    static func main() throws {
        let args = CommandLine.arguments
        guard args.count == 7, let tag = Int(args[1]), let shape = DualRoundVideoShape(rawValue: tag),
              shape != .circle else { throw err() }
        let n = 240
        let side = CGFloat(n)
        let r = DualRoundVideoLayout.square(in: CGRect(x: 0, y: 0, width: side, height: side)).width / 2
        // Independent reference: sample the public radial function in screen coordinates;
        // do not reuse the exporter path, its reflection or the rasterizer.
        var labels = Data(capacity: n * n)
        for y in 0..<n {
            for x in 0..<n {
                let dx = CGFloat(x) + 0.5 - side / 2, dy = CGFloat(y) + 0.5 - side / 2
                let d = hypot(dx, dy) - r * shape.profile.radius(at: atan2(dy, dx))
                labels.append(d > 5 ? 0 : (d < -9 ? 255 : 128))
            }
        }
        try labels.write(to: URL(fileURLWithPath: args[3]))
        if args[2] == "reference" { return }
        guard args[2] == "export" else { throw err() }
        let source = AVURLAsset(url: URL(fileURLWithPath: args[4]))
        let videos = source.tracks(withMediaType: .video)
        guard videos.count == 1, let track = videos.first,
              let session = AVAssetExportSession(asset: source, presetName: AVAssetExportPresetHighestQuality) else { throw err() }
        let comp = AVMutableVideoComposition()
        comp.renderSize = CGSize(width: side, height: side)
        comp.frameDuration = CMTime(value: 1, timescale: 30)
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        layer.setTransform(track.preferredTransform, at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: source.duration)
        instruction.layerInstructions = [layer]
        comp.instructions = [instruction]
        guard BananaGalleryShapeSanitizer.install(shape: shape, on: comp) else { throw err() }
        session.videoComposition = comp
        session.outputFileType = .mp4
        let out = URL(fileURLWithPath: args[5])
        session.outputURL = out
        let done = DispatchSemaphore(value: 0)
        session.exportAsynchronously { done.signal() }
        let deadline = Date().addingTimeInterval(90)
        while done.wait(timeout: .now()) != .success {
            guard Date() < deadline else { session.cancelExport(); throw err() }
            RunLoop.current.run(until: Date().addingTimeInterval(0.03))
        }
        guard session.status == .completed,
              let jpeg = BananaGalleryShapeSanitizer.thumbnail(fromEncodedURL: out) else { throw session.error ?? err() }
        try jpeg.write(to: URL(fileURLWithPath: args[6]))
    }
    private static func err() -> Error { NSError(domain: "GalleryMaskProof", code: 1) }
}

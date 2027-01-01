import AVFoundation
import CoreGraphics
import DualRoundVideoModel
import QuartzCore
import Foundation
import ImageIO

/// Only for the new non-circle gallery format. A display mask or metadata is NOT a
/// redaction: a recipient can always decode the original video and its thumbnail.
enum BananaGalleryShapeSanitizer {
    // No remote setting, Debug switch or entitlement opens this gate. Change in source
    // only after the exact native marker/old-player, rotated media and picker QA passes.
    static let nativeExportVerified = false

    /// No API accepting an input Photos asset: the caller supplies only the completed
    /// export URL, and even a missing JPEG rejects the shaped send.
    static func thumbnail(fromEncodedURL url: URL) -> Data? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 240, height: 240)
        guard let image = try? generator.copyCGImage(at: .zero, actualTime: nil) else { return nil }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data as CFMutableData, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.7] as CFDictionary)
        guard CGImageDestinationFinalize(destination), data.length > 0 else { return nil }
        return data as Data
    }

    /// Flatten a black matte into every frame during the existing single AVFoundation
    /// export. No second track/sidecar, playback-only layer or post-export re-encode.
    /// A bystander decoding the square file never needs to understand display metadata.
    static func install(shape: DualRoundVideoShape, on composition: AVMutableVideoComposition) -> Bool {
        let size = composition.renderSize
        guard shape != .circle, size.width == size.height, size.width.isFinite,
              size.width.rounded() == size.width, (16 ... 480).contains(size.width),
              composition.animationTool == nil else { return false }
        let bounds = CGRect(origin: .zero, size: size)
        let square = DualRoundVideoLayout.square(in: bounds)
        // Keep two rendered pixels inside the preview outline, including its heart
        // notch. This is a radial, monotonic inset of the star-convex official shape.
        let radius = square.width * 0.5 - 2
        guard radius > 0 else { return false }
        let displayed = shape.profile.path(center: CGPoint(x: bounds.midX, y: bounds.midY), radius: radius)
        // The model uses UIKit screen coordinates (y down). The detached AV export
        // layer's coordinate system points up. Only the shape path is reflected.
        var intoExport = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: size.height)
        guard let hole = displayed.copy(using: &intoExport) else { return false }
        let matte = CGMutablePath()
        matte.addRect(bounds)
        matte.addPath(hole)
        let cover = CAShapeLayer()
        cover.frame = bounds
        cover.path = matte
        cover.fillRule = .evenOdd
        cover.fillColor = CGColor(gray: 0, alpha: 1)
        let root = CALayer()
        root.frame = bounds
        root.backgroundColor = CGColor(gray: 0, alpha: 1)
        root.masksToBounds = true
        let video = CALayer()
        video.frame = bounds
        root.addSublayer(video)
        root.addSublayer(cover)
        composition.animationTool = AVVideoCompositionCoreAnimationTool(postProcessingAsVideoLayer: video, in: root)
        return true
    }
}

import Foundation
import DualRoundVideoModel

/// A single, static shape selected explicitly for a one-track gallery export. Plain gallery
/// video messages retain their legacy bitstream and attributes (no v2 layout at all).
enum BananaGalleryVideoShape {
    static func events(shape: DualRoundVideoShape, width: Int32, height: Int32, tracks: Int, timescale: Int32, duration: Double) -> [DualRoundVideoDisplayEvent]? {
        guard shape != .circle, tracks == 1, timescale > 0,
              width == height, (16 ... 480).contains(width),
              duration.isFinite, duration > 0.0, duration <= 60.0 else { return nil }
        // Measured after export, not guessed from the asset or its pre-rotation track size.
        // The round square plus its 10% camera margin is exactly the exported canvas.
        let frame = CGRect(x: 0, y: 0, width: CGFloat(width), height: CGFloat(height))
        let square = DualRoundVideoLayout.square(in: frame)
        func tenths(_ value: CGFloat) -> Int32 { Int32((value * 10).rounded()) }
        let rect = DualRoundVideoDisplayRect(x: tenths(square.minX), y: tenths(square.minY), w: tenths(square.width), h: tenths(square.height))
        let events: [DualRoundVideoDisplayEvent] = [
            .init(pts: 0, isInstant: true, data: .trackMap(primary: rect, secondary: nil)),
            .init(pts: 0, isInstant: true, data: .layout(swapped: false, pip: false)),
            .init(pts: 0, isInstant: true, data: .shape(shape)),
            .init(pts: 0, isInstant: true, data: .pipCorner(left: false, bottom: false))
        ]
        let layout = DualRoundVideoDisplayEvents(events: events, frameWidth: Int(width), frameHeight: Int(height), duration: duration)
        guard case .valid = layout.check() else { return nil }
        return events
    }
}

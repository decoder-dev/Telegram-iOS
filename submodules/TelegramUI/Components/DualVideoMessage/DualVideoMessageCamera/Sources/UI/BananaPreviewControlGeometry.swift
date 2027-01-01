import Foundation

enum BananaPreviewControlGeometry {
    static func safeTarget(_ rect: CGRect, inside safe: CGRect) -> CGRect {
        guard !rect.isEmpty, rect.intersects(safe), safe.width >= 44.0, safe.height >= 44.0 else { return .zero }
        let width = min(safe.width, max(44.0, rect.width))
        let height = min(safe.height, max(44.0, rect.height))
        return CGRect(x: min(max(rect.midX - width / 2.0, safe.minX), safe.maxX - width),
                      y: min(max(rect.midY - height / 2.0, safe.minY), safe.maxY - height), width: width, height: height)
    }
    /// The physical timeline and both VoiceOver/Switch Control adjusters share this bound.
    static func limit(_ x: CGFloat, start: Bool, kept: ClosedRange<CGFloat>, width: CGFloat, minimum: CGFloat) -> ClosedRange<CGFloat> {
        guard width > 0.0, width.isFinite, x.isFinite, minimum.isFinite else { return kept }
        let minimum = min(max(0.0, minimum), width)
        if start {
            return max(min(max(x, 0.0), kept.upperBound * width - minimum) / width, 0.0) ... kept.upperBound
        } else {
            return kept.lowerBound ... min(max(min(x, width), kept.lowerBound * width + minimum) / width, 1.0)
        }
    }
    /// Keep stepped targets separate even with adjacent actual handles. Exclude the Send column entirely.
    static func handleTarget(start: Bool, in strip: CGRect, left: CGFloat, right: CGFloat) -> CGRect? {
        guard strip.width >= 88.0 else { return nil }
        let mid = min(max((left + right) / 2.0, strip.minX + 44.0), strip.maxX - 44.0)
        let x = start ? min(max(left - 22.0, strip.minX), mid - 44.0) : min(max(right - 22.0, mid), strip.maxX - 44.0)
        return CGRect(x: x, y: strip.midY - 22.0, width: 44.0, height: 44.0)
    }
}

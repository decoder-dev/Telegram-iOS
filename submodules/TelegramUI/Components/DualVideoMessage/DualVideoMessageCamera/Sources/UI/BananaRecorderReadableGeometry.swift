import Foundation

enum BananaRecorderReadableGeometry {
    static func panel(size: CGSize, near preferred: CGRect, in safe: CGRect) -> CGRect {
        guard safe.width > 0, safe.height > 0 else { return .zero }
        let w = min(max(size.width, 0), safe.width), h = min(max(size.height, 0), safe.height)
        return CGRect(x: min(max(preferred.midX - w / 2, safe.minX), safe.maxX - w),
                      y: min(max(preferred.minY, safe.minY), safe.maxY - h), width: w, height: h)
    }
    static func columns(width: CGFloat, count: Int) -> Int {
        return max(1, min(count, Int(min(10000.0, max(0, (width - 24.0) / 44.0)))))
    }
    static func timerHeight(time: CGFloat, instructions: CGFloat, stacked: Bool) -> CGFloat {
        return stacked ? ceil(max(34, time + 10) + max(44, instructions + 12)) : ceil(max(44, time + 12, instructions + 12))
    }
}

import Foundation

/// A bounded two-state visual-density policy, evaluated only by the chat's existing
/// content-position callback. No timer, display link, observer, network or storage.
public struct BananaChatChromePolicy {
    public static let compactDistance: Double = 96
    public static let restoreDistance: Double = 32
    public private(set) var isCompact = false

    public init() {}

    @discardableResult
    public mutating func update(distanceFromLatest: Double?, allowsCompact: Bool) -> Bool {
        let old = isCompact
        if !allowsCompact {
            isCompact = false
        } else if let distance = distanceFromLatest, distance.isFinite {
            if isCompact {
                if distance <= Self.restoreDistance { isCompact = false }
            } else if distance >= Self.compactDistance {
                isCompact = true
            }
        }
        return old != isCompact
    }

    public static func allowsDecorativeMotion(reduceMotion: Bool, lowPower: Bool, reduceTransparency: Bool) -> Bool {
        return !reduceMotion && !lowPower && !reduceTransparency
    }

    public static func permitsClear(requested: Bool, compact: Bool, contrastVerified: Bool, accessibilityFallback: Bool, lowPower: Bool) -> Bool {
        return requested && !compact && contrastVerified && !accessibilityFallback && !lowPower
    }
}

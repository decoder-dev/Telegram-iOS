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

/// Layout metrics for existing attachment/AI controls, measured once in the normal
/// composer pass. Width and hit rectangles agree; no overlapping invisible slop.
public enum BananaConversationComposerGeometry {
    public static func target(direct: Bool) -> Double {
        return direct ? 44.0 : 40.0
    }

    public static func lane(direct: Bool) -> Double {
        return direct ? 48.0 : 46.0
    }

    public static func panelHeight(current: Double, verticalInsets: Double, maximum: Double, direct: Bool, showsAI: Bool) -> Double {
        guard direct else { return current }
        let single = max(current, target(direct: true) + verticalInsets)
        if showsAI {
            return max(single, min(maximum, target(direct: true) * 2 + verticalInsets))
        }
        return single
    }

    public static func slotHeight(pillHeight: Double, target: Double, showsAI: Bool) -> Double {
        return min(target, max(0.0, pillHeight / (showsAI ? 2.0 : 1.0)))
    }
}

import CoreGraphics

/// Where the chat list header's title content stands (the stories' avatars or the activity spinner, then the title with
/// its lock and status) between the bar's buttons: centred in the row while it is clear of both sides, balanced between
/// them (as far from either) when it is not, and on a smooth curve between the two. A header too narrow for all of it
/// (a narrow phone, a long title in some languages) goes without the title's text and keeps the rest. The header
/// without stories (`ChatListTitleComponent`: the chat list, Contacts) places its title by the same rule, and shortens
/// the title's text where it cannot go without it.
public enum StoryPeerListTitleLayout {
    /// Kept between the content and either side of the band.
    public static let leadingMargin: CGFloat = 4.0
    public static let trailingMargin: CGFloat = 4.0
    /// How close centred content may come to a side before it starts moving toward the middle of the band; it gets
    /// there when it would touch that side.
    static let balanceRamp: CGFloat = 20.0

    /// The content's left edge in a row of `containerWidth`, the band between the buttons running from `minX` to `maxX`.
    static func contentOrigin(containerWidth: CGFloat, contentWidth: CGFloat, minX: CGFloat, maxX: CGFloat) -> CGFloat {
        return StoryPeerListTitleLayout.contentOrigin(naturalOrigin: (containerWidth - contentWidth) * 0.5, contentWidth: contentWidth, minX: minX, maxX: maxX)
    }

    /// The content's left edge when it would stand at `naturalOrigin` centred: content whose own middle is not the row's
    /// (a centred title with an emoji status after it) keeps that place while it is more than `balanceRamp` from either
    /// side.
    public static func contentOrigin(naturalOrigin: CGFloat, contentWidth: CGFloat, minX: CGFloat, maxX: CGFloat) -> CGFloat {
        let lowerBound = minX + StoryPeerListTitleLayout.leadingMargin
        let upperBound = maxX - StoryPeerListTitleLayout.trailingMargin
        let centred = naturalOrigin
        let balanced = (lowerBound + upperBound - contentWidth) * 0.5
        let closestGap = min(centred - lowerBound, upperBound - (centred + contentWidth))
        let x = max(0.0, min(1.0, 1.0 - closestGap / StoryPeerListTitleLayout.balanceRamp))
        let fraction = x * x * (3.0 - 2.0 * x)
        return centred + (balanced - centred) * fraction
    }

    /// The title's left edge (with its lock and status) when the stories are expanded and it is alone on its row: placed
    /// between the buttons like the collapsed content, so a band the right buttons narrow (a proxy) does not put the
    /// title under them. Where it is clear of both sides this is the row's centre.
    static func expandedTitleOrigin(containerWidth: CGFloat, titleWidth: CGFloat, minX: CGFloat, maxX: CGFloat) -> CGFloat {
        return StoryPeerListTitleLayout.contentOrigin(containerWidth: containerWidth, contentWidth: titleWidth, minX: minX, maxX: maxX)
    }

    /// Reserve the same space for the offline glyph and spinner. Include both
    /// margins and the lock before truncating, so the final fit check agrees.
    static func networkTextWidth(minX: CGFloat, maxX: CGFloat, hasLock: Bool) -> CGFloat {
        let available = availableContentWidth(minX: minX, maxX: maxX)
        return max(1.0, floor(available - 22.0 - 6.0 - (hasLock ? 20.0 : 0.0)))
    }

    static func networkHitFrame(indicator: CGRect, minX: CGFloat, maxX: CGFloat, hasLock: Bool) -> CGRect {
        // Leave a two-point gap before the lock button.
        let limit = hasLock ? min(maxX, indicator.maxX + 2.0) : maxX
        let width = min(44.0, max(0.0, limit - minX))
        let x = max(minX, min(indicator.midX - width * 0.5, limit - width))
        return CGRect(x: x, y: indicator.midY - 22.0, width: width, height: 44.0)
    }

    /// Whether the title's text fits, given the content's width with it.
    static func showsTitleText(contentWidth: CGFloat, minX: CGFloat, maxX: CGFloat) -> Bool {
        return contentWidth <= StoryPeerListTitleLayout.availableContentWidth(minX: minX, maxX: maxX)
    }

    /// Keep at most the avatars that fit with their overlap. The caller fades the preview when even the first
    /// avatar cannot fit, so the story animation retains a real first item to expand from.
    static func collapsedAvatarCount(itemCount: Int, availableWidth: CGFloat, itemWidth: CGFloat, itemDistance: CGFloat) -> Int {
        return min(max(0, itemCount), 1 + Int(floor(max(0.0, availableWidth - itemWidth) / itemDistance)))
    }

    /// The widest content the band holds, its margins kept. A header with nothing but its title shortens the title's
    /// text to fit it rather than dropping the text.
    public static func availableContentWidth(minX: CGFloat, maxX: CGFloat) -> CGFloat {
        return maxX - StoryPeerListTitleLayout.trailingMargin - (minX + StoryPeerListTitleLayout.leadingMargin)
    }
}

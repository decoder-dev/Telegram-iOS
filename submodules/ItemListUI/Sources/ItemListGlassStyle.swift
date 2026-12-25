import UIKit
import TelegramPresentationData

/// Grouped Settings cards on the glass list style sit over the grouped background.
/// A translucent fill lets that background read through, while text stays on the
/// same primary colours.
public func itemListGlassBlocksFillColor(theme: PresentationTheme, systemStyle: ItemListSystemStyle) -> UIColor {
    let color = theme.list.itemBlocksBackgroundColor
    guard systemStyle == .glass else {
        return color
    }
    return color.withAlphaComponent(theme.overallDarkAppearance ? 0.56 : 0.72)
}

import Foundation
import UIKit
import Display
import TelegramUIPreferences
import TelegramPresentationData

/// The legacy composer's typography and the geometry tuned against it, as pure functions of the chat's
/// Text Size (Settings ▸ Appearance). One place, so the placeholder, the typed text, the typing attributes,
/// the empty-field minimum height and the vertical text insets cannot disagree.
///
/// History: the panel used to read `fontSize.baseDisplaySize` at fourteen sites, eight of which — inherited
/// from upstream — carried an always-true `if "".isEmpty { baseFontSize = 17.0 }` pin. The pinned sites were
/// the placeholder font, the minimum height, the insets and the initial rendering config; the per-keystroke
/// re-decoration was not pinned. So typed text scaled on the first keystroke while the placeholder stayed at
/// 17pt, and an empty field opened at the 17pt minimum (31) and animated to the scaled height once the text
/// node loaded. `ChatTextInputFontMetricsTests` pins the minimum height to what the empty field measures.

/// The base font size the composer types, decorates and measures with. Floored at `chatTextInputMinFontSize`.
public func chatTextInputBaseFontSize(for fontSize: PresentationFontSize) -> CGFloat {
    return max(chatTextInputMinFontSize, fontSize.baseDisplaySize)
}

/// A system-only step has no historical manual height. Measure the same one-character, regular-font line as
/// the empty legacy text view. These are isolated TextKit layouts, cached once rather than created per layout pass.
private func measuredSystemTextFieldStockHeight(for fontSize: PresentationFontSize) -> CGFloat {
    let style = NSMutableParagraphStyle()
    style.baseWritingDirection = .natural
    let storage = NSTextStorage(string: "A", attributes: [.font: Font.regular(chatTextInputBaseFontSize(for: fontSize)), .paragraphStyle: style])
    let layout = NSLayoutManager()
    let container = NSTextContainer(size: CGSize(width: 300.0, height: 1000000.0))
    storage.addLayoutManager(layout)
    layout.addTextContainer(container)
    layout.ensureLayout(for: container)
    return max(31.0, ceil(layout.usedRect(for: container).height + 10.0))
}

private let systemTextFieldStockHeights: [PresentationFontSize: CGFloat] = Dictionary(uniqueKeysWithValues: PresentationFontSize.allCases.filter { $0.isSystemOnly }.map {
    ($0, measuredSystemTextFieldStockHeight(for: $0))
})

/// The height the text view settles at with the stock insets: one line of the typing font plus 4.5/5.5, never
/// below the 17pt value of 31. Keep the legacy text view's measured heights for the seven manual steps exactly
/// (14–16pt measure below 31 and take the floor). System-only sizes use the same TextKit line measurement above.
/// Switched on the step, not on a `CGFloat`, so a new step fails to compile instead of silently taking 31.
func chatTextInputFieldStockHeight(for fontSize: PresentationFontSize) -> CGFloat {
    switch fontSize {
    case .extraSmall, .small, .medium, .regular:
        return 31.0
    case .large:
        return 33.0
    case .extraLarge:
        return 38.0
    case .extraLargeX2:
        return 42.0
    case .systemExtraExtraLarge, .accessibilityMedium, .accessibilityLarge, .accessibilityExtraLarge, .accessibilityExtraExtraLarge, .accessibilityExtraExtraExtraLarge:
        return systemTextFieldStockHeights[fontSize] ?? measuredSystemTextFieldStockHeight(for: fontSize)
    }
}

/// How much taller than stock the fork's capsule is. The composer is an iMessage-style 36pt capsule at the
/// default size, sitting between 40pt circular buttons; stock's 31pt field left the text and placeholder
/// visibly off-centre against them. The extra room is split evenly into the vertical insets, so the text
/// stays centred and multi-line growth measures with the very same insets.
let chatTextInputFieldCapsuleExtraHeight: CGFloat = 5.0

/// The empty field's height: the stock settled height plus the capsule's extra room, so 36 at the 17pt step
/// and growing with Text Size. It IS what an empty field measures with `chatTextInputFieldVerticalInsets`, so
/// the field does not animate after its text node loads.
public func chatTextInputFieldMinHeight(for fontSize: PresentationFontSize) -> CGFloat {
    return chatTextInputFieldStockHeight(for: fontSize) + chatTextInputFieldCapsuleExtraHeight
}

/// The text container's top/bottom insets for a step (left/right are the caller's: they depend on the
/// accessory buttons, not on the font). Below 17pt the line box is shorter than the 17pt field, and these
/// nudge the text toward the field's optical centre.
public func chatTextInputFieldVerticalInsets(for fontSize: PresentationFontSize) -> UIEdgeInsets {
    let top: CGFloat
    let bottom: CGFloat
    switch fontSize {
    case .extraSmall:
        top = 2.0
        bottom = 1.0
    case .small:
        top = 1.0
        bottom = 1.0
    case .medium:
        top = 0.5
        bottom = 0.0
    case .regular, .large, .extraLarge, .extraLargeX2, .systemExtraExtraLarge, .accessibilityMedium, .accessibilityLarge, .accessibilityExtraLarge, .accessibilityExtraExtraLarge, .accessibilityExtraExtraExtraLarge:
        top = 0.0
        bottom = 0.0
    }
    let extra = chatTextInputFieldCapsuleExtraHeight / 2.0
    return UIEdgeInsets(top: 4.5 + top + extra, left: 0.0, bottom: 5.5 + bottom + extra, right: 0.0)
}

/// Keep the first line and capsule insets intact, then admit up to eleven
/// additional complete lines in the space left above the keyboard.
func chatInputHeightLimit(minimum: CGFloat, available: CGFloat, lineHeight: CGFloat) -> CGFloat {
    let line = max(1.0, lineHeight)
    let extraLines = min(11.0, floor(max(0.0, available - minimum) / line))
    return minimum + extraLines * line
}

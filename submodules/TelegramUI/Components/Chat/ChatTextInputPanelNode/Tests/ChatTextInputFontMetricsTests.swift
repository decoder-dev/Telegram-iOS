import XCTest
import UIKit
import Display
import TextFormat
import TelegramUIPreferences
import TelegramPresentationData
import ChatInputTextNode
@testable import ChatTextInputPanelNode

/// The legacy composer follows Settings ▸ Appearance ▸ Text Size in ONE place. Before this, the panel read
/// the font size at fourteen sites and eight of them (inherited from upstream) carried an always-true
/// `if "".isEmpty { baseFontSize = 17.0 }` pin — the placeholder font, the empty-field minimum height, the
/// vertical text insets and the initial rendering config — while the per-keystroke re-decoration did not.
/// So typed text scaled on the first keystroke, the placeholder stayed 17pt, and an empty field opened at
/// the 17pt minimum and then animated up to the scaled height once the text node loaded.
final class ChatTextInputFontMetricsTests: XCTestCase {
    func testHeightBudgetForLargeTextAndLandscapeKeyboard() {
        XCTAssertEqual(chatInputHeightLimit(minimum: 47, available: 30, lineHeight: 32), 47)
        XCTAssertEqual(chatInputHeightLimit(minimum: 47, available: 78, lineHeight: 32), 47)
        XCTAssertEqual(chatInputHeightLimit(minimum: 47, available: 79, lineHeight: 32), 79)
        XCTAssertEqual(chatInputHeightLimit(minimum: 36, available: 1000, lineHeight: 21), 267)
    }

    /// Not pinned: every step is its own display size.
    func testBaseFontSizeFollowsTextSizeAtEveryStep() {
        for step in PresentationFontSize.allCases {
            XCTAssertEqual(chatTextInputBaseFontSize(for: step), step.baseDisplaySize, "\(step)")
        }
    }

    /// The minimum height IS what an empty field settles at: the legacy text view measuring one line of the
    /// typing font plus the vertical insets, floored at the 17pt minimum of 36 (the fork's capsule). If these two disagree the field
    /// opens at one height and animates to the other as soon as the text node loads — the reported jump.
    func testMinHeightIsTheSettledHeightOfAnEmptyField() {
        for step in PresentationFontSize.allCases {
            let baseFontSize = chatTextInputBaseFontSize(for: step)
            let textView = ChatInputTextView(disableTiling: true)
            textView.textContainerInset = chatTextInputFieldVerticalInsets(for: step)
            refreshChatTextInputTypingAttributes(textView, textColor: .black, baseFontSize: baseFontSize)
            let settled = max(36.0, textView.textHeightForWidth(300.0, rightInset: 0.0))

            XCTAssertEqual(chatTextInputFieldMinHeight(for: step), settled, "\(step): min height must equal the empty field's measured height")
        }
    }

    /// The 17pt step is the fork's iMessage capsule: 36pt, with stock's 4.5/5.5 insets each grown by half
    /// of the extra 5pt so the line stays centred against the 40pt buttons.
    func testRegularStepIsTheCapsule() {
        XCTAssertEqual(chatTextInputBaseFontSize(for: .regular), 17.0)
        XCTAssertEqual(chatTextInputFieldMinHeight(for: .regular), 36.0)
        XCTAssertEqual(chatTextInputFieldVerticalInsets(for: .regular), UIEdgeInsets(top: 7.0, left: 0.0, bottom: 8.0, right: 0.0))
    }

    func testAccessibilityCapsuleAdmitsACompleteFirstLine() {
        let steps: [PresentationFontSize] = [.extraLargeX2, .accessibilityMedium, .accessibilityLarge, .accessibilityExtraLarge, .accessibilityExtraExtraLarge, .accessibilityExtraExtraExtraLarge]
        var previous: CGFloat = 0.0
        for step in steps {
            let height = chatTextInputFieldMinHeight(for: step)
            XCTAssertGreaterThan(height, previous)
            XCTAssertEqual(chatInputHeightLimit(minimum: height, available: height / 2.0, lineHeight: ceil(Font.regular(step.baseDisplaySize).lineHeight)), height)
            previous = height
        }
        XCTAssertEqual(chatTextInputBaseFontSize(for: .accessibilityExtraExtraExtraLarge), 53.0)
    }
}

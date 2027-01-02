import Foundation
import XCTest
import ChatTextInputPanelNode

final class ChatTextInputPrecedingComposedCharacterTests: XCTestCase {
    func testCompleteGraphemesAndUTF16Offsets() {
        for sample in ["a", "中", "e\u{301}", "😀", "🏳️‍🌈", "👨‍👩‍👧‍👦", "🇺🇦", "👍🏽", "1️⃣"] {
            let prefix = "draft😀中"
            let source = (prefix + sample + "tail") as NSString
            let offset = ((prefix + sample) as NSString).length
            let result = chatTextInputPrecedingComposedCharacter(in: source, caretOffset: offset)
            XCTAssertEqual(result?.value, sample, sample)
            XCTAssertEqual(result?.range, NSRange(location: (prefix as NSString).length, length: (sample as NSString).length), sample)
        }
    }

    func testCaretsInsideGraphemesCannotReplaceFragments() {
        for sample in ["😀", "🏳️‍🌈", "👨‍👩‍👧‍👦", "🇺🇦", "👍🏽", "e\u{301}"] {
            let source = ("a" + sample + "b") as NSString
            for offset in 1..<(sample as NSString).length {
                XCTAssertNil(chatTextInputPrecedingComposedCharacter(in: source, caretOffset: 1 + offset), "\(sample) at \(offset)")
            }
        }
        XCTAssertNil(chatTextInputPrecedingComposedCharacter(in: "abc", caretOffset: -1))
        XCTAssertNil(chatTextInputPrecedingComposedCharacter(in: "abc", caretOffset: 0))
        XCTAssertNil(chatTextInputPrecedingComposedCharacter(in: "", caretOffset: 100))
    }

    func testLongDraftUsesOnlyPrecedingCharacterWithClampedEnd() {
        let prefix = String(repeating: "abcdef😀中", count: 12000)
        let sample = "👍🏽"
        let source = (prefix + sample) as NSString
        let result = chatTextInputPrecedingComposedCharacter(in: source, caretOffset: Int.max)
        XCTAssertEqual(result?.value, sample)
        XCTAssertEqual(result?.range, NSRange(location: (prefix as NSString).length, length: (sample as NSString).length))
    }
}

import XCTest
import TelegramApi
@testable import TelegramCore

/// What survives a send: `blockQuote.collapsed` across `apiInputBlock()` → the wire → `init(apiBlock:)`.
///
/// This matters because a rich message's own page does NOT survive the send — the pending message
/// renders the client's `InstantPage`, and the confirmed one is rebuilt from what the server echoes
/// back (`RichTextMessageAttribute(apiRichMessage:)` in `StoreMessage_Telegram`). Anything the wire
/// drops therefore reappears as "it looked right until I sent it".
final class InstantPageBlockQuoteCollapsedWireTests: XCTestCase {
    /// `block` encoded to its API constructor, serialised, parsed back and decoded — the exact path a
    /// quote takes between the composer and the confirmed message.
    private func wireRoundTrip(_ block: InstantPageBlock) -> InstantPageBlock? {
        guard let apiBlock = block.apiInputBlock() else {
            return nil
        }
        let buffer = Buffer()
        apiBlock.serialize(buffer, true)
        guard let parsed = Api.parse(buffer) as? Api.PageBlock else {
            return nil
        }
        return InstantPageBlock(apiBlock: parsed)
    }

    private func collapsedState(_ block: InstantPageBlock?) -> Bool? {
        guard case let .blockQuote(_, _, collapsed) = block else {
            return nil
        }
        return collapsed
    }

    private func quote(paragraphs: [String], collapsed: Bool) -> InstantPageBlock {
        return .blockQuote(
            blocks: paragraphs.map { .paragraph(.plain($0)) },
            caption: .empty,
            collapsed: collapsed)
    }

    // MARK: The one shape that survives

    /// A quote of exactly ONE paragraph encodes as `pageBlockBlockquote`, which carries `flags.0`.
    func test_singleParagraphQuoteKeepsCollapsedAcrossTheWire() {
        let sent = self.quote(paragraphs: ["a long enough quote to be worth collapsing"], collapsed: true)
        XCTAssertEqual(self.collapsedState(self.wireRoundTrip(sent)), true)
    }

    func test_singleParagraphQuoteKeepsNotCollapsedAcrossTheWire() {
        let sent = self.quote(paragraphs: ["one line"], collapsed: false)
        XCTAssertEqual(self.collapsedState(self.wireRoundTrip(sent)), false)
    }

    func test_multiParagraphQuotePreservesCollapsedAcrossTheWire() {
        let sent = self.quote(paragraphs: ["first line", "second line", "third line", "fourth line"], collapsed: true)
        XCTAssertEqual(self.collapsedState(self.wireRoundTrip(sent)), true)
    }

    func test_singleNonParagraphQuotePreservesCollapsed() {
        let sent = InstantPageBlock.blockQuote(
            blocks: [.heading(text: .plain("a heading"), level: 2)],
            caption: .empty,
            collapsed: true)
        XCTAssertEqual(self.collapsedState(self.wireRoundTrip(sent)), true)
    }

    /// The encoder's fork, asserted directly, so a future edit that changes WHICH constructor is
    /// chosen shows up here rather than only as a lost flag three tests down.
    func test_encoderPicksTheBlockListConstructorForMultipleParagraphs() {
        guard case .pageBlockBlockquote = self.quote(paragraphs: ["only"], collapsed: true).apiInputBlock() else {
            return XCTFail("a lone paragraph must take the constructor that has flags")
        }
        guard case .pageBlockBlockquoteBlocks = self.quote(paragraphs: ["one", "two"], collapsed: true).apiInputBlock() else {
            return XCTFail("more than one block must take pageBlockBlockquoteBlocks")
        }
    }
}

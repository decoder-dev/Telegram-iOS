import XCTest
import Foundation
import Postbox
import TelegramCore
import RichTextEditorCore
@testable import ChatRichTextEditorComposer

/// The editor preserves a folded quote and its block structure before the API encoder receives it.
final class CollapsedQuoteWireProbeTests: XCTestCase {
    private func para(_ id: String, _ text: String) -> Block {
        .paragraph(ParagraphBlock(id: BlockID(id), runs: [TextRun(text: text)]))
    }
    private func foldedQuote(children: [Block], author: String = "") -> Document {
        Document(blocks: [.blockQuote(BlockQuote(
            id: BlockID("q"), children: children, collapsed: true,
            author: author.isEmpty ? [] : [TextRun(text: author)]))])
    }
    /// The composer's own send chain, up to the shape the Api encoder branches on.
    private func sent(_ document: Document) -> (collapsed: Bool?, innerBlocks: Int, entityExpressible: Bool) {
        let content = chatInputContent(fromDocument: document, media: [:], emojiFiles: [:])
        let page = instantPage(from: content)
        guard case let .blockQuote(blocks, _, collapsed)? = page.blocks.first else {
            return (nil, -1, content.isEntityExpressible())
        }
        return (collapsed, blocks.count, content.isEntityExpressible())
    }

    /// A folded quote of flat text is entity-expressible, so the composer sends it as text + a
    /// collapsed blockquote entity, whatever its paragraph count. One with an author line is not, and
    /// takes the rich path through the hops below.
    func test_aFoldedFlatQuoteTakesTheTextPath() {
        XCTAssertTrue(sent(foldedQuote(children: [para("a", "one")])).entityExpressible)
        XCTAssertTrue(sent(foldedQuote(children: [para("a", "one"), para("b", "two")])).entityExpressible)
        XCTAssertFalse(sent(foldedQuote(children: [para("a", "one")], author: "Ada")).entityExpressible)
    }

    /// Preserve the flag across every editor conversion.
    func test_theClientChainPreservesTheFlagForEveryShape() {
        XCTAssertEqual(sent(foldedQuote(children: [para("a", "one")])).collapsed, true)
        XCTAssertEqual(sent(foldedQuote(children: [para("a", "one"), para("b", "two")])).collapsed, true)
        XCTAssertEqual(sent(foldedQuote(children: [para("a", "one")], author: "Ada")).collapsed, true)
    }

    /// The quote's block count, which picks its wire constructor, survives the chain: one paragraph
    /// stays `pageBlockBlockquote`'s shape, two blocks take `pageBlockBlockquoteBlocks`.
    func test_theClientChainKeepsTheQuotesBlockCount() {
        XCTAssertEqual(sent(foldedQuote(children: [para("a", "one")])).innerBlocks, 1)
        XCTAssertEqual(sent(foldedQuote(children: [para("a", "one")], author: "Ada")).innerBlocks, 1,
                       "an author line rides in the caption and does not change the block count")
    }

    func test_aMultiBlockQuoteRetainsBothBlocks() {
        XCTAssertEqual(sent(foldedQuote(children: [para("a", "one"), para("b", "two")])).innerBlocks, 2)
    }
}

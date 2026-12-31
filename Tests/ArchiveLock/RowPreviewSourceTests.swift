import XCTest

// No UI or accounts are created here. Production supplies the resolver body.
public class ASDisplayNode { weak var supernode: ASDisplayNode? }
public protocol AccountContext: AnyObject {}
private final class TestContext: AccountContext {}
public final class ChatListItem {
    let context: AccountContext
    init(_ context: AccountContext) { self.context = context }
}
public final class ChatListItemNode: ASDisplayNode {
    let contextContainer = ASDisplayNode()
    var item: ChatListItem?
    override init() {
        super.init()
        contextContainer.supernode = self
    }
    // INSERT_PRODUCTION_RESOLVER
}

final class RowPreviewSourceTests: XCTestCase {
    func testRecognizesOnlyTheExactSourceAndItsCurrentAccount() {
        let account = TestContext()
        let row = ChatListItemNode()
        let item = ChatListItem(account)
        row.item = item
        func resolve(_ node: ASDisplayNode?, _ context: AccountContext) -> ChatListItem? {
            ChatListItemNode.currentPreviewItem(for: node, context: context)
        }
        XCTAssertTrue(resolve(row.contextContainer, account) === item)
        XCTAssertNil(resolve(row.contextContainer, TestContext()))
        XCTAssertNil(resolve(row, account))
        XCTAssertNil(resolve(nil, account))

        let sibling = ASDisplayNode()
        sibling.supernode = row
        XCTAssertNil(resolve(sibling, account))
        let grandchild = ASDisplayNode()
        grandchild.supernode = row.contextContainer
        XCTAssertNil(resolve(grandchild, account))
        row.contextContainer.supernode = nil
        XCTAssertNil(resolve(row.contextContainer, account))
    }

    func testReuseDoesNotKeepTheOldChatOrFollowAnotherRowsSource() {
        let account = TestContext()
        let row = ChatListItemNode()
        let other = ChatListItemNode()
        let initial = ChatListItem(account)
        row.item = initial
        let replacement = ChatListItem(account)
        row.item = replacement
        let current = ChatListItemNode.currentPreviewItem(for: row.contextContainer, context: account)
        XCTAssertTrue(current === replacement)
        XCTAssertFalse(current === initial)
        row.item = nil
        XCTAssertNil(ChatListItemNode.currentPreviewItem(for: row.contextContainer, context: account))
        other.item = replacement
        row.contextContainer.supernode = other
        XCTAssertNil(ChatListItemNode.currentPreviewItem(for: row.contextContainer, context: account))
    }
}

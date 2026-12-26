import XCTest
import Postbox
@testable import TelegramCore

final class AvailableMessageIdsTests: XCTestCase {
    func testIndependentChannelHistoryBoundaries() {
        let a = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(1))
        let b = PeerId(namespace: Namespaces.Peer.CloudChannel, id: PeerId.Id._internalFromInt64Value(2))
        func cloud(_ peer: PeerId, _ id: Int32) -> MessageId {
            return MessageId(peerId: peer, namespace: Namespaces.Message.Cloud, id: id)
        }
        let local = MessageId(peerId: a, namespace: Namespaces.Message.Local, id: 1)
        let ids = [cloud(a, 9), cloud(b, 5), cloud(a, 10), local, cloud(a, 11), cloud(b, 4)]
        let result = availableMessageIdsForLoading(ids) { peer in
            return cloud(peer, peer == a ? 10 : 4)
        }
        XCTAssertEqual(result, [cloud(b, 5), local, cloud(a, 11)])
        XCTAssertEqual(availableMessageIdsForLoading(ids) { _ in nil }, ids)
        XCTAssertEqual(availableMessageIdsForLoading([]) { _ in XCTFail(); return nil }, [])
    }
}

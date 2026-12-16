import TelegramApi
import XCTest
@testable import TelegramCore

final class RecentCorrespondentIdsTests: XCTestCase {
    func testReadsOnlyCorrespondentsInServerOrder() {
        let first = Api.Peer.peerUser(.init(userId: 8))
        let second = Api.Peer.peerUser(.init(userId: 3))
        let bot = Api.Peer.peerUser(.init(userId: 4))
        let categories: [Api.TopPeerCategoryPeers] = [
            .topPeerCategoryPeers(.init(category: .topPeerCategoryBotsInline, count: 1, peers: [
                .topPeer(.init(peer: bot, rating: 100))
            ])),
            .topPeerCategoryPeers(.init(category: .topPeerCategoryCorrespondents, count: 3, peers: [
                .topPeer(.init(peer: first, rating: 12)),
                .topPeer(.init(peer: second, rating: 9)),
                .topPeer(.init(peer: first, rating: 7))
            ]))
        ]

        XCTAssertEqual(recentCorrespondentIds(categories: categories), [first.peerId, second.peerId])
        XCTAssertEqual(recentCorrespondentIds(categories: [categories[0]]), [])
    }
}

import Foundation
import XCTest
import SwiftSignalKit
import Postbox
import MtProtoKit
import TelegramApi
@testable import TelegramCore

private let getForumTopicsByID = "messages.getForumTopicsByID"

/// A forum thread whose info request failed (a push, a fill, a page: `resolveForumThreads`) is kept pending and asked
/// again in the background with the account's backoff until it is answered (M5c, the owner's option 1; both paths).
final class ForumThreadInfoRetryTests: StateSyncTestCase {
    func testPermanentFailureCooldownOnlyAffectsTheSameAccountAndTopicForOneMinute() {
        let cooldown = ForumThreadInfoCooldown()
        let account = StateSyncFixture.accountPeerId
        let peer = StateSyncFixture.channelPeerId(420)
        let topic = PeerAndBoundThreadId(peerId: peer, threadId: 7)
        let permanent = MTRpcError(errorCode: 400, errorDescription: "TOPIC_ID_INVALID")
        cooldown.recordFailure(accountPeerId: account, peerId: peer, threadIds: [7, 8], error: permanent, now: 100)
        cooldown.recordFailure(accountPeerId: account, peerId: peer, threadIds: [7], error: MTRpcError(errorCode: 500, errorDescription: "INTERNAL"), now: 100)
        cooldown.recordFailure(accountPeerId: account, peerId: peer, threadIds: [7], error: MTRpcError(errorCode: 420, errorDescription: "FLOOD_WAIT_3"), now: 100)
        XCTAssertFalse(cooldown.shouldDefer(accountPeerId: account, topic: topic, now: 101))
        cooldown.recordFailure(accountPeerId: account, peerId: peer, threadIds: [7], error: permanent, now: 100)
        XCTAssertTrue(cooldown.shouldDefer(accountPeerId: account, topic: topic, now: 159))
        XCTAssertFalse(cooldown.shouldDefer(accountPeerId: peer, topic: topic, now: 159))
        XCTAssertFalse(cooldown.shouldDefer(accountPeerId: account, topic: PeerAndBoundThreadId(peerId: peer, threadId: 8), now: 159))
        XCTAssertFalse(cooldown.shouldDefer(accountPeerId: account, topic: topic, now: 160))
    }

    private func pending() -> [PendingForumThreadInfos.Item] {
        return self.fixture.transaction { transaction in
            return transaction.getPreferencesEntry(key: PreferencesKeys.pendingForumThreadInfos)?.get(PendingForumThreadInfos.self)?.items ?? []
        } ?? []
    }

    /// The retry fails once, then the server answers the topic deleted: asked twice, and no longer pending.
    func testAPendingThreadIsAskedAgainUntilAnswered() {
        let forum = StateSyncFixture.makeChannel(id: StateSyncFixture.channelPeerId(420), accessHash: 1, title: "F420", isBroadcast: false).withUpdatedFlags([.isForum])
        self.fixture.seedChannel(forum, state: ChannelState(pts: 10, invalidatedPts: nil, synchronizedUntilMessageId: nil))
        let _ = self.fixture.wait(addPendingForumThreadInfos(postbox: self.fixture.postbox, peerId: forum.id, threadIds: [7]), timeout: 5.0)
        XCTAssertEqual(self.pending().map(\.threadId), [7])
        self.server.on(getForumTopicsByID, .error(code: 500, text: "INTERNAL"))
        self.server.on(getForumTopicsByID, .result(Api.messages.ForumTopics.forumTopics(.init(flags: 0, topIcons: nil, count: 0, topics: [.forumTopicDeleted(.init(id: 7))], messages: [], chats: [], users: [], pts: 10))))

        let retries = managedForumThreadInfoRetries(accountPeerId: StateSyncFixture.accountPeerId, postbox: self.fixture.postbox, network: self.network).start()
        defer {
            retries.dispose()
        }
        self.fixture.eventually(timeout: 5.0) {
            return self.pending().isEmpty
        }

        XCTAssertEqual(self.server.requestNames.filter { $0 == getForumTopicsByID }.count, 2, "the failed request was not asked again: \(self.server.requestNames)")
    }

    /// The truth server's stories wait (2026-11-06; the owner: "This is serious and needs to be resolved"): the retry
    /// stores the answered topic's top message (`storeFetchedForumThreads`) without resolving the story it shows. Topic
    /// 7's top message, post 40, is story 9 of user 205, which the server no longer has: once the retry is answered,
    /// something must be stored for it (the item, or the story as missing).
    func testARetriedThreadsTopMessageStoryIsResolved() {
        let forum = StateSyncFixture.makeChannel(id: StateSyncFixture.channelPeerId(420), accessHash: 1, title: "F420", isBroadcast: false).withUpdatedFlags([.isForum])
        self.fixture.seedChannel(forum, state: ChannelState(pts: 10, invalidatedPts: nil, synchronizedUntilMessageId: nil))
        let _ = self.seedUserChat(205)
        let storyId = StoryId(peerId: StateSyncFixture.userPeerId(205), id: 9)
        let _ = self.fixture.wait(addPendingForumThreadInfos(postbox: self.fixture.postbox, peerId: forum.id, threadIds: [7]), timeout: 5.0)
        let top: Api.Message = .message(.init(flags: (1 << 3) | (1 << 8) | (1 << 9), flags2: 0, id: 40, fromId: StateSyncApi.peerUser(205), fromBoostsApplied: nil, fromRank: nil, peerId: StateSyncApi.peerChannel(420), savedPeerId: nil, fwdFrom: nil, viaBotId: nil, viaBusinessBotId: nil, guestchatViaFrom: nil, replyTo: .messageReplyHeader(.init(flags: (1 << 3) | (1 << 4), replyToMsgId: 7, replyToPeerId: nil, replyFrom: nil, replyMedia: nil, replyToTopId: nil, quoteText: nil, quoteEntities: nil, quoteOffset: nil, todoItemId: nil, pollOption: nil, quoteRich: nil)), date: self.baseDate, message: "", media: .messageMediaStory(.init(flags: 0, peer: StateSyncApi.peerUser(205), id: 9, story: nil)), replyMarkup: nil, entities: nil, views: nil, forwards: nil, replies: nil, editDate: nil, postAuthor: nil, groupedId: nil, reactions: nil, restrictionReason: nil, ttlPeriod: nil, quickReplyShortcutId: nil, effect: nil, factcheck: nil, reportDeliveryUntilDate: nil, paidMessageStars: nil, suggestedPost: nil, scheduleRepeatPeriod: nil, summaryFromLanguage: nil, richMessage: nil))
        self.server.always(getForumTopicsByID, { _ in .result(Api.messages.ForumTopics.forumTopics(.init(flags: 0, topIcons: nil, count: 1, topics: [StateSyncApi.forumTopic(id: 7, peer: StateSyncApi.peerUser(205), title: "T7", topMessage: 40)], messages: [top], chats: [], users: [StateSyncApi.user(id: 205, firstName: "U205")], pts: 10))) })
        // Story 9 is gone: the answer leaves it out.
        self.server.always("stories.getStoriesByID", { _ in .result(Api.stories.Stories.stories(.init(flags: 0, count: 0, stories: [], pinnedToTop: nil, chats: [], users: []))) })

        let retries = managedForumThreadInfoRetries(accountPeerId: StateSyncFixture.accountPeerId, postbox: self.fixture.postbox, network: self.network).start()
        defer {
            retries.dispose()
        }
        self.fixture.eventually(timeout: 5.0) {
            return self.pending().isEmpty
        }
        let deadline = Date().addingTimeInterval(5.0)
        while Date() < deadline && (self.fixture.transaction { $0.getStory(id: storyId) } ?? nil) == nil {
            Thread.sleep(forTimeInterval: 0.02)
        }
        XCTAssertNotNil(self.fixture.message(self.messageId(forum.id, 40)), "the topic's top message was not stored: \(self.server.requestNames)")
        XCTAssertNotNil(self.fixture.transaction { $0.getStory(id: storyId) } ?? nil, "the retried topic's top message story was never resolved: \(self.server.requestNames)")
    }

    /// A permanent 400 is a definite answer: the pending entry is pruned and the request is not repeated.
    func testPermanentRpcErrorSettlesThePendingThread() {
        let forum = StateSyncFixture.makeChannel(id: StateSyncFixture.channelPeerId(421), accessHash: 1, title: "F421", isBroadcast: false).withUpdatedFlags([.isForum])
        self.fixture.seedChannel(forum, state: ChannelState(pts: 10, invalidatedPts: nil, synchronizedUntilMessageId: nil))
        let _ = self.fixture.wait(addPendingForumThreadInfos(postbox: self.fixture.postbox, peerId: forum.id, threadIds: [7]), timeout: 5.0)
        XCTAssertEqual(self.pending().map(\.threadId), [7])
        self.server.always(getForumTopicsByID, { _ in .error(code: 400, text: "CHANNEL_INVALID") })

        let retries = managedForumThreadInfoRetries(accountPeerId: StateSyncFixture.accountPeerId, postbox: self.fixture.postbox, network: self.network).start()
        defer {
            retries.dispose()
        }
        self.fixture.eventually(timeout: 5.0) {
            return self.pending().isEmpty
        }
        XCTAssertEqual(self.server.requestNames.filter { $0 == getForumTopicsByID }.count, 1, "a permanent error was retried: \(self.server.requestNames)")
        XCTAssertTrue(forumThreadInfoRetryErrorIsPermanent(MTRpcError(errorCode: 400, errorDescription: "CHANNEL_INVALID")))
        XCTAssertTrue(forumThreadInfoRetryErrorIsPermanent(MTRpcError(errorCode: 403, errorDescription: "CHANNEL_PRIVATE")))
        XCTAssertFalse(forumThreadInfoRetryErrorIsPermanent(MTRpcError(errorCode: 500, errorDescription: "INTERNAL")))
        XCTAssertFalse(forumThreadInfoRetryErrorIsPermanent(MTRpcError(errorCode: 420, errorDescription: "FLOOD_WAIT_3")))
        XCTAssertTrue(forumThreadInfoRetryErrorIsTransient(MTRpcError(errorCode: 500, errorDescription: "INTERNAL")))
        XCTAssertTrue(forumThreadInfoRetryErrorIsTransient(MTRpcError(errorCode: 420, errorDescription: "FLOOD_WAIT_3")))
    }

    /// A stored forum that cannot be named (`accessHash` missing) is settled instead of retried forever.
    func testUnnameablePeerSettlesThePendingThread() {
        let forum = StateSyncFixture.makeChannel(id: StateSyncFixture.channelPeerId(422), accessHash: nil, title: "F422", isBroadcast: false).withUpdatedFlags([.isForum])
        self.fixture.seedChannel(forum, state: ChannelState(pts: 10, invalidatedPts: nil, synchronizedUntilMessageId: nil))
        let _ = self.fixture.wait(addPendingForumThreadInfos(postbox: self.fixture.postbox, peerId: forum.id, threadIds: [9]), timeout: 5.0)
        XCTAssertEqual(self.pending().map(\.threadId), [9])

        let retries = managedForumThreadInfoRetries(accountPeerId: StateSyncFixture.accountPeerId, postbox: self.fixture.postbox, network: self.network).start()
        defer {
            retries.dispose()
        }
        self.fixture.eventually(timeout: 5.0) {
            return self.pending().isEmpty
        }
        XCTAssertEqual(self.server.requestNames.filter { $0 == getForumTopicsByID }.count, 0, "an unnameable peer was requested: \(self.server.requestNames)")
    }
}

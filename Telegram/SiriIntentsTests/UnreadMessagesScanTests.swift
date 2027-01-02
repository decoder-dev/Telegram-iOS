import Foundation
import XCTest
import Intents
import SwiftSignalKit
import Postbox
import TelegramCore
import TelegramUIPreferences
@testable import IntentsExtensionLib

/// "Read my messages" without any filter: the unread scan over the chat list, run against a
/// real store seeded the way the account does it (peers, chat-list inclusion, incoming
/// messages, read states).
final class UnreadMessagesScanTests: XCTestCase {
    private var store: TestPostbox!
    private var postbox: Postbox { return self.store.postbox }

    private let me = IntentMessageFixtures.user(1000, firstName: "Me")
    private let alice = IntentMessageFixtures.user(1001, firstName: "Alice", phone: "15551234567")
    private let bob = IntentMessageFixtures.user(1002, firstName: "Bob", phone: "15557654321")
    private let ride = IntentMessageFixtures.group(2001, title: "Weekend Ride")
    private let news = IntentMessageFixtures.broadcastChannel(4001, title: "Daily News")

    override func setUpWithError() throws {
        try super.setUpWithError()
        self.store = try TestPostbox(name: "unread-scan")
        // A fresh store carries the seed configuration's chat-list hole until the first
        // chat-list fetch replaces it; the chat list is not readable beneath that hole.
        self.transaction { transaction in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 1, peerId: self.me.id, state: nil, invalidatedChannels: []))
            if let hole = telegramPostboxSeedConfiguration.initializeChatListWithHole.topLevel {
                transaction.replaceChatListHole(groupId: .root, index: hole.index, hole: nil)
            }
        }
    }

    override func tearDownWithError() throws {
        self.store.close()
        self.store = nil
        try super.tearDownWithError()
    }

    private func transaction(_ f: @escaping (Transaction) -> Void) {
        self.store.transaction(f)
    }

    private func incoming(_ id: Int32, in chat: Peer, from author: Peer, text: String, timestamp: Int32) -> StoreMessage {
        return self.stored(id, in: chat, from: author, text: text, timestamp: timestamp, flags: [.Incoming])
    }

    private func stored(_ id: Int32, in chat: Peer, from author: Peer, text: String, timestamp: Int32, flags: StoreMessageFlags) -> StoreMessage {
        return StoreMessage(id: MessageId(peerId: chat.id, namespace: Namespaces.Message.Cloud, id: id), customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil, timestamp: timestamp, flags: flags, tags: [], globalTags: [], localTags: [], forwardInfo: nil, authorId: author.id, text: text, attributes: [], media: [])
    }

    /// Stores `messages` as the chat's newest history, complete from its lowest id up, as the account's in-order delivery
    /// leaves it: the chat anchored just below them, then the batch in order. Stored any other way a batch proves nothing
    /// between its own messages, which stay under the chat's hole (Postbox's history anchor), and the raw store's scan
    /// reads nothing beneath a hole.
    private func storeNewestHistory(_ messages: [StoreMessage], of chat: Peer, transaction: Transaction) {
        let ids = messages.compactMap { message -> Int32? in
            if case let .Id(id) = message.id {
                return id.id
            }
            return nil
        }
        if let lowest = ids.min(), lowest > 1 {
            transaction.setMessageHistoryAnchor(peerId: chat.id, namespace: Namespaces.Message.Cloud, anchor: .id(lowest - 1))
        }
        let _ = transaction.addMessages(messages, location: .InOrder)
    }

    private func seed(chat: Peer, peers: [Peer], messages: [StoreMessage], readUpTo: Int32, unread: Int32) {
        self.transaction { transaction in
            transaction.updatePeersInternal([chat] + peers, update: { _, updated in updated })
            transaction.updatePeerChatListInclusion(chat.id, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
            self.storeNewestHistory(messages, of: chat, transaction: transaction)
            transaction.resetIncomingReadStates([chat.id: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: readUpTo, maxOutgoingReadId: 0, maxKnownId: messages.compactMap { message -> Int32? in
                if case let .Id(id) = message.id {
                    return id.id
                }
                return nil
            }.max() ?? 0, count: unread, markedUnread: false)]])
        }
    }

    /// A chat in the main list whose incoming messages up to `readUpTo` are read.
    private func seed(chat: Peer, author: Peer, messages: [(Int32, String)], readUpTo: Int32, startingAt baseTimestamp: Int32 = 1_700_000_000) {
        self.transaction { transaction in
            transaction.updatePeersInternal([chat, author], update: { _, updated in updated })
            transaction.updatePeerChatListInclusion(chat.id, inclusion: .ifHasMessagesOrOneOf(groupId: .root, pinningIndex: nil, minTimestamp: nil))
            self.storeNewestHistory(messages.enumerated().map { offset, message in
                return self.incoming(message.0, in: chat, from: author, text: message.1, timestamp: baseTimestamp + Int32(offset))
            }, of: chat, transaction: transaction)
            let unread = Int32(messages.filter { $0.0 > readUpTo }.count)
            transaction.resetIncomingReadStates([chat.id: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: readUpTo, maxOutgoingReadId: 0, maxKnownId: messages.map { $0.0 }.max() ?? 0, count: unread, markedUnread: false)]])
        }
    }

    private func scan() -> [INMessage] {
        return self.store.first(unreadMessages(postbox: self.postbox, accountPeerId: self.me.id)) ?? []
    }

    func testUnreadPrivateMessageIsFound() {
        self.seed(chat: self.alice, author: self.alice, messages: [(10, "hi"), (11, "are you there?")], readUpTo: 10)

        let messages = self.scan()

        XCTAssertEqual(messages.map { $0.content }, ["are you there?"], self.storeState([self.alice]))
        XCTAssertEqual(messages.first?.sender?.displayName, "Alice")
    }

    func testUnreadGroupMessageIsFoundWithItsGroupName() {
        self.seed(chat: self.ride, author: self.bob, messages: [(20, "leaving at 9")], readUpTo: 0)

        let messages = self.scan()

        XCTAssertEqual(messages.map { $0.content }, ["leaving at 9"], self.storeState([self.ride, self.bob]))
        XCTAssertEqual(messages.first?.sender?.displayName, "Bob")
        XCTAssertEqual(messages.first?.groupName?.spokenPhrase, "Weekend Ride")
    }

    func testUnreadChannelPostIsFound() {
        self.seed(chat: self.news, author: self.news, messages: [(30, "headline")], readUpTo: 0)

        let messages = self.scan()

        XCTAssertEqual(messages.map { $0.content }, ["headline"], self.storeState([self.news]))
        XCTAssertEqual(messages.first?.sender?.displayName, "Daily News")
    }

    func testReadChatsAreNotReported() {
        self.seed(chat: self.alice, author: self.alice, messages: [(10, "hi")], readUpTo: 10)

        XCTAssertEqual(self.scan(), [])
    }

    func testNewestUnreadComesFirstAcrossChats() {
        self.seed(chat: self.alice, author: self.alice, messages: [(10, "older")], readUpTo: 0, startingAt: 1_700_000_000)
        self.seed(chat: self.ride, author: self.bob, messages: [(20, "newer")], readUpTo: 0, startingAt: 1_700_000_100)

        XCTAssertEqual(self.scan().map { $0.content }, ["newer", "older"], self.storeState([self.alice, self.ride]))
    }

    func testOwnMessagesAboveTheReadMarkerAreNotReported() {
        let base: Int32 = 1_700_000_000
        self.seed(chat: self.alice, peers: [self.me], messages: [
            self.incoming(10, in: self.alice, from: self.alice, text: "dinner tonight?", timestamp: base),
            self.stored(11, in: self.alice, from: self.me, text: "sure, where?", timestamp: base + 1, flags: []),
            self.incoming(12, in: self.alice, from: self.alice, text: "the usual place", timestamp: base + 2)
        ], readUpTo: 10, unread: 1)

        XCTAssertEqual(self.scan().map { $0.content }, ["the usual place"], self.storeState([self.alice, self.me]))
    }

    func testOwnGroupMessageAboveTheReadMarkerIsNotReported() {
        let base: Int32 = 1_700_000_000
        self.seed(chat: self.ride, peers: [self.me, self.alice, self.bob], messages: [
            self.incoming(20, in: self.ride, from: self.bob, text: "who's in on Sunday?", timestamp: base),
            self.stored(21, in: self.ride, from: self.me, text: "me, leaving at 9", timestamp: base + 1, flags: []),
            self.incoming(22, in: self.ride, from: self.alice, text: "same", timestamp: base + 2),
            self.incoming(23, in: self.ride, from: self.bob, text: "see you there", timestamp: base + 3)
        ], readUpTo: 20, unread: 2)

        XCTAssertEqual(self.scan().map { $0.content }, ["see you there", "same"], self.storeState([self.ride, self.me]))
    }

    func testReminderInSavedMessagesIsReported() {
        let base: Int32 = 1_700_000_000
        self.seed(chat: self.me, peers: [], messages: [
            self.stored(30, in: self.me, from: self.me, text: "parking: level 3", timestamp: base, flags: []),
            self.stored(31, in: self.me, from: self.me, text: "call mum", timestamp: base + 1, flags: [.WasScheduled, .CountedAsIncoming])
        ], readUpTo: 0, unread: 1)

        let messages = self.scan()

        XCTAssertEqual(messages.map { $0.content }, ["call mum"], self.storeState([self.me]))
        XCTAssertNil(messages.first?.groupName)
    }

    private func putProtection(_ settings: ChatArchiveSettings) {
        self.transaction { transaction in
            transaction.setPreferencesEntry(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings, value: PreferencesEntry(settings))
        }
    }

    func testProtectedRootAndSavedAreExcludedBeforeHistoryAndReadAloud() {
        self.seed(chat: self.alice, author: self.alice, messages: [(10, "synthetic private")], readUpTo: 0)
        self.seed(chat: self.bob, author: self.bob, messages: [(20, "synthetic visible")], readUpTo: 0)
        self.seed(chat: self.me, peers: [], messages: [
            self.stored(30, in: self.me, from: self.me, text: "synthetic private reminder", timestamp: 1_700_000_001, flags: [.WasScheduled, .CountedAsIncoming])
        ], readUpTo: 0, unread: 1)
        let candidates: Set<PeerId> = [self.alice.id, self.bob.id, self.me.id]
        XCTAssertEqual(self.store.first(siriUnreadAllowedPeerIds(postbox: self.postbox, accountPeerId: self.me.id, candidates: candidates)), candidates)
        XCTAssertEqual(self.scan().count, 3)
        var settings = ChatArchiveSettings.default
        settings.isPasswordConfigured = true
        settings.locksArchive = false
        settings.locksSavedMessages = true
        settings.individuallyLockedPeers = [self.alice.id]
        self.putProtection(settings)
        XCTAssertEqual(self.store.first(siriUnreadAllowedPeerIds(postbox: self.postbox, accountPeerId: self.me.id, candidates: candidates)), [self.bob.id])
        // The exact scan must not even construct a protected peer's history view.
        let requested = Atomic<Set<PeerId>>(value: [])
        let postbox = self.postbox
        let scan = unreadMessages(views: UnreadMessagesViews(
            postbox: postbox,
            accountPeerId: self.me.id,
            chatList: postbox.tailChatListView(groupId: .root, count: 20, summaryComponents: ChatListEntrySummaryComponents()) |> take(1) |> map { $0.0 },
            history: { peerId, fixedCombinedReadStates in
                let _ = requested.modify { $0.union([peerId]) }
                return postbox.aroundMessageHistoryViewForLocation(.peer(peerId: peerId, threadId: nil), anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: Set(), count: 10, fixedCombinedReadStates: fixedCombinedReadStates, topTaggedMessageIdNamespaces: Set(), tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .not(Namespaces.Message.allNonRegular), orderStatistics: .combinedLocation) |> take(1) |> map { $0.0 }
            }
        ))
        XCTAssertEqual(self.store.first(scan)?.map { $0.content }, ["synthetic visible"])
        XCTAssertEqual(requested.with { $0 }, [self.bob.id])
        let ids = [MessageId(peerId: self.alice.id, namespace: Namespaces.Message.Cloud, id: 10),
                   MessageId(peerId: self.me.id, namespace: Namespaces.Message.Cloud, id: 30)]
        XCTAssertEqual(self.store.first(siriMessagesForPublication(postbox: self.postbox, accountPeerId: self.me.id, ids: ids, requireUnread: false)), [])
    }

    func testFinalPublicationReauthorizesAfterPeerLockedDuringScan() {
        self.seed(chat: self.alice, author: self.alice, messages: [(10, "synthetic initially visible")], readUpTo: 0)
        let ids = [MessageId(peerId: self.alice.id, namespace: Namespaces.Message.Cloud, id: 10)]
        let allowed = self.store.first(siriUnreadAllowedPeerIds(postbox: self.postbox, accountPeerId: self.me.id, candidates: [self.alice.id]))
        XCTAssertEqual(allowed, [self.alice.id])
        XCTAssertEqual(self.store.first(siriMessagesForPublication(postbox: self.postbox, accountPeerId: self.me.id, ids: ids, requireUnread: true))?.map { $0.content }, ["synthetic initially visible"])
        var settings = ChatArchiveSettings.default
        settings.isPasswordConfigured = true
        settings.locksArchive = false
        settings.locksSavedMessages = false
        settings.individuallyLockedPeers = [self.alice.id]
        self.putProtection(settings)
        XCTAssertEqual(self.store.first(siriMessagesForPublication(postbox: self.postbox, accountPeerId: self.me.id, ids: ids, requireUnread: true)), [])
        XCTAssertEqual(self.store.first(siriMessagesForPublication(postbox: self.postbox, accountPeerId: self.me.id, ids: ids, requireUnread: false)), [])
        self.putProtection(.default)
        self.transaction { transaction in
            transaction.updateCurrentPeerNotificationSettings([self.alice.id: TelegramPeerNotificationSettings.defaultSettings.withUpdatedMuteState(.muted(until: Int32.max))])
        }
        XCTAssertEqual(self.store.first(siriMessagesForPublication(postbox: self.postbox, accountPeerId: self.me.id, ids: ids, requireUnread: true)), [])
        XCTAssertEqual(self.store.first(siriMessagesForPublication(postbox: self.postbox, accountPeerId: self.me.id, ids: ids, requireUnread: false))?.count, 1)
        self.transaction { transaction in
            transaction.updateCurrentPeerNotificationSettings([self.alice.id: TelegramPeerNotificationSettings.defaultSettings])
        }
        XCTAssertEqual(self.store.first(siriMessagesForPublication(postbox: self.postbox, accountPeerId: self.me.id, ids: ids, requireUnread: true))?.count, 1)
        self.transaction { transaction in
            transaction.resetIncomingReadStates([self.alice.id: [Namespaces.Message.Cloud: .idBased(maxIncomingReadId: 10, maxOutgoingReadId: 0, maxKnownId: 10, count: 0, markedUnread: false)]])
        }
        XCTAssertEqual(self.store.first(siriMessagesForPublication(postbox: self.postbox, accountPeerId: self.me.id, ids: ids, requireUnread: true)), [])
        XCTAssertEqual(self.store.first(siriMessagesForPublication(postbox: self.postbox, accountPeerId: self.me.id, ids: ids, requireUnread: false))?.count, 1)
    }

    func testMalformedProtectionAndWrongAccountFailClosed() {
        self.seed(chat: self.alice, author: self.alice, messages: [(10, "synthetic private")], readUpTo: 0)
        let ids = [MessageId(peerId: self.alice.id, namespace: Namespaces.Message.Cloud, id: 10)]
        XCTAssertEqual(self.store.first(siriUnreadAllowedPeerIds(postbox: self.postbox, accountPeerId: self.bob.id, candidates: [self.alice.id])), [])
        XCTAssertEqual(self.store.first(siriMessagesForPublication(postbox: self.postbox, accountPeerId: self.bob.id, ids: ids, requireUnread: false)), [])
        XCTAssertEqual(self.scan().count, 1)
        struct WrongSchema: Encodable {
            let testMarker: Int32 = 1
        }
        self.transaction { transaction in
            transaction.setPreferencesEntry(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings, value: PreferencesEntry(WrongSchema()))
        }
        XCTAssertEqual(self.store.first(siriUnreadAllowedPeerIds(postbox: self.postbox, accountPeerId: self.me.id, candidates: [self.alice.id])), [])
        XCTAssertEqual(self.scan(), [])
        XCTAssertEqual(self.store.first(siriMessagesForPublication(postbox: self.postbox, accountPeerId: self.me.id, ids: ids, requireUnread: false)), [])
    }

    func testExternalProtectionWriteInvalidatesCachedExtensionPreferences() throws {
        self.seed(chat: self.alice, author: self.alice, messages: [(10, "synthetic external-change fixture")], readUpTo: 0)
        // Two independently opened SQLite connections to the same disposable
        // account. The reader remains live as an extension across owner writes.
        let reader = try TestPostbox(name: "unread-cross-store", sharedBasePath: self.store.basePath, isMainProcess: false)
        defer { reader.close() }
        let id = MessageId(peerId: self.alice.id, namespace: Namespaces.Message.Cloud, id: 10)
        func assertVisible(_ visible: Bool, file: StaticString = #filePath, line: UInt = #line) {
            XCTAssertEqual(reader.first(siriUnreadAllowedPeerIds(postbox: reader.postbox, accountPeerId: self.me.id, candidates: [self.alice.id])), visible ? [self.alice.id] : [], file: file, line: line)
            XCTAssertEqual(reader.first(siriMessagesForPublication(postbox: reader.postbox, accountPeerId: self.me.id, ids: [id], requireUnread: true))?.count, visible ? 1 : 0, file: file, line: line)
            XCTAssertEqual(reader.transaction { widgetArchiveShouldRedact(transaction: $0, peerId: self.alice.id) }, !visible, file: file, line: line)
        }
        // Exercise the same raw transaction boundary used by the UI engine wrapper
        // against the already-open independent connection, with no real account.
        func externalPolicy(_ peerId: PeerId) -> String? {
            reader.transaction { tx -> String in
                _internal_readAuthorizedArchivePeerPreference(transaction: tx, id: ApplicationSpecificPreferencesKeys.chatArchiveSettings, accountPeerId: self.me.id, peerId: peerId, as: ChatArchiveSettings.self, evaluate: { value, rawArchive -> String? in
                    if value?.pendingCredentialRevision != nil { return "pending" }
                    let kind = value?.isPasswordConfigured == true ? "configured" : (value == nil ? "absent" : "ordinary")
                    return kind + (rawArchive ? "-archive" : "-root")
                }) ?? "denied"
            }
        }
        assertVisible(true) // caches the absent policy
        XCTAssertEqual(externalPolicy(self.alice.id), "absent-root")
        // The owner commits its opaque pending reservation BEFORE any Keychain
        // operation. Neither this cached extension nor a newly opened
        // extension may treat the old unconfigured record as permission.
        var reserved = ChatArchiveSettings.default
        reserved.pendingCredential = ArchivePendingCredential(revision: UUID().uuidString,
            verifierFingerprint: String(repeating: "b", count: 64), previousVerifierFingerprint: nil,
            previousKeychainAbsent: true, initialEnrollment: true, firstLockedPeerId: self.alice.id.toInt64(), biometricsDomainState: nil)
        self.putProtection(reserved)
        assertVisible(false)
        XCTAssertEqual(externalPolicy(self.alice.id), "pending")
        do {
            let cold = try TestPostbox(name: "unread-pending-cold", sharedBasePath: self.store.basePath, isMainProcess: false)
            defer { cold.close() }
            XCTAssertEqual(cold.first(siriUnreadAllowedPeerIds(postbox: cold.postbox, accountPeerId: self.me.id, candidates: [self.alice.id])), [])
            XCTAssertEqual(cold.first(siriMessagesForPublication(postbox: cold.postbox, accountPeerId: self.me.id, ids: [id], requireUnread: true))?.count, 0)
            XCTAssertTrue(cold.transaction { widgetArchiveShouldRedact(transaction: $0, peerId: self.alice.id) } == true)
            XCTAssertTrue(cold.transaction { archiveNotificationShouldRedact(transaction: $0, peerId: self.alice.id) } == true)
        }
        self.putProtection(.default) // exact owner proved no credential write (fixture)
        assertVisible(true)
        XCTAssertEqual(externalPolicy(self.alice.id), "ordinary-root")
        self.putProtection(reserved) // reservation before the successful mirror
        assertVisible(false)
        var settings = ChatArchiveSettings.default
        settings.isPasswordConfigured = true
        settings.locksArchive = false
        settings.locksSavedMessages = false
        settings.individuallyLockedPeers = [self.alice.id]
        self.putProtection(settings) // owner commits while extension is alive
        assertVisible(false)
        XCTAssertEqual(externalPolicy(self.alice.id), "configured-root")
        // A known peer can belong to Archive before any indexed message exists.
        self.transaction { transaction in
            transaction.updatePeersInternal([self.bob], update: { _, updated in updated })
            transaction.updatePeerChatListInclusion(self.bob.id, inclusion: .ifHasMessagesOrOneOf(groupId: Namespaces.PeerGroup.archive, pinningIndex: nil, minTimestamp: nil))
            XCTAssertNil(transaction.getPeerChatListIndex(self.bob.id))
        }
        XCTAssertEqual(externalPolicy(self.bob.id), "configured-archive")
        self.transaction { transaction in
            transaction.setPreferencesEntry(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings, value: nil)
        }
        assertVisible(true) // invalidates the cached protected hit too
        XCTAssertEqual(externalPolicy(self.alice.id), "absent-root")
        self.putProtection(settings)
        assertVisible(false)
        XCTAssertEqual(externalPolicy(self.alice.id), "configured-root")
    }

    /// The store as the scan would see it, for failure messages.
    private func storeState(_ peers: [Peer]) -> String {
        var lines: [String] = []
        self.transaction { transaction in
            for peer in peers {
                let index = transaction.getPeerChatListIndex(peer.id)
                let readState = transaction.getCombinedPeerReadState(peer.id)
                let inclusion = transaction.getPeerChatListInclusion(peer.id)
                let top = transaction.getTopPeerMessageIndex(peerId: peer.id)
                let stored = transaction.getPeer(peer.id).map { "\(type(of: $0))" } ?? "nil"
                lines.append("peer=\(peer.id) stored=\(stored) chatListIndex=\(String(describing: index)) inclusion=\(inclusion) readState=\(String(describing: readState)) top=\(String(describing: top))")
            }
        }
        let done = DispatchSemaphore(value: 0)
        let disposable = (self.postbox.tailChatListView(groupId: .root, count: 20, summaryComponents: ChatListEntrySummaryComponents()) |> take(1)).start(next: { view, _ in
            lines.append("chatList=" + view.entries.map { entry -> String in
                if case let .MessageEntry(d) = entry {
                    return "entry(\(d.index.messageIndex.id.peerId) readState=\(String(describing: d.readState)) removed=\(d.isRemovedFromTotalUnreadCount) msgs=\(d.messages.map { $0.id.id }))"
                }
                return "\(entry)"
            }.joined(separator: ", "))
            done.signal()
        })
        XCTAssertEqual(done.wait(timeout: .now() + 30.0), .success)
        disposable.dispose()
        for peer in peers {
            let historyDone = DispatchSemaphore(value: 0)
            let historyDisposable = (self.postbox.aroundMessageHistoryViewForLocation(.peer(peerId: peer.id, threadId: nil), anchor: .upperBound, ignoreMessagesInTimestampRange: nil, ignoreMessageIds: Set(), count: 10, fixedCombinedReadStates: nil, topTaggedMessageIdNamespaces: Set(), tag: nil, appendMessagesFromTheSameGroup: false, namespaces: .not(Namespaces.Message.allNonRegular), orderStatistics: .combinedLocation) |> take(1)).start(next: { view, _, _ in
                lines.append("history(\(peer.id)) isLoading=\(view.isLoading) holeEarlier=\(view.holeEarlier) holeLater=\(view.holeLater) entries=" + view.entries.map { entry -> String in
                    let message = entry.message
                    return "[\(message.id.id) author=\(String(describing: message.author?.id)) authorType=\(message.author.map { "\(type(of: $0))" } ?? "nil") peers=\(message.peers.count) text=\(message.text) converted=\(messageWithTelegramMessage(message) != nil)]"
                }.joined(separator: " "))
                historyDone.signal()
            })
            XCTAssertEqual(historyDone.wait(timeout: .now() + 30.0), .success)
            historyDisposable.dispose()
        }
        return lines.joined(separator: "\n")
    }
}

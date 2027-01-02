import Foundation
import XCTest
import Postbox
import TelegramCore
import TelegramUIPreferences

/// Uses the real disposable Postbox fixture used by the native Siri tests.
/// No real account, network, keychain, widget snapshot or user data.
final class WidgetPrivacyPolicyTests: XCTestCase {
    struct WrongSchema: Codable { let marker: Int32 }

    private func authorize(_ store: TestPostbox, own: PeerId) {
        store.transaction { transaction in
            transaction.setState(AuthorizedAccountState(isTestingEnvironment: true,
                masterDatacenterId: 1, peerId: own, state: nil, invalidatedChannels: []))
        }
    }

    private func put(_ settings: ChatArchiveSettings, in store: TestPostbox) {
        store.transaction { transaction in
            transaction.setPreferencesEntry(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings,
                value: PreferencesEntry(settings))
        }
    }

    private func redacted(_ store: TestPostbox, peer: PeerId) -> Bool? {
        return store.transaction { transaction in
            widgetArchiveShouldRedact(transaction: transaction, peerId: peer)
        }
    }

    func testWidgetProjectionRejectsActualArchiveSavedAndIndividualPeerScopes() throws {
        let store = try TestPostbox(name: "widget-archive-privacy")
        defer { store.close() }
        let own = IntentMessageFixtures.user(101, firstName: "Synthetic account")
        let root = IntentMessageFixtures.user(102, firstName: "Synthetic ordinary")
        let archive = IntentMessageFixtures.user(103, firstName: "Synthetic archive")
        let individual = IntentMessageFixtures.user(104, firstName: "Synthetic individual")
        self.authorize(store, own: own.id)
        store.transaction { transaction in
            transaction.updatePeersInternal([own, root, archive, individual], update: { _, updated in updated })
            for peer in [root, archive, individual] {
                let groupId: PeerGroupId = peer.id == archive.id ? Namespaces.PeerGroup.archive : .root
                transaction.updatePeerChatListInclusion(peer.id, inclusion: .ifHasMessagesOrOneOf(groupId: groupId, pinningIndex: nil, minTimestamp: 1_700_000_000))
                transaction.setMessageHistoryAnchor(peerId: peer.id, namespace: Namespaces.Message.Cloud, anchor: .id(1))
                let message = StoreMessage(id: MessageId(peerId: peer.id, namespace: Namespaces.Message.Cloud, id: 2),
                    customStableId: nil, globallyUniqueId: nil, groupingKey: nil, threadId: nil,
                    timestamp: 1_700_000_001, flags: [.Incoming], tags: [], globalTags: [], localTags: [],
                    forwardInfo: nil, authorId: peer.id, text: "synthetic widget message", attributes: [], media: [])
                let _ = transaction.addMessages([message], location: .InOrder)
            }
        }
        let actualGroup = try XCTUnwrap(store.transaction { $0.getPeerChatListIndex(archive.id)?.0 })
        XCTAssertEqual(actualGroup, Namespaces.PeerGroup.archive)
        for peer in [own, root, archive, individual] {
            XCTAssertEqual(self.redacted(store, peer: peer.id), false)
        }
        var settings = ChatArchiveSettings.default
        settings.isPasswordConfigured = true
        settings.locksArchive = false
        settings.locksSavedMessages = false
        settings.individuallyLockedPeers = [individual.id]
        self.put(settings, in: store)
        XCTAssertEqual(self.redacted(store, peer: individual.id), true)
        XCTAssertEqual(self.redacted(store, peer: root.id), false)
        XCTAssertEqual(self.redacted(store, peer: archive.id), false)
        XCTAssertEqual(self.redacted(store, peer: own.id), false)
        settings.locksArchive = true
        settings.locksSavedMessages = true
        self.put(settings, in: store)
        XCTAssertEqual(self.redacted(store, peer: own.id), true)
        XCTAssertEqual(self.redacted(store, peer: archive.id), true)
        XCTAssertEqual(self.redacted(store, peer: individual.id), true)
        XCTAssertEqual(self.redacted(store, peer: root.id), false)
        self.put(.default, in: store)
        XCTAssertEqual(self.redacted(store, peer: archive.id), false)
        XCTAssertEqual(self.redacted(store, peer: individual.id), false)
        XCTAssertEqual(self.redacted(store, peer: own.id), false)
    }

    func testMalformedPolicyAndUnauthenticatedStoreFailClosed() throws {
        let store = try TestPostbox(name: "widget-unknown-privacy")
        defer { store.close() }
        let own = IntentMessageFixtures.user(201, firstName: "Synthetic account")
        let peer = IntentMessageFixtures.user(202, firstName: "Synthetic peer")
        XCTAssertEqual(self.redacted(store, peer: peer.id), true)
        self.authorize(store, own: own.id)
        XCTAssertEqual(self.redacted(store, peer: peer.id), false)
        store.transaction { transaction in
            // A valid Postbox entry of the wrong schema, not corrupt SQLite bytes.
            transaction.setPreferencesEntry(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings,
                value: PreferencesEntry(WrongSchema(marker: 1)))
        }
        XCTAssertEqual(self.redacted(store, peer: peer.id), true)
        XCTAssertEqual(self.redacted(store, peer: own.id), true)
        store.transaction { transaction in
            transaction.setPreferencesEntry(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings, value: nil)
        }
        XCTAssertEqual(self.redacted(store, peer: peer.id), false)
    }

    func testPersistedHiddenAccountsExtensionPolicyRejectsAmbiguousRecords() {
        struct Malformed: Encodable {
            let hidden: [Int64]?
            let owners: [Int64]?
        }
        let candidates: Set<Int64> = [1, 2, 3, 4]
        func visible(_ entry: PreferencesEntry?) -> Set<Int64> {
            return storedVisibleAccountIdsForExtension(entry: entry, candidates: candidates)
        }
        XCTAssertEqual(visible(nil), candidates)
        XCTAssertEqual(visible(PreferencesEntry(HiddenAccountsSettings.default)), candidates)
        XCTAssertEqual(visible(PreferencesEntry(HiddenAccountsSettings(owners: [2: 1, 3: 1]))), [1, 4])
        // Use ordinary, valid encoded records with other field shapes. The
        // strict policy reader must decline them, never invoke Codable casts.
        struct ObjectField: Encodable { let hidden: WrongSchema; let owners: [Int64] }
        struct NarrowField: Encodable { let hidden: [Int32]; let owners: [Int64] }
        struct WrongArray: Encodable { let hidden: [String]; let owners: [Int64] }
        XCTAssertTrue(visible(PreferencesEntry(ObjectField(hidden: WrongSchema(marker: 1), owners: [1]))).isEmpty)
        XCTAssertTrue(visible(PreferencesEntry(NarrowField(hidden: [2], owners: [1]))).isEmpty)
        XCTAssertTrue(visible(PreferencesEntry(WrongArray(hidden: ["two"], owners: [1]))).isEmpty)
        if let standard = PreferencesEntry(HiddenAccountsSettings(owners: [2: 1])) {
            // Only the intact complete record may authorize unrelated candidates.
            for end in 0 ..< standard.data.count {
                XCTAssertTrue(visible(PreferencesEntry(data: Data(standard.data.prefix(end)))).isEmpty)
            }
            var trailing = standard.data
            trailing.append(0)
            XCTAssertTrue(visible(PreferencesEntry(data: trailing)).isEmpty)
        } else {
            XCTFail("Standard policy must encode")
        }
        for malformed in [
            Malformed(hidden: nil, owners: nil),
            Malformed(hidden: [2], owners: nil),
            Malformed(hidden: [2], owners: []),
            Malformed(hidden: [], owners: [1]),
            Malformed(hidden: [2, 2], owners: [1, 3]),
            Malformed(hidden: [2], owners: [2]),
            Malformed(hidden: [2, 3], owners: [1, 2])
        ] {
            XCTAssertTrue(visible(PreferencesEntry(malformed)).isEmpty)
        }
    }

    func testSamePeerAcrossIndependentAccountsNeverBorrowsProtectionState() throws {
        let first = try TestPostbox(name: "widget-account-a")
        defer { first.close() }
        let second = try TestPostbox(name: "widget-account-b")
        defer { second.close() }
        let ownerA = IntentMessageFixtures.user(301, firstName: "Synthetic A")
        let ownerB = IntentMessageFixtures.user(302, firstName: "Synthetic B")
        let peer = IntentMessageFixtures.user(303, firstName: "Synthetic same peer")
        self.authorize(first, own: ownerA.id)
        self.authorize(second, own: ownerB.id)
        var settings = ChatArchiveSettings.default
        settings.isPasswordConfigured = true
        settings.locksArchive = false
        settings.locksSavedMessages = false
        settings.individuallyLockedPeers = [peer.id]
        self.put(settings, in: first)
        XCTAssertEqual(self.redacted(first, peer: peer.id), true)
        XCTAssertEqual(self.redacted(second, peer: peer.id), false)
    }
}

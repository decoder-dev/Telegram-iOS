import Foundation
import XCTest
import TelegramCore
import TelegramUIPreferences

/// Actual Telegram cached-user flags, not a mock view or fake network response.
final class SmartShelfProtectionTests: XCTestCase {
    func testCachedRestrictionTransitionsFailClosed() {
        let initial = CachedUserData()
        XCTAssertTrue(bananaFocusPrivateUserIsRestricted(nil))
        XCTAssertFalse(bananaFocusPrivateUserIsRestricted(initial))
        let receivedRestriction = initial.withUpdatedFlags([.copyProtectionEnabled])
        XCTAssertTrue(bananaFocusPrivateUserIsRestricted(receivedRestriction))
        let sentRestriction = receivedRestriction.withUpdatedFlags([.myCopyProtectionEnabled])
        XCTAssertTrue(bananaFocusPrivateUserIsRestricted(sentRestriction))
        let both = sentRestriction.withUpdatedFlags([.copyProtectionEnabled, .myCopyProtectionEnabled])
        XCTAssertTrue(bananaFocusPrivateUserIsRestricted(both))
        let unprotected = both.withUpdatedFlags([])
        XCTAssertFalse(bananaFocusPrivateUserIsRestricted(unprotected))

        // Native Foundation preference/shape projection, on isolated defaults and two fictitious account records.
        let domain = "BananaSmartShelfImportantNative." + UUID().uuidString
        let defaults = UserDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let metadata = BananaFocusMetadata(unread: true, mentions: false, draft: false, muted: false, protected: false)
        let input = BananaSmartShelfInput(accountId: 1, chats: [BananaSmartShelfChat(peerId: 10, metadata: metadata)], laterPeerIds: [])
        XCTAssertFalse(BananaSmartShelfImportant.isEnabled(accountId: 1, defaults: defaults))
        XCTAssertFalse(BananaSmartShelfImportant.isEnabled(accountId: 2, defaults: defaults))
        XCTAssertEqual(input.destinations(accountId: 1, protectedPeerIds: [], eligibleLaterPeerIds: []), [])
        BananaSmartShelfImportant.setEnabled(true, accountId: 1, defaults: defaults)
        XCTAssertTrue(BananaSmartShelfImportant.isEnabled(accountId: 1, defaults: defaults))
        XCTAssertFalse(BananaSmartShelfImportant.isEnabled(accountId: 2, defaults: defaults))
        XCTAssertEqual(input.destinations(accountId: 1, protectedPeerIds: [], eligibleLaterPeerIds: [], showsImportant: true), [.important])
        XCTAssertEqual(input.destinations(accountId: 2, protectedPeerIds: [], eligibleLaterPeerIds: [], showsImportant: true), [])
        BananaSmartShelfImportant.setEnabled(true, accountId: 2, defaults: defaults)
        BananaSmartShelfImportant.setEnabled(false, accountId: 1, defaults: defaults)
        XCTAssertFalse(BananaSmartShelfImportant.isEnabled(accountId: 1, defaults: defaults))
        XCTAssertTrue(BananaSmartShelfImportant.isEnabled(accountId: 2, defaults: defaults))
        XCTAssertEqual(input.destinations(accountId: 1, protectedPeerIds: [], eligibleLaterPeerIds: [], showsImportant: BananaSmartShelfImportant.isEnabled(accountId: 1, defaults: defaults)), [])
        let draft = BananaSmartShelfChat(peerId: 11, metadata: BananaFocusMetadata(unread: false, mentions: false, draft: true, muted: false, protected: false))
        let mixed = BananaSmartShelfInput(accountId: 1, chats: [draft], laterPeerIds: [12])
        XCTAssertEqual(mixed.destinations(accountId: 1, protectedPeerIds: [], eligibleLaterPeerIds: [12]), [.replyLater, .drafts])
    }
}

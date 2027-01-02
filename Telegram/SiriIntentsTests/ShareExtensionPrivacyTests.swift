import Foundation
import XCTest
import Postbox
import TelegramCore
import TelegramUIPreferences
import AppLockState

/// Disposable values and a temporary lock-state file; no real account, credentials,
/// system share sheet, Intents donation, uploaded media or network.
final class ShareExtensionPrivacyTests: XCTestCase {
    private func record(_ id: Int64, loggedOut: Bool = false) -> AccountRecord<TelegramAccountManagerTypes.Attribute> {
        return AccountRecord(id: AccountRecordId(rawValue: id), attributes: loggedOut ? [.loggedOut(LoggedOutAccountAttribute())] : [], temporarySessionId: nil)
    }

    func testHiddenPrimaryNeverSilentlySwitchesToAnotherVisibleAccount() {
        let records = [self.record(1), self.record(2), self.record(3)]
        let primary = AccountRecordId(rawValue: 1)
        let candidates: Set<Int64> = [1, 2, 3, 4]
        func visible(_ hidden: PreferencesEntry?, currentId: AccountRecordId? = AccountRecordId(rawValue: 1)) -> Set<Int64> {
            return shareExtensionVisibleAccountIds(expectedPrimary: primary, currentId: currentId, records: records, hiddenEntry: hidden, candidates: candidates)
        }
        XCTAssertEqual(visible(nil), [1, 2, 3])
        XCTAssertEqual(visible(PreferencesEntry(HiddenAccountsSettings(owners: [2: 1]))), [1, 3])
        XCTAssertTrue(visible(PreferencesEntry(HiddenAccountsSettings(owners: [1: 2]))).isEmpty)
        XCTAssertTrue(visible(nil, currentId: AccountRecordId(rawValue: 2)).isEmpty)
        XCTAssertTrue(visible(nil, currentId: nil).isEmpty)
        struct WrongShape: Encodable { let hidden: [Int64]; let owners: [Int64] }
        XCTAssertTrue(visible(PreferencesEntry(WrongShape(hidden: [1], owners: []))).isEmpty)
    }

    func testLoggedOutAndMissingRecordsCannotBeSelectedOrPublished() {
        let primary = AccountRecordId(rawValue: 1)
        let candidates: Set<Int64> = [1, 2, 3]
        XCTAssertEqual(shareExtensionVisibleAccountIds(expectedPrimary: primary, currentId: primary,
            records: [self.record(1), self.record(2, loggedOut: true)], hiddenEntry: nil, candidates: candidates), [1])
        XCTAssertTrue(shareExtensionVisibleAccountIds(expectedPrimary: primary, currentId: primary,
            records: [self.record(1, loggedOut: true), self.record(2)], hiddenEntry: nil, candidates: candidates).isEmpty)
        XCTAssertTrue(shareExtensionVisibleAccountIds(expectedPrimary: primary, currentId: primary,
            records: [self.record(2)], hiddenEntry: nil, candidates: candidates).isEmpty)
    }

    func testLocalShareChallengeReceiptNeverTrustsChangedOrMalformedLockState() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("share-lock-fixture-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let path = URL(fileURLWithPath: appLockStatePath(rootPath: directory.path))
        let missing = ShareExtensionLockSnapshot.read(rootPath: directory.path)
        XCTAssertEqual(missing, .missing)
        XCTAssertTrue(missing.permitsWithoutChallenge(hasPasscode: false))
        XCTAssertFalse(missing.permitsWithoutChallenge(hasPasscode: true))
        XCTAssertFalse(missing.matchesVerifiedChallenge(original: missing, hasPasscode: false))
        XCTAssertTrue(missing.matchesVerifiedChallenge(original: missing, hasPasscode: true))

        try JSONEncoder().encode(LockState(isManuallyLocked: false)).write(to: path, options: .atomic)
        let unlocked = ShareExtensionLockSnapshot.read(rootPath: directory.path)
        XCTAssertTrue(unlocked.permitsWithoutChallenge(hasPasscode: true))
        try JSONEncoder().encode(LockState(isManuallyLocked: true)).write(to: path, options: .atomic)
        let locked = ShareExtensionLockSnapshot.read(rootPath: directory.path)
        XCTAssertFalse(locked.permitsWithoutChallenge(hasPasscode: false))
        XCTAssertFalse(locked.permitsWithoutChallenge(hasPasscode: true))
        XCTAssertTrue(locked.matchesVerifiedChallenge(original: locked, hasPasscode: true))
        XCTAssertFalse(locked.matchesVerifiedChallenge(original: unlocked, hasPasscode: true))
        XCTAssertFalse(locked.matchesVerifiedChallenge(original: locked, hasPasscode: false))

        try Data("invalid fixture".utf8).write(to: path, options: .atomic)
        let malformed = ShareExtensionLockSnapshot.read(rootPath: directory.path)
        XCTAssertFalse(malformed.permitsWithoutChallenge(hasPasscode: false))
        XCTAssertFalse(malformed.matchesVerifiedChallenge(original: malformed, hasPasscode: true))
        XCTAssertFalse(ShareExtensionLockSnapshot.unreadable.matchesVerifiedChallenge(original: .unreadable, hasPasscode: true))
        // The helper never changes the lock-state file or unlocks the main app.
        XCTAssertEqual(try Data(contentsOf: path), Data("invalid fixture".utf8))
    }

    func testStoryHandoffRequiresExactOwnerAndCannotReplay() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("share-story-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let now = Date(timeIntervalSince1970: 500)
        let epoch = UUID()
        try ShareStoryHandoff(account: 12, peer: 143, session: 742, epoch: epoch, now: now).write(directory: dir)
        XCTAssertFalse(ShareStoryHandoff.claim(directory: dir, account: 10, peer: 143, session: 742, epoch: epoch, now: now))
        XCTAssertFalse(ShareStoryHandoff.claim(directory: dir, account: 12, peer: 144, session: 742, epoch: epoch, now: now))
        XCTAssertFalse(ShareStoryHandoff.claim(directory: dir, account: 12, peer: 143, session: 742, epoch: epoch, now: now.addingTimeInterval(601)))
        XCTAssertTrue(ShareStoryHandoff.claim(directory: dir, account: 12, peer: 143, session: 742, epoch: epoch, now: now))
        XCTAssertFalse(ShareStoryHandoff.claim(directory: dir, account: 12, peer: 143, session: 742, epoch: epoch, now: now))
    }

    func testFreshPostboxReaderProtectsLegacyCredentialTargets() throws {
        let store = try TestPostbox(name: "share-retained-privacy-fixture")
        defer { store.close() }
        let own = IntentMessageFixtures.user(301, firstName: "Synthetic own")
        let ordinary = IntentMessageFixtures.user(302, firstName: "Synthetic ordinary")
        store.transaction { tx in
            tx.setState(AuthorizedAccountState(isTestingEnvironment: true, masterDatacenterId: 1, peerId: own.id, state: nil, invalidatedChannels: []))
            tx.updatePeersInternal([own, ordinary], update: { _, updated in updated })
        }
        for legacy in [true, false] {
            var stored = ChatArchiveSettings.default
            stored.isPasswordConfigured = false
            if legacy { stored.legacyLockPasswordHash = "synthetic-retained-legacy" }
            else { stored.passwordVerifier = "synthetic-retained-backup" }
            store.transaction { tx in
                tx.setPreferencesEntry(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings, value: PreferencesEntry(stored))
            }
            XCTAssertEqual(store.transaction { tx -> Bool in
                // The actual decoder promotes either persisted verifier before the admission check.
                guard let policy = shareArchiveCandidatePolicy(transaction: tx, accountPeerId: own.id), policy.isPasswordConfigured else { return false }
                return shareArchiveCandidateIds(transaction: tx, accountPeerId: own.id, policy: policy, candidates: [own.id, ordinary.id]) == [ordinary.id]
            }, true)
        }
    }
}

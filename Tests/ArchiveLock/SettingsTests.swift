import Foundation
import XCTest

final class ArchiveSettingsTests: XCTestCase {
    func testLegacyCredentialSurvivesUnrelatedSettingsWrite() throws {
        let data = Data(#"{"isHiddenByDefault":1,"lockPasswordHash":"legacy-test-hash"}"#.utf8)
        let original = try JSONDecoder().decode(ChatArchiveSettings.self, from: data)
        XCTAssertTrue(original.isPasswordConfigured, "Redact before Keychain migration")
        let edited = original.withUpdatedUseBiometrics(true)
        let restored = try JSONDecoder().decode(ChatArchiveSettings.self, from: JSONEncoder().encode(edited))
        XCTAssertEqual(restored.legacyLockPasswordHash, "legacy-test-hash")
        XCTAssertTrue(restored.isPasswordConfigured)
    }

    func testSuccessfulMigrationAndRemovalDoNotRestoreLegacyCredential() throws {
        let original = ChatArchiveSettings(isHiddenByDefault: true, hiddenPsaPeerId: nil, legacyLockPasswordHash: "legacy-test-hash")
        let migrated = original.clearingLegacyPasswordHash().withUpdatedIsPasswordConfigured(true)
        let restored = try JSONDecoder().decode(ChatArchiveSettings.self, from: JSONEncoder().encode(migrated))
        XCTAssertNil(restored.legacyLockPasswordHash)
        XCTAssertTrue(restored.isPasswordConfigured)
        let removed = restored.withUpdatedIsPasswordConfigured(false)
        let unlocked = try JSONDecoder().decode(ChatArchiveSettings.self, from: JSONEncoder().encode(removed))
        XCTAssertFalse(unlocked.isPasswordConfigured)
        XCTAssertNil(unlocked.legacyLockPasswordHash)
    }

    func testLockTargetsDefaultToBothAndSurviveEveryOtherWrite() throws {
        let older = try JSONDecoder().decode(ChatArchiveSettings.self, from: Data(#"{"isHiddenByDefault":0,"isPasswordConfigured":1}"#.utf8))
        XCTAssertTrue(older.locksArchive && older.locksSavedMessages, "Settings written before the choice lock both, as they did")
        XCTAssertTrue(older.isArchiveLocked && older.isSavedMessagesLocked)

        let savedOnly = older.withUpdatedLockTargets(archive: false, savedMessages: true)
        XCTAssertFalse(savedOnly.isArchiveLocked)
        XCTAssertTrue(savedOnly.isSavedMessagesLocked)
        for edited in [savedOnly.withUpdatedUseBiometrics(true), savedOnly.withUpdatedPasswordVerifier("v"), savedOnly.clearingLegacyPasswordHash(), savedOnly.withUpdatedIsPasswordConfigured(true), savedOnly.withUpdatedBiometricsDomainState(Data([1]))] {
            XCTAssertFalse(edited.locksArchive, "Another settings write must keep the choice")
            XCTAssertTrue(edited.locksSavedMessages)
        }
        let restored = try JSONDecoder().decode(ChatArchiveSettings.self, from: JSONEncoder().encode(savedOnly))
        XCTAssertFalse(restored.locksArchive)
        XCTAssertTrue(restored.locksSavedMessages)
    }

    func testAtLeastOneTargetStaysLockedAndNothingIsLockedWithoutAPassword() {
        let settings = ChatArchiveSettings(isHiddenByDefault: false, hiddenPsaPeerId: nil, isPasswordConfigured: true)
        let none = settings.withUpdatedLockTargets(archive: false, savedMessages: false)
        XCTAssertTrue(none.locksArchive, "Asking for neither keeps the Archive locked")
        XCTAssertFalse(none.locksSavedMessages)
        let unprotected = ChatArchiveSettings(isHiddenByDefault: false, hiddenPsaPeerId: nil)
        XCTAssertFalse(unprotected.isArchiveLocked)
        XCTAssertFalse(unprotected.isSavedMessagesLocked)
    }

    func testIndividualChatLockPreservesItsScopeAndRoundTrips() throws {
        let peer = EnginePeer.Id(42)
        let other = EnginePeer.Id(43)
        let settings = ChatArchiveSettings.default.withUpdatedIsPasswordConfigured(true)
            .withUpdatedIndividualLock(peer, locked: true)
            .withUpdatedLockTargets(archive: false, savedMessages: false)
            .withUpdatedUseBiometrics(true)
        let saved = try JSONDecoder().decode(ChatArchiveSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertTrue(saved.locksPeer(peer))
        XCTAssertFalse(saved.locksPeer(other))
        XCTAssertFalse(saved.isArchiveLocked)
        XCTAssertFalse(saved.isSavedMessagesLocked)
        let removed = saved.withUpdatedIndividualLock(peer, locked: false)
        let restored = try JSONDecoder().decode(ChatArchiveSettings.self, from: JSONEncoder().encode(removed))
        XCTAssertFalse(restored.locksPeer(peer))
        XCTAssertFalse(restored.isArchiveLocked)
        XCTAssertTrue(saved.withUpdatedIsPasswordConfigured(false).individuallyLockedPeers.isEmpty)
    }
    func testOpaqueProtectionPresentationRevisionSurvivesEveryOtherWrite() throws {
        let old = try JSONDecoder().decode(ChatArchiveSettings.self, from: Data(#"{"isHiddenByDefault":0}"#.utf8))
        XCTAssertNil(old.protectionPresentationRevision)
        let revision = UUID().uuidString
        let peer = EnginePeer.Id(4242)
        var configured = old.withUpdatedIsPasswordConfigured(true)
        configured.protectionPresentationRevision = revision
        for edited in [configured, configured.clearingLegacyPasswordHash(), configured.withUpdatedUseBiometrics(true),
                       configured.withUpdatedIsPasswordConfigured(false), configured.withUpdatedPasswordVerifier("test-verifier"),
                       configured.withUpdatedBiometricsDomainState(Data([1])), configured.withUpdatedLockTargets(archive: false, savedMessages: true),
                       configured.withUpdatedIndividualLock(peer, locked: true)] {
            let restored = try JSONDecoder().decode(ChatArchiveSettings.self, from: JSONEncoder().encode(edited))
            XCTAssertEqual(restored.protectionPresentationRevision, revision)
            XCTAssertEqual(restored, edited)
        }
    }

    func testPendingCredentialSurvivesEverySettingsTransformationAndStrictDecode() throws {
        var settings = ChatArchiveSettings.default
        let pending = ArchivePendingCredential(revision: UUID().uuidString, verifierFingerprint: String(repeating: "a", count: 64),
            previousVerifierFingerprint: nil, previousKeychainAbsent: true, initialEnrollment: true,
            firstLockedPeerId: 123, biometricsDomainState: nil)
        settings.pendingCredential = pending
        for updated in [settings, settings.clearingLegacyPasswordHash(), settings.withUpdatedUseBiometrics(true),
                        settings.withUpdatedIsPasswordConfigured(true), settings.withUpdatedPasswordVerifier("synthetic-verifier"),
                        settings.withUpdatedBiometricsDomainState(Data([1])), settings.withUpdatedIndividualLock(EnginePeer.Id(124), locked:true),
                        settings.withUpdatedLockTargets(archive:false,savedMessages:true)] {
            let restored = try JSONDecoder().decode(ChatArchiveSettings.self, from: JSONEncoder().encode(updated))
            XCTAssertEqual(restored.pendingCredential, pending)
            XCTAssertEqual(restored.pendingCredentialRevision, pending.revision)
            XCTAssertTrue(restored.effectivePresentationLockedPeers.contains(EnginePeer.Id(123)))
            XCTAssertTrue(restored.isArchiveLocked && restored.isSavedMessagesLocked)
        }
        let malformed = Data(#"{"isHiddenByDefault":0,"pendingCredential":"not-a-marker"}"#.utf8)
        XCTAssertThrowsError(try JSONDecoder().decode(ChatArchiveSettings.self, from: malformed))
        for (key, invalid) in [("verifierFingerprint", "not-hex" as Any), ("firstLockedPeerId", Int64(bitPattern: UInt64(7) << 32 | 1) as Any),
                               ("firstLockedPeerId", Int64(bitPattern: UInt64(1) << 61 | UInt64(2) << 32 | 1) as Any)] {
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any])
            var marker = try XCTUnwrap(object["pendingCredential"] as? [String: Any])
            marker[key] = invalid
            object["pendingCredential"] = marker
            XCTAssertThrowsError(try JSONDecoder().decode(ChatArchiveSettings.self, from: JSONSerialization.data(withJSONObject: object)))
        }

        var older = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(ChatArchiveSettings.default)) as? [String: Any])
        older["individuallyLockedPeers"] = [Int64(bitPattern: UInt64(1) << 61 | UInt64(2) << 32 | 1)]
        XCTAssertThrowsError(try JSONDecoder().decode(ChatArchiveSettings.self, from: JSONSerialization.data(withJSONObject: older)))

    }

}

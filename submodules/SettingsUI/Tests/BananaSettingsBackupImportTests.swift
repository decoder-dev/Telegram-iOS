import Foundation
import XCTest
import TelegramUIPreferences
@testable import SettingsUI

final class BananaSettingsBackupImportTests: XCTestCase {
    func testOrdinaryImportKeepsProtectionChangedAfterPreview() throws {
        var before = ForkExtrasSettings.defaultSettings
        before.instantPasscodeLock = false
        before.updateCheckAutomatically = false
        let fileValues: [String: Any] = ["instantPasscodeLock": false, "updateCheckAutomatically": true]
        let preview = BananaSettingsBackup.apply(fileValues, to: before)
        XCTAssertEqual(BananaSettingsBackup.protectiveChangeCount(from: before, to: preview), 0)
        XCTAssertGreaterThan(BananaSettingsBackup.changeCount(from: before, to: preview), 0)

        var current = before
        current.instantPasscodeLock = true
        let ordinary = BananaSettingsBackup.apply(fileValues, to: current, includingProtective: false)
        XCTAssertTrue(ordinary.instantPasscodeLock)
        XCTAssertTrue(ordinary.updateCheckAutomatically)
        let explicit = BananaSettingsBackup.apply(fileValues, to: current, includingProtective: true)
        XCTAssertFalse(explicit.instantPasscodeLock)
    }

    func testExplicitConfirmationChangesOnlyProtectionThatDifferedInPreview() {
        var before = ForkExtrasSettings.defaultSettings
        before.instantPasscodeLock = true
        before.streamerMode = false
        let values: [String: Any] = ["instantPasscodeLock": false, "streamerMode": false]
        let preview = BananaSettingsBackup.apply(values, to: before)
        XCTAssertEqual(BananaSettingsBackup.protectiveChangeCount(from: before, to: preview), 1)
        let approved = BananaSettingsBackup.valuesForConfirmedPreview(values, from: before, to: preview)
        var current = before
        current.streamerMode = true
        let applied = BananaSettingsBackup.apply(approved, to: current, includingProtective: true)
        XCTAssertFalse(applied.instantPasscodeLock)
        XCTAssertTrue(applied.streamerMode)
    }

    func testReaderAcceptsShortReadsAndExactEOFButNeverAByteOverLimit() throws {
        var chunks = [Data([1]), Data([2, 3])]
        let exact = try BananaSettingsBackupIO.boundedRead(limit: 3) { request in
            if chunks.isEmpty {
                XCTAssertEqual(request, 1)
                return nil
            }
            return chunks.removeFirst()
        }
        XCTAssertEqual(exact, Data([1, 2, 3]))
        var growing = [Data([1, 2, 3]), Data([4])]
        XCTAssertThrowsError(try BananaSettingsBackupIO.boundedRead(limit: 3) { _ in growing.removeFirst() }) { error in
            XCTAssertEqual(error as? BananaSettingsBackupIO.Failure, .tooLarge)
        }
    }

    func testLocalAppearanceBackupUsesOnlyCanonicalKeyAndCountsOneChoice() throws {
        let current = ForkExtrasSettings.defaultSettings
        XCTAssertTrue(current.disableCustomBackgrounds)
        let legacy = BananaSettingsBackup.apply(["disableCustomBackgrounds": false], to: current)
        XCTAssertTrue(legacy.disableCustomBackgrounds)
        XCTAssertEqual(BananaSettingsBackup.changeCount(from: current, to: legacy), 0)
        let requested: [String: Any] = ["disableCustomBackgrounds": true, "localChatAppearanceV1": false]
        let preview = BananaSettingsBackup.apply(requested, to: current)
        XCTAssertFalse(preview.disableCustomBackgrounds)
        XCTAssertEqual(BananaSettingsBackup.changeCount(from: current, to: preview), 1)
        XCTAssertEqual(BananaSettingsBackup.protectiveChangeCount(from: current, to: preview), 1)
        let exported = try XCTUnwrap(BananaSettingsBackup.exportData(preview))
        let file = try XCTUnwrap(JSONSerialization.jsonObject(with: exported) as? [String: Any])
        let encoded = try XCTUnwrap(file["settings"] as? [String: Any])
        XCTAssertNil(encoded["disableCustomBackgrounds"])
        XCTAssertEqual(encoded["localChatAppearanceV1"] as? Bool, false)
        let reimported = try XCTUnwrap(BananaSettingsBackup.importedValues(from: exported))
        XCTAssertFalse(BananaSettingsBackup.apply(reimported, to: current).disableCustomBackgrounds)
    }

    func testLocalAppearanceCannotBeChangedByOrdinaryImport() {
        let current = ForkExtrasSettings.defaultSettings
        let values: [String: Any] = ["localChatAppearanceV1": false]
        XCTAssertTrue(BananaSettingsBackup.apply(values, to: current, includingProtective: false).disableCustomBackgrounds)
        let preview = BananaSettingsBackup.apply(values, to: current)
        let confirmed = BananaSettingsBackup.valuesForConfirmedPreview(values, from: current, to: preview)
        XCTAssertFalse(BananaSettingsBackup.apply(confirmed, to: current, includingProtective: true).disableCustomBackgrounds)
        var baseline = current
        baseline.updateCheckAutomatically = false
        let malformed = BananaSettingsBackup.apply(["localChatAppearanceV1": false, "updateCheckAutomatically": "invalid"], to: baseline)
        XCTAssertFalse(malformed.disableCustomBackgrounds)
        XCTAssertFalse(malformed.updateCheckAutomatically)
    }
}

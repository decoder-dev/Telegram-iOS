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
}

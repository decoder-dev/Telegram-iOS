import Foundation
import XCTest
@testable import TelegramCore

final class AccountRecordsSnapshotTests: XCTestCase {
    func testUnreadableSnapshotReturnsNil() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }

        XCTAssertNil(AccountManager<TelegramAccountManagerTypes>.getCurrentRecords(basePath: directory.path))

        let snapshot = directory.appendingPathComponent("atomic-state")
        try Data("invalid JSON".utf8).write(to: snapshot)
        XCTAssertNil(AccountManager<TelegramAccountManagerTypes>.getCurrentRecords(basePath: directory.path))
    }
}

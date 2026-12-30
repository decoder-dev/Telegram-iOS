import Foundation

public struct BananaReminderRecord: Codable, Equatable {
    public let id: UUID
    public let accountId: Int64
    public let accountPeerId: Int64
    public let bookmarkIdentity: String
    public let fireAt: Date

    public init(id: UUID, accountId: Int64, accountPeerId: Int64, bookmarkIdentity: String, fireAt: Date) {
        self.id = id
        self.accountId = accountId
        self.accountPeerId = accountPeerId
        self.bookmarkIdentity = bookmarkIdentity
        self.fireAt = fireAt
    }
    public var identifier: String { BananaReminderLedger.identifierPrefix + id.uuidString }
}

public struct BananaReminderPlan {
    public let records: [BananaReminderRecord]
    public let removed: [BananaReminderRecord]
    public let scheduled: BananaReminderRecord
}

public struct BananaReminderRemoval {
    public let records: [BananaReminderRecord]
    public let removed: [BananaReminderRecord]
}

/// No timers and no text/preview payload. An opaque fresh UUID makes cancellation and
/// completion ordering safe even when a reminder is replaced during an asynchronous request.
public enum BananaReminderLedger {
    public static let identifierPrefix = "banana-bookmark-reminder-"
    public static let maxReminders = 24
    public static func plan(records: [BananaReminderRecord], accountId: Int64, accountPeerId: Int64, bookmarkIdentity: String, fireAt: Date, now: Date, authorized: Bool) -> BananaReminderPlan? {
        let seconds = fireAt.timeIntervalSince(now)
        guard authorized, seconds.isFinite, seconds >= 1, seconds <= 30 * 24 * 3600,
              !bookmarkIdentity.isEmpty, bookmarkIdentity.utf8.count <= 128 else { return nil }
        let update = remove(records) { $0.accountId == accountId && $0.accountPeerId == accountPeerId && $0.bookmarkIdentity == bookmarkIdentity }
        guard update.records.count < maxReminders else { return nil }
        let record = BananaReminderRecord(id: UUID(), accountId: accountId, accountPeerId: accountPeerId, bookmarkIdentity: bookmarkIdentity, fireAt: fireAt)
        return BananaReminderPlan(records: update.records + [record], removed: update.removed, scheduled: record)
    }

    public static func cancelBookmark(records: [BananaReminderRecord], accountPeerId: Int64, identity: String) -> BananaReminderRemoval {
        return remove(records) { $0.accountPeerId == accountPeerId && $0.bookmarkIdentity == identity }
    }
    public static func cancelBookmarkForAccount(records: [BananaReminderRecord], accountId: Int64, accountPeerId: Int64, identity: String) -> BananaReminderRemoval {
        return remove(records) { $0.accountId == accountId && $0.accountPeerId == accountPeerId && $0.bookmarkIdentity == identity }
    }
    public static func cancelInactiveAccounts(records: [BananaReminderRecord], activeAccountIds: Set<Int64>) -> BananaReminderRemoval {
        return remove(records) { !activeAccountIds.contains($0.accountId) }
    }
    public static func cancelRecord(records: [BananaReminderRecord], id: UUID) -> BananaReminderRemoval {
        return remove(records) { $0.id == id }
    }

    private static func remove(_ records: [BananaReminderRecord], _ shouldRemove: (BananaReminderRecord) -> Bool) -> BananaReminderRemoval {
        var remaining: [BananaReminderRecord] = []
        var removed: [BananaReminderRecord] = []
        for record in records {
            if shouldRemove(record) { removed.append(record) } else { remaining.append(record) }
        }
        return BananaReminderRemoval(records: remaining, removed: removed)
    }
}

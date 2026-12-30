import Foundation

public struct BananaReminderRecord: Codable, Equatable {
    public let id: UUID
    public let accountId: Int64
    public let accountPeerId: Int64
    public let bookmarkIdentity: String
    public let fireAt: Date
    public let pending: Bool?
    public let retiredAt: Date?

    public init(id: UUID, accountId: Int64, accountPeerId: Int64, bookmarkIdentity: String, fireAt: Date, pending: Bool? = nil, retiredAt: Date? = nil) {
        self.id = id
        self.accountId = accountId
        self.accountPeerId = accountPeerId
        self.bookmarkIdentity = bookmarkIdentity
        self.fireAt = fireAt
        self.pending = pending
        self.retiredAt = retiredAt
    }
    public var operationKey: BananaReminderOperationKey { BananaReminderOperationKey(accountId: accountId, accountPeerId: accountPeerId, identity: bookmarkIdentity) }
    public func withPending(_ value: Bool) -> BananaReminderRecord { BananaReminderRecord(id: id, accountId: accountId, accountPeerId: accountPeerId, bookmarkIdentity: bookmarkIdentity, fireAt: fireAt, pending: value ? true : nil, retiredAt: retiredAt) }
    public func retiring(at now: Date) -> BananaReminderRecord { BananaReminderRecord(id: id, accountId: accountId, accountPeerId: accountPeerId, bookmarkIdentity: bookmarkIdentity, fireAt: fireAt, pending: pending, retiredAt: retiredAt ?? now) }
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
    public static let maxJournalRecords = maxReminders * 2 + 96
    public static let retiredRetention: TimeInterval = 30 * 24 * 3600
    public static let retiredAbsenceGrace: TimeInterval = 24 * 3600

    public static func scheduledDate(records: [BananaReminderRecord], key: BananaReminderOperationKey, now: Date) -> Date? {
        return records.last { $0.operationKey == key && $0.pending != true && $0.retiredAt == nil && $0.fireAt > now }?.fireAt
    }

    /// Committed due records no longer occupy a live scheduling slot, but keep
    /// their scoped identity so delivered notifications can be tapped or cancelled.
    /// Do not touch in-flight stages. Retire old OS notifications after a generous
    /// 30-day opportunity to tap, and keep their durable cancellation tombstones.
    public static func retireExpired(records: [BananaReminderRecord], now: Date) -> BananaReminderRemoval {
        var retained: [BananaReminderRecord] = []
        var removed: [BananaReminderRecord] = []
        for record in records {
            guard record.pending != true, record.retiredAt != nil || record.fireAt <= now else {
                retained.append(record)
                continue
            }
            if now.timeIntervalSince(record.fireAt) >= retiredRetention {
                removed.append(record)
            } else {
                retained.append(record.retiring(at: now))
            }
        }
        return BananaReminderRemoval(records: retained, removed: removed)
    }

    /// A snapshot may discard only its own previously retired, absent IDs after
    /// the grace window, never a newer or still-adding notification.
    public static func pruneAbsentRetired(records: [BananaReminderRecord], snapshotIds: Set<String>, availableIDs: Set<String>, addingIds: Set<String>, now: Date) -> BananaReminderRemoval {
        return remove(records) {
            $0.pending != true && $0.retiredAt != nil && now.timeIntervalSince($0.fireAt) >= retiredAbsenceGrace &&
            snapshotIds.contains($0.identifier) && !availableIDs.contains($0.identifier) && !addingIds.contains($0.identifier)
        }
    }
    public static func plan(records: [BananaReminderRecord], accountId: Int64, accountPeerId: Int64, bookmarkIdentity: String, fireAt: Date, now: Date, authorized: Bool) -> BananaReminderPlan? {
        let seconds = fireAt.timeIntervalSince(now)
        guard authorized, seconds.isFinite, seconds >= 1, seconds <= 30 * 24 * 3600,
              !bookmarkIdentity.isEmpty, bookmarkIdentity.utf8.count <= 128 else { return nil }
        let retirement = retireExpired(records: records, now: now)
        let update = remove(retirement.records) { $0.accountId == accountId && $0.accountPeerId == accountPeerId && $0.bookmarkIdentity == bookmarkIdentity }
        let liveCount = update.records.filter { $0.pending == true || ($0.retiredAt == nil && $0.fireAt > now) }.count
        guard liveCount < maxReminders, update.records.count < maxJournalRecords else { return nil }
        let record = BananaReminderRecord(id: UUID(), accountId: accountId, accountPeerId: accountPeerId, bookmarkIdentity: bookmarkIdentity, fireAt: fireAt)
        return BananaReminderPlan(records: update.records + [record], removed: retirement.removed + update.removed, scheduled: record)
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

    // Preserve committed reminders until the OS has accepted the replacement.
    public static func staged(records: [BananaReminderRecord], plan: BananaReminderPlan) -> [BananaReminderRecord] {
        return records + [plan.scheduled.withPending(true)]
    }
    public static func commitStaged(records: [BananaReminderRecord], id: UUID) -> BananaReminderRemoval? {
        guard let staged = records.first(where: { $0.id == id && $0.pending == true }) else { return nil }
        let result = remove(records) { $0.operationKey == staged.operationKey && $0.id != id }
        let committed = result.records.map { $0.id == id ? $0.withPending(false) : $0 }
        return BananaReminderRemoval(records: committed, removed: result.removed)
    }

    /// Reconcile only interrupted staged actions. OS membership is obtained once on
    /// account lifecycle startup if such a journal entry actually exists.
    public static func recover(records: [BananaReminderRecord], availableIDs: Set<String>, busyKeys: Set<BananaReminderOperationKey>) -> BananaReminderRemoval {
        var remaining = records
        var removed: [BananaReminderRecord] = []
        let candidates = records.filter { $0.pending == true && !busyKeys.contains($0.operationKey) }
        // Only the newest explicitly requested replacement per key may be committed.
        // An older staged UUID was superseded even if the OS still contains it.
        var handled = Set<BananaReminderOperationKey>()
        for candidate in candidates.reversed() {
            guard handled.insert(candidate.operationKey).inserted else { continue }
            let update: BananaReminderRemoval
            if availableIDs.contains(candidate.identifier), let committed = commitStaged(records: remaining, id: candidate.id) {
                update = committed
            } else {
                update = remove(remaining) { $0.operationKey == candidate.operationKey && $0.pending == true }
            }
            remaining = update.records
            removed.append(contentsOf: update.removed)
        }
        return BananaReminderRemoval(records: remaining, removed: removed)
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

/// A bounded, in-memory generation ledger for explicit asynchronous requests.
public struct BananaReminderOperationKey: Hashable {
    public let accountId: Int64
    public let accountPeerId: Int64
    public let identity: String
    public init(accountId: Int64, accountPeerId: Int64, identity: String) {
        self.accountId = accountId
        self.accountPeerId = accountPeerId
        self.identity = identity
    }
}

public struct BananaReminderOperations {
    private var tokens: [BananaReminderOperationKey: UUID] = [:]
    public init() {}
    public var busyKeys: Set<BananaReminderOperationKey> { Set(tokens.keys) }
    public mutating func begin(_ key: BananaReminderOperationKey) -> UUID? {
        guard tokens[key] != nil || tokens.count < BananaReminderLedger.maxReminders else { return nil }
        let token = UUID()
        tokens[key] = token
        return token
    }
    public func isCurrent(_ key: BananaReminderOperationKey, _ token: UUID) -> Bool {
        return tokens[key] == token
    }
    @discardableResult
    public mutating func finish(_ key: BananaReminderOperationKey, _ token: UUID) -> Bool {
        guard isCurrent(key, token) else { return false }
        tokens.removeValue(forKey: key)
        return true
    }
    public mutating func cancel(_ key: BananaReminderOperationKey) {
        tokens.removeValue(forKey: key)
    }
    public mutating func cancelBookmark(accountPeerId: Int64, identity: String) {
        tokens = tokens.filter { $0.key.accountPeerId != accountPeerId || $0.key.identity != identity }
    }
    public mutating func retainActive(_ ids: Set<Int64>) {
        tokens = tokens.filter { ids.contains($0.key.accountId) }
    }
}

/// Persist opaque cancellation tombstones atomically with records. A crash between
/// committing/removing a ledger record and calling the OS cannot orphan its request.
public struct BananaReminderStorage: Codable {
    public let records: [BananaReminderRecord]
    public let cancellationIds: Set<String>
    public init(records: [BananaReminderRecord] = [], cancellationIds: Set<String> = []) {
        self.records = records
        self.cancellationIds = cancellationIds
    }

    public func replacing(records: [BananaReminderRecord], removing: [BananaReminderRecord] = []) -> BananaReminderStorage {
        return BananaReminderStorage(records: records, cancellationIds: cancellationIds.union(removing.map { $0.identifier }))
    }

    public func confirmingAbsent(requested: Set<String>, available: Set<String>, adding: Set<String>) -> BananaReminderStorage {
        let confirmed = requested.subtracting(available).subtracting(adding)
        return BananaReminderStorage(records: records, cancellationIds: cancellationIds.subtracting(confirmed))
    }
}

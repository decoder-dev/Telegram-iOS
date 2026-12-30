import Foundation
import UserNotifications

/// Main-app-only bridge to the operating system notification scheduler. The notification
/// request contains no contact, account, thread, message ID or bookmark preview.
public enum BananaBookmarkReminders {
    private static let key = "BananaGram.bookmarkReminders"
    private static let lock = NSLock()
    private static var activeAccounts: Set<Int64> = []
    private static var operations = BananaReminderOperations()
    private static var recoveringInterrupted = false

    private static func beginOperation(_ key: BananaReminderOperationKey) -> UUID? {
        lock.lock()
        defer { lock.unlock() }
        guard activeAccounts.contains(key.accountId) else { return nil }
        return operations.begin(key)
    }

    private static func isCurrent(_ key: BananaReminderOperationKey, _ token: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return activeAccounts.contains(key.accountId) && operations.isCurrent(key, token)
    }

    private static func finishOperation(_ key: BananaReminderOperationKey, _ token: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return operations.finish(key, token)
    }

    private static func read() -> [BananaReminderRecord] {
        guard let data = UserDefaults.standard.data(forKey: key), data.count <= 64 * 1024,
              let records = try? JSONDecoder().decode([BananaReminderRecord].self, from: data) else { return [] }
        return records
    }

    private static func write(_ records: [BananaReminderRecord]) -> Bool {
        guard let data = try? JSONEncoder().encode(records) else { return false }
        UserDefaults.standard.set(data, forKey: key)
        return true
    }

    private static func cancelOS(_ records: [BananaReminderRecord]) {
        guard !records.isEmpty else { return }
        let ids = records.map { $0.identifier }
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: ids)
        center.removeDeliveredNotifications(withIdentifiers: ids)
    }

    public static func isReminderIdentifier(_ id: String) -> Bool {
        return id.hasPrefix(BananaReminderLedger.identifierPrefix)
    }

    public static func contains(accountId: Int64, accountPeerId: Int64, identity: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return read().contains { $0.accountId == accountId && $0.accountPeerId == accountPeerId && $0.bookmarkIdentity == identity }
    }

    public static func cancelBookmark(accountPeerId: Int64, identity: String) {
        lock.lock()
        operations.cancelBookmark(accountPeerId: accountPeerId, identity: identity)
        let removal = BananaReminderLedger.cancelBookmark(records: read(), accountPeerId: accountPeerId, identity: identity)
        if !removal.removed.isEmpty { _ = write(removal.records) }
        lock.unlock()
        cancelOS(removal.removed)
    }

    public static func cancel(accountId: Int64, accountPeerId: Int64, identity: String) {
        lock.lock()
        operations.cancel(BananaReminderOperationKey(accountId: accountId, accountPeerId: accountPeerId, identity: identity))
        let removal = BananaReminderLedger.cancelBookmarkForAccount(records: read(), accountId: accountId, accountPeerId: accountPeerId, identity: identity)
        if !removal.removed.isEmpty { _ = write(removal.records) }
        lock.unlock()
        cancelOS(removal.removed)
    }

    /// Called by the main app's already existing account-record lifecycle signal. No polling.
    public static func updateActiveAccounts(_ ids: Set<Int64>) {
        lock.lock()
        activeAccounts = ids
        operations.retainActive(ids)
        let removal = BananaReminderLedger.cancelInactiveAccounts(records: read(), activeAccountIds: ids)
        if !removal.removed.isEmpty { _ = write(removal.records) }
        lock.unlock()
        cancelOS(removal.removed)
        recoverInterruptedIfNeeded()
    }

    private static func recoverInterruptedIfNeeded() {
        lock.lock()
        let busyKeys = operations.busyKeys
        guard !recoveringInterrupted, read().contains(where: { $0.pending == true && !busyKeys.contains($0.operationKey) }) else {
            lock.unlock()
            return
        }
        recoveringInterrupted = true
        lock.unlock()
        let center = UNUserNotificationCenter.current()
        center.getPendingNotificationRequests { pending in
            center.getDeliveredNotifications { delivered in
                let available = Set(pending.map { $0.identifier } + delivered.map { $0.request.identifier })
                lock.lock()
                recoveringInterrupted = false
                let result = BananaReminderLedger.recover(records: read(), availableIDs: available, busyKeys: operations.busyKeys)
                let persisted = write(result.records)
                lock.unlock()
                if persisted { cancelOS(result.removed) }
            }
        }
    }

    private static func removeRecord(_ record: BananaReminderRecord) {
        lock.lock()
        let removal = BananaReminderLedger.cancelRecord(records: read(), id: record.id)
        if !removal.removed.isEmpty { _ = write(removal.records) }
        lock.unlock()
        cancelOS([record])
    }

    /// Always initiated by an explicit UI choice, never just by viewing a bookmark.
    /// stillEligible is main-thread-only and must recheck the bookmark and its protection.
    public static func schedule(accountId: Int64, accountPeerId: Int64, identity: String, delay: TimeInterval, russian: Bool, stillEligible: @escaping () -> Bool, completion: @escaping (Bool) -> Void) {
        let center = UNUserNotificationCenter.current()
        let operation = BananaReminderOperationKey(accountId: accountId, accountPeerId: accountPeerId, identity: identity)
        guard let token = beginOperation(operation) else {
            DispatchQueue.main.async { completion(false) }
            return
        }
        let finish: (Bool) -> Void = { success in
            if finishOperation(operation, token) { DispatchQueue.main.async { completion(success) } }
        }
        func authorized(_ granted: Bool) {
            guard granted, isCurrent(operation, token) else { finish(false); return }
            center.getPendingNotificationRequests { requests in
              DispatchQueue.main.async {
                // Keep headroom for call/service notifications and the operating system's pending limit.
                guard requests.count < 48, isCurrent(operation, token), stillEligible() else { finish(false); return }
                lock.lock()
                let now = Date()
                let records = read()
                let plan = activeAccounts.contains(accountId) && operations.isCurrent(operation, token) ? BananaReminderLedger.plan(records: records, accountId: accountId, accountPeerId: accountPeerId, bookmarkIdentity: identity, fireAt: now.addingTimeInterval(delay), now: now, authorized: granted) : nil
                let saved = records.count < BananaReminderLedger.maxReminders * 2 && (plan.map { write(BananaReminderLedger.staged(records: records, plan: $0)) } ?? false)
                lock.unlock()
                guard saved, let plan else { finish(false); return }
                let content = UNMutableNotificationContent()
                content.title = "BananaGram"
                content.body = russian ? "Пора вернуться к отложенному ответу. Откройте Фокус." : "Time to revisit a saved reply. Open Focus Queue."
                // No sound override, category, userInfo, sensitive identifiers or notification attachments.
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: delay, repeats: false)
                center.add(UNNotificationRequest(identifier: plan.scheduled.identifier, content: content, trigger: trigger)) { error in
                    DispatchQueue.main.async {
                        lock.lock()
                        let current = activeAccounts.contains(accountId) && operations.isCurrent(operation, token) && read().contains { $0.id == plan.scheduled.id }
                        lock.unlock()
                        let eligible = error == nil && current && stillEligible()
                        lock.lock()
                        let commit = eligible && activeAccounts.contains(accountId) && operations.isCurrent(operation, token)
                            ? BananaReminderLedger.commitStaged(records: read(), id: plan.scheduled.id) : nil
                        let saved = commit.map { write($0.records) } ?? false
                        lock.unlock()
                        if saved, let commit {
                            cancelOS(commit.removed)
                        } else {
                            removeRecord(plan.scheduled)
                        }
                        finish(saved)
                        recoverInterruptedIfNeeded()
                    }
                }
              }
            }
        }
        center.getNotificationSettings { settings in
            DispatchQueue.main.async {
                guard isCurrent(operation, token), stillEligible() else { finish(false); return }
                switch settings.authorizationStatus {
                case .authorized, .provisional:
                    authorized(true)
                case .notDetermined:
                    center.requestAuthorization(options: [.alert]) { granted, _ in authorized(granted) }
                default:
                    authorized(false)
                }
            }
        }
    }
}

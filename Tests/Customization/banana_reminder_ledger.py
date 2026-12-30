"""Portable executable regression for the actual production reminder ledger."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
source = ROOT / "submodules/TelegramUIPreferences/Sources/BananaReminderLedger.swift"
fixture = r"""
import Foundation
let now = Date(timeIntervalSince1970: 1000)
func plan(_ r: [BananaReminderRecord], _ account: Int64 = 1, _ identity: String = "peer/thread/message", _ seconds: Double = 3600, _ authorized: Bool = true) -> BananaReminderPlan? {
    BananaReminderLedger.plan(records: r, accountId: account, accountPeerId: 101, bookmarkIdentity: identity, fireAt: now.addingTimeInterval(seconds), now: now, authorized: authorized)
}
precondition(plan([], 1, "private", 0) == nil)
precondition(plan([], 1, "private", -1) == nil)
precondition(plan([], 1, "private", 3600, false) == nil)
let first = plan([])!
let second = plan(first.records, 2)!
precondition(second.records.count == 2 && second.removed.isEmpty)
let replacement = plan(second.records)!
precondition(replacement.records.count == 2)
precondition(replacement.removed == [first.scheduled])
precondition(replacement.scheduled.id != first.scheduled.id)
precondition(!replacement.scheduled.identifier.contains("peer/thread/message"))
precondition(replacement.scheduled.identifier == BananaReminderLedger.identifierPrefix + replacement.scheduled.id.uuidString)
let cancelled = BananaReminderLedger.cancelBookmarkForAccount(records: replacement.records, accountId: 1, accountPeerId: 101, identity: "peer/thread/message")
precondition(cancelled.records == [second.scheduled])
precondition(cancelled.removed == [replacement.scheduled])
let stale = BananaReminderLedger.cancelRecord(records: replacement.records, id: first.scheduled.id)
precondition(stale.records == replacement.records && stale.removed.isEmpty)
let logout = BananaReminderLedger.cancelInactiveAccounts(records: replacement.records, activeAccountIds: [2])
precondition(logout.records == [second.scheduled] && logout.removed == [replacement.scheduled])
let done = BananaReminderLedger.cancelBookmark(records: replacement.records, accountPeerId: 101, identity: "peer/thread/message")
precondition(done.records.isEmpty && done.removed.count == 2)
var full: [BananaReminderRecord] = []
for i in 0..<BananaReminderLedger.maxReminders { full = plan(full, 1, "id-\(i)")!.records }
precondition(plan(full, 1, "overflow") == nil)
precondition(plan(full, 1, "id-0")?.records.count == BananaReminderLedger.maxReminders)

let stage = BananaReminderLedger.staged(records: second.records, plan: replacement)
precondition(stage.count == 3 && stage.contains(first.scheduled))
let failedStage = BananaReminderLedger.cancelRecord(records: stage, id: replacement.scheduled.id)
precondition(failedStage.records == second.records)
let successStage = BananaReminderLedger.commitStaged(records: stage, id: replacement.scheduled.id)!
precondition(successStage.records == replacement.records)
precondition(successStage.removed == [first.scheduled])
let interruptedBeforeAdd = BananaReminderLedger.recover(records: stage, availableIDs: [first.scheduled.identifier], busyKeys: [])
precondition(interruptedBeforeAdd.records == second.records)
let interruptedAfterAdd = BananaReminderLedger.recover(records: stage, availableIDs: [first.scheduled.identifier, replacement.scheduled.identifier], busyKeys: [])
precondition(interruptedAfterAdd.records == replacement.records)
let stillBusy = BananaReminderLedger.recover(records: stage, availableIDs: [], busyKeys: [replacement.scheduled.operationKey])
precondition(stillBusy.records == stage && stillBusy.removed.isEmpty)

let newerPlan = plan(stage)!
let twoStages = BananaReminderLedger.staged(records: stage, plan: newerPlan)
let olderOnly = BananaReminderLedger.recover(records: twoStages, availableIDs: [first.scheduled.identifier, replacement.scheduled.identifier], busyKeys: [])
precondition(olderOnly.records == second.records)
precondition(olderOnly.removed.count == 2)
let newestPresent = BananaReminderLedger.recover(records: twoStages, availableIDs: [first.scheduled.identifier, replacement.scheduled.identifier, newerPlan.scheduled.identifier], busyKeys: [])
precondition(newestPresent.records.contains(newerPlan.scheduled))
precondition(!newestPresent.records.contains(first.scheduled))
let committedStorage = BananaReminderStorage(records: stage).replacing(records: successStage.records, removing: successStage.removed)
precondition(committedStorage.cancellationIds == [first.scheduled.identifier])
let inFlight = committedStorage.confirmingAbsent(requested: committedStorage.cancellationIds, available: [], adding: [first.scheduled.identifier])
precondition(inFlight.cancellationIds == committedStorage.cancellationIds)
let stillPresent = committedStorage.confirmingAbsent(requested: committedStorage.cancellationIds, available: [first.scheduled.identifier], adding: [])
precondition(stillPresent.cancellationIds == committedStorage.cancellationIds)
let confirmed = committedStorage.confirmingAbsent(requested: committedStorage.cancellationIds, available: [], adding: [])
precondition(confirmed.cancellationIds.isEmpty && confirmed.records == successStage.records)
let roundTrip = try! JSONDecoder().decode(BananaReminderStorage.self, from: JSONEncoder().encode(committedStorage))
precondition(roundTrip.cancellationIds == committedStorage.cancellationIds && roundTrip.records == committedStorage.records)

let expiredNow = now.addingTimeInterval(3601)
let expired = BananaReminderLedger.retireExpired(records: full, now: expiredNow)
precondition(expired.records.count == 24 && expired.removed.isEmpty)
precondition(expired.records.allSatisfy { $0.retiredAt != nil && $0.pending != true })
precondition(BananaReminderLedger.scheduledDate(records: full, key: full[0].operationKey, now: now) == full[0].fireAt)
precondition(BananaReminderLedger.scheduledDate(records: full, key: full[0].operationKey, now: expiredNow) == nil)
precondition(BananaReminderLedger.scheduledDate(records: expired.records, key: full[0].operationKey, now: now) == nil)
let afterExpiry = BananaReminderLedger.plan(records: full, accountId: 1, accountPeerId: 101, bookmarkIdentity: "new", fireAt: expiredNow.addingTimeInterval(3600), now: expiredNow, authorized: true)!
precondition(afterExpiry.records.count == 25 && afterExpiry.records.filter { $0.retiredAt == nil }.count == 1)
precondition(BananaReminderLedger.plan(records: full, accountId: 1, accountPeerId: 101, bookmarkIdentity: "new", fireAt: now.addingTimeInterval(7200), now: now, authorized: true) == nil)
let pendingFull = full.map { $0.withPending(true) }
let pendingExpired = BananaReminderLedger.retireExpired(records: pendingFull, now: expiredNow)
precondition(pendingExpired.records == pendingFull && pendingExpired.removed.isEmpty)
precondition(BananaReminderLedger.scheduledDate(records: pendingFull, key: pendingFull[0].operationKey, now: now) == nil)
precondition(BananaReminderLedger.plan(records: pendingFull, accountId: 1, accountPeerId: 101, bookmarkIdentity: "new", fireAt: expiredNow.addingTimeInterval(3600), now: expiredNow, authorized: true) == nil)
let expiredLogout = BananaReminderLedger.cancelInactiveAccounts(records: expired.records, activeAccountIds: [])
precondition(expiredLogout.records.isEmpty && expiredLogout.removed.count == 24)
let available = Set([expired.records[0].identifier])
let allRetired = Set(expired.records.map { $0.identifier })
let graceRetained = BananaReminderLedger.pruneAbsentRetired(records: expired.records, snapshotIds: allRetired, availableIDs: [], addingIds: [], now: expiredNow)
precondition(graceRetained.records == expired.records)
let later = expiredNow.addingTimeInterval(BananaReminderLedger.retiredAbsenceGrace)
let snapshotOnly = Set(expired.records.dropLast().map { $0.identifier })
let pruned = BananaReminderLedger.pruneAbsentRetired(records: expired.records, snapshotIds: snapshotOnly, availableIDs: available, addingIds: [expired.records[1].identifier], now: later)
precondition(pruned.records == [expired.records[0], expired.records[1], expired.records.last!])
let aged = BananaReminderLedger.retireExpired(records: expired.records, now: expiredNow.addingTimeInterval(BananaReminderLedger.retiredRetention))
precondition(aged.records.isEmpty && aged.removed.count == 24)
let retiredStorage = BananaReminderStorage(records: expired.records)
let retiredRoundTrip = try! JSONDecoder().decode(BananaReminderStorage.self, from: JSONEncoder().encode(retiredStorage))
precondition(retiredRoundTrip.records == expired.records)
let oldFormat = try! JSONEncoder().encode(full)
precondition((try! JSONDecoder().decode([BananaReminderRecord].self, from: oldFormat)) == full)

var ops = BananaReminderOperations()
let key = BananaReminderOperationKey(accountId: 1, accountPeerId: 101, identity: "same")
let other = BananaReminderOperationKey(accountId: 2, accountPeerId: 101, identity: "same")
let a = ops.begin(key)!
let b = ops.begin(key)!
let c = ops.begin(other)!
precondition(!ops.isCurrent(key, a) && ops.isCurrent(key, b))
precondition(!ops.finish(key, a) && ops.isCurrent(key, b))
ops.cancel(key)
precondition(!ops.isCurrent(key, b) && ops.isCurrent(other, c))
let d = ops.begin(key)!
ops.retainActive([2])
precondition(!ops.isCurrent(key, d) && ops.isCurrent(other, c))
ops.cancelBookmark(accountPeerId: 101, identity: "same")
precondition(!ops.isCurrent(other, c))
print("Production reminder ledger permission, expiry, cap, opaque IDs, safe replacement, cancellation and account isolation passed.")
"""
with tempfile.TemporaryDirectory() as tmp:
    main = Path(tmp) / "main.swift"
    main.write_text(fixture)
    binary = Path(tmp) / "run"
    subprocess.run(["swiftc", str(source), str(main), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)

bridge = (ROOT / "submodules/TelegramUIPreferences/Sources/BananaBookmarkReminders.swift").read_text()
assert 'public static func retireExpired()' in bridge
assert 'consumeForUserTap(identifier: String)' in bridge and 'BananaReminderLedger.cancelRecord(records: records, id: record.id)' in bridge
assert 'retiredAtSnapshot' in bridge and 'addingAtSnapshot.union(addingIds)' in bridge
assert 'Open Focus Queue.' not in bridge and 'content.userInfo =' not in bridge
delegate = (ROOT / "submodules/TelegramUI/Sources/AppDelegate.swift").read_text()
assert 'BananaBookmarkReminders.retireExpired()' in delegate
assert 'self.enqueueBananaAppShortcut(.focusQueue, expectedAccountId: accountId)' in delegate
route = delegate.split('func enqueueBananaAppShortcut(', 1)[1].split('func handleShortcutItem', 1)[0]
assert route.count('authorized.context.account.id.int64 == expectedAccountId') >= 2
assert 'lock.isCurrentlyLocked' in route and 'UIApplication.shared.applicationState == .active' in route
menu = (ROOT / "submodules/SettingsUI/Sources/ForkMessageBookmarksController.swift").read_text()
assert 'BananaBookmarkReminders.scheduledDate(' in menu and 'DateFormatter.localizedString(from: scheduledDate' in menu
print("Expired cap retirement, retained delivery, scoped tap routing and actual scheduled date source contract passed.")

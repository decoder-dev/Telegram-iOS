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
print("Production reminder ledger permission, expiry, cap, opaque IDs, safe replacement, cancellation and account isolation passed.")
"""
with tempfile.TemporaryDirectory() as tmp:
    main = Path(tmp) / "main.swift"
    main.write_text(fixture)
    binary = Path(tmp) / "run"
    subprocess.run(["swiftc", str(source), str(main), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)

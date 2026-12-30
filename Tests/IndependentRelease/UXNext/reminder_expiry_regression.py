"""Independent frozen expiry contract on the production reminder ledger (no Apple delivery claim)."""
from pathlib import Path
import subprocess
import tempfile

ROOT=Path(__file__).resolve().parents[3]
model=(ROOT/"submodules/TelegramUIPreferences/Sources/BananaReminderLedger.swift").read_text()
cases="""
import Foundation
let base=Date(timeIntervalSince1970:1_800_000_000)
func plan(_ records:[BananaReminderRecord], id:Int, now:Date, account:Int64=100, allow:Bool=true)->BananaReminderPlan? {
    BananaReminderLedger.plan(records:records,accountId:account,accountPeerId:account+1000,bookmarkIdentity:"fixture-\\(id)",fireAt:now+3600,now:now,authorized:allow)
}
var full:[BananaReminderRecord]=[]
for i in 0..<24 { full=plan(full,id:i,now:base)!.records }
let after=base+3601
precondition(plan(full,id:24,now:base)==nil, "24 actual live reminders retain cap")
precondition(plan(full,id:0,now:base) != nil, "Valid replacement at capacity")
let next=plan(full,id:24,now:after,account:200)!
precondition(next.records.filter{$0.retiredAt == nil}.map{$0.id} == [next.scheduled.id])
precondition(Set(next.records.filter{$0.retiredAt != nil}.map{$0.id}) == Set(full.map{$0.id}))
precondition(next.records.filter{$0.retiredAt != nil}.allSatisfy{$0.pending != true})
precondition(BananaReminderLedger.scheduledDate(records:next.records,key:full[0].operationKey,now:base)==nil,
             "Clock reversal must not resurrect retired schedules")
precondition(BananaReminderLedger.scheduledDate(records:next.records,key:next.scheduled.operationKey,now:after)==next.scheduled.fireAt)
let pending=full[0].withPending(true)
let retirement=BananaReminderLedger.retireExpired(records:[pending]+Array(full.dropFirst()),now:after)
precondition(retirement.records[0] == pending, "Pending interruption survives expiry before reconciliation")
let oldJSON=try! JSONEncoder().encode(full)
// Old encoders omit optional retiredAt; ensure upgrade retains every live record.
let oldDictionaries=try! JSONSerialization.jsonObject(with:oldJSON) as! [[String:Any]]
precondition(oldDictionaries.allSatisfy{$0["retiredAt"]==nil})
let decoded=try! JSONDecoder().decode([BananaReminderRecord].self,from:oldJSON)
precondition(decoded == full)
let retired=next.records.filter{$0.retiredAt != nil}
let retiredIDs=Set(retired.map{$0.identifier})
let snapshot=Set(retired.dropLast().map{$0.identifier})
let absent=BananaReminderLedger.pruneAbsentRetired(records:next.records,snapshotIds:snapshot,
                 availableIDs:[retired[0].identifier],addingIds:[retired[1].identifier],now:after+BananaReminderLedger.retiredAbsenceGrace)
precondition(Set(absent.records.map{$0.id}) == Set([retired[0].id,retired[1].id,retired.last!.id,next.scheduled.id]),
             "Only retired IDs in that snapshot and neither present nor adding can be pruned")
let journal=BananaReminderStorage(records:next.records).replacing(records:absent.records,removing:absent.removed)
precondition(journal.cancellationIds == retiredIDs.subtracting([retired[0].identifier,retired[1].identifier,retired.last!.identifier]))
let restart=try! JSONDecoder().decode(BananaReminderStorage.self,from:JSONEncoder().encode(journal))
precondition(restart.records==journal.records && restart.cancellationIds==journal.cancellationIds)
print("24 expired free live capacity, pending recovery preserved, old Codable decodes, absence snapshot scoped and durable")
"""
with tempfile.TemporaryDirectory() as tmp:
    path=Path(tmp)/"main.swift"
    path.write_text(model+"\n"+cases)
    exe=path.with_name("reminder-expiry")
    subprocess.run(["swiftc","-warnings-as-errors",str(path),"-o",str(exe)],check=True)
    subprocess.run([str(exe)],check=True)

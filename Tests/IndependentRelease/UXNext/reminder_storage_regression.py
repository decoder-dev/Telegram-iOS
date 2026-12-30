"""Independent durable cancellation journal regression, exercising production Codable storage."""
from pathlib import Path
import subprocess
import tempfile

ROOT=Path(__file__).resolve().parents[3]
model=(ROOT/"submodules/TelegramUIPreferences/Sources/BananaReminderLedger.swift").read_text()
cases="""
import Foundation
let now=Date(timeIntervalSince1970:1_800_000_000)
func reminder(_ account:Int64,_ identity:String,_ delay:Double)->BananaReminderRecord {
    BananaReminderLedger.plan(records:[],accountId:account,accountPeerId:account+1000,bookmarkIdentity:identity,fireAt:now.addingTimeInterval(delay),now:now,authorized:true)!.scheduled
}
func restart(_ state:BananaReminderStorage)->BananaReminderStorage {
    let data=try! JSONEncoder().encode(state)
    return try! JSONDecoder().decode(BananaReminderStorage.self,from:data)
}
let old=reminder(1,"private-bookmark-1",3600)
let replacement=reminder(1,"private-bookmark-1",10800)
let secondAccount=reminder(2,"private-bookmark-2",3600)
let initial=BananaReminderStorage(records:[old,secondAccount])
// A killed process after persisting replacement, before removing the old OS request.
let interrupted=restart(initial.replacing(records:[replacement,secondAccount],removing:[old]))
precondition(interrupted.records.map{$0.id} == [replacement.id,secondAccount.id])
precondition(interrupted.cancellationIds == [old.identifier],"Lost old OS request after process death")
let unrelatedWrite=restart(interrupted.replacing(records:[replacement,secondAccount]))
precondition(unrelatedWrite.cancellationIds == [old.identifier],"Unrelated write lost cancellation intent")
// A killed process after persisting Done/delete before actual OS removal.
let cancelled=restart(unrelatedWrite.replacing(records:[secondAccount],removing:[replacement]))
precondition(cancelled.records.map{$0.id} == [secondAccount.id])
precondition(cancelled.cancellationIds == [old.identifier,replacement.identifier])
let requested=Set([old.identifier,replacement.identifier])
let stillPending=restart(cancelled.confirmingAbsent(requested:requested,available:[old.identifier],adding:[replacement.identifier]))
precondition(stillPending.cancellationIds == requested,"Visible or in-flight OS add cannot be confirmed absent")
let onlyOld=restart(stillPending.confirmingAbsent(requested:[replacement.identifier],available:[],adding:[]))
precondition(onlyOld.cancellationIds == [old.identifier],"Only requested, observed-absent cancellation may clear")
let finallyGone=restart(onlyOld.confirmingAbsent(requested:[old.identifier],available:[],adding:[]))
precondition(finallyGone.cancellationIds.isEmpty)
precondition(finallyGone.records.map{$0.id} == [secondAccount.id],"Reconciliation must not erase another account")
let tombstoneOnly=BananaReminderStorage().replacing(records:[],removing:[old])
let payload=String(data:try! JSONEncoder().encode(tombstoneOnly),encoding:.utf8)!
precondition(!payload.contains(old.bookmarkIdentity),"Cancellation journal must not contain private bookmark identity")
precondition(tombstoneOnly.cancellationIds == [old.identifier])
print("Durable cancellation journal survives replacement/deletion/restart; only confirmed absent requests clear")
"""
with tempfile.TemporaryDirectory() as tmp:
    path=Path(tmp)/"main.swift"
    path.write_text(model+"\n"+cases)
    exe=path.with_name("reminder-storage")
    subprocess.run(["swiftc","-warnings-as-errors",str(path),"-o",str(exe)],check=True)
    subprocess.run([str(exe)],check=True)

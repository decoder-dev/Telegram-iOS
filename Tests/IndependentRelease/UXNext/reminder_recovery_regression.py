"""Regression for interrupted replacement: never promote an older superseded request."""
from pathlib import Path
import subprocess
import tempfile

ROOT=Path(__file__).resolve().parents[3]
model=(ROOT/"submodules/TelegramUIPreferences/Sources/BananaReminderLedger.swift").read_text()
cases="""
import Foundation
let now=Date(timeIntervalSince1970:1_800_000_000)
let key=BananaReminderOperationKey(accountId:101,accountPeerId:1001,identity:"p:0:42")
func plan(_ records:[BananaReminderRecord], delay:Double)->BananaReminderPlan {
    BananaReminderLedger.plan(records:records,accountId:key.accountId,accountPeerId:key.accountPeerId,bookmarkIdentity:key.identity,fireAt:now.addingTimeInterval(delay),now:now,authorized:true)!
}
let committed=plan([],delay:3600).scheduled
let first=plan([committed],delay:10800)
let duringFirst=BananaReminderLedger.staged(records:[committed],plan:first)
let newest=plan(duringFirst,delay:86400)
let duringNewest=BananaReminderLedger.staged(records:duringFirst,plan:newest)
let newestAccepted=BananaReminderLedger.recover(records:duringNewest,availableIDs:Set([committed.identifier,first.scheduled.identifier,newest.scheduled.identifier]),busyKeys:[])
precondition(newestAccepted.records.map{$0.id}==[newest.scheduled.id] && newestAccepted.records[0].pending != true)
precondition(Set(newestAccepted.removed.map{$0.id})==Set([committed.id,first.scheduled.id]))
let newestFailed=BananaReminderLedger.recover(records:duringNewest,availableIDs:Set([committed.identifier,first.scheduled.identifier]),busyKeys:[])
precondition(newestFailed.records.map{$0.id}==[committed.id],
             "An interrupted superseded request must not resurrect after latest replacement fails")
precondition(Set(newestFailed.removed.map{$0.id})==Set([first.scheduled.id,newest.scheduled.id]))
let busy=BananaReminderLedger.recover(records:duringNewest,availableIDs:[],busyKeys:[key])
precondition(busy.records.map{$0.id} == duringNewest.map{$0.id} && busy.removed.isEmpty,
             "Startup recovery must never cancel an in-flight action")
print("Interrupted reminder replacement preserves last committed record and latest intent")
"""
with tempfile.TemporaryDirectory() as tmp:
    path=Path(tmp)/"main.swift"
    path.write_text(model+"\n"+cases)
    exe=path.with_name("reminder-recovery")
    subprocess.run(["swiftc","-warnings-as-errors",str(path),"-o",str(exe)],check=True)
    subprocess.run([str(exe)],check=True)

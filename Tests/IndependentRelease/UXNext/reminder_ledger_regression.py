"""Frozen deterministic Reminder ledger tests; no actual notifications or device permission."""
from pathlib import Path
import subprocess
import tempfile

ROOT=Path(__file__).resolve().parents[3]
model=(ROOT/"submodules/TelegramUIPreferences/Sources/BananaReminderLedger.swift").read_text()
cases="""
import Foundation
let now=Date(timeIntervalSince1970:1_800_000_000)
let key="peer:namespace:message:fixture-sensitive-name"
let samePeerAccount=101
let accountA: Int64=101
let accountB: Int64=202
let recordA2: Int64=303
let peerA: Int64=1_001
let peerB: Int64=2_002
func plan(_ records:[BananaReminderRecord], account:Int64, peer:Int64, key:String, at:Date, allowed:Bool=true) -> BananaReminderPlan? {
    return BananaReminderLedger.plan(records:records,accountId:account,accountPeerId:peer,
                                     bookmarkIdentity:key,fireAt:at,now:now,authorized:allowed)
}
precondition(BananaReminderLedger.maxReminders==24)
precondition(plan([],account:accountA,peer:peerA,key:key,at:now.addingTimeInterval(3600),allowed:false)==nil,
             "Permission denied must not create a schedule")
precondition(plan([],account:accountA,peer:peerA,key:key,at:now)==nil)
precondition(plan([],account:accountA,peer:peerA,key:key,at:now.addingTimeInterval(-1))==nil)
let first=plan([],account:accountA,peer:peerA,key:key,at:now.addingTimeInterval(3600))!
precondition(first.records.count==1 && first.removed.isEmpty)
let a=first.scheduled
precondition(first.records.first?.id==a.id)
precondition(a.accountId==accountA && a.accountPeerId==peerA && a.bookmarkIdentity==key)
precondition(a.fireAt==now.addingTimeInterval(3600))
precondition(a.identifier.hasPrefix(BananaReminderLedger.identifierPrefix))
precondition(a.identifier.lowercased().hasSuffix(a.id.uuidString.lowercased()), "Notification ID must use opaque UUID")
precondition(!a.identifier.contains(key) && !a.identifier.contains("fixture-sensitive-name"), "Notification ID leaked bookmark identity")
let bPlan=plan(first.records,account:accountB,peer:peerB,key:key,at:now.addingTimeInterval(10800))!
let b=bPlan.scheduled
precondition(b.id != a.id && bPlan.records.count==2 && bPlan.removed.isEmpty)
let samePeerOtherRecord=plan(bPlan.records,account:recordA2,peer:peerA,key:key,at:now.addingTimeInterval(3600))!
let a2=samePeerOtherRecord.scheduled
precondition(samePeerOtherRecord.records.count==3 && samePeerOtherRecord.removed.isEmpty)
let otherMessage=plan(samePeerOtherRecord.records,account:accountA,peer:peerA,key:"other",at:now.addingTimeInterval(86400))!
let c=otherMessage.scheduled
let replaced=plan(otherMessage.records,account:accountA,peer:peerA,key:key,at:now.addingTimeInterval(10800))!
precondition(replaced.records.count==4, "Replacement must not create a duplicate")
precondition(replaced.removed.map{$0.id}==[a.id], "Only replaced account record and bookmark can be canceled")
precondition(replaced.records.contains(where:{$0.id==b.id}) && replaced.records.contains(where:{$0.id==a2.id}) && replaced.records.contains(where:{$0.id==c.id}))
precondition(replaced.scheduled.fireAt==now.addingTimeInterval(10800))
precondition(plan(replaced.records,account:accountA,peer:peerA,key:key,at:now.addingTimeInterval(3600),allowed:false)==nil,
             "A denied change does not cancel previous schedule")

let manual=BananaReminderLedger.cancelRecord(records:replaced.records,id:replaced.scheduled.id)
precondition(manual.removed.map{$0.id}==[replaced.scheduled.id])
precondition(Set(manual.records.map{$0.id})==Set([b.id,a2.id,c.id]))
let done=BananaReminderLedger.cancelBookmark(records:replaced.records,accountPeerId:peerA,identity:key)
precondition(Set(done.removed.map{$0.id})==Set([replaced.scheduled.id,a2.id]), "Done removes same account-peer and message, not different peer/account")
precondition(Set(done.records.map{$0.id})==Set([b.id,c.id]))
let logout=BananaReminderLedger.cancelInactiveAccounts(records:replaced.records,activeAccountIds:Set([accountB,recordA2]))
precondition(Set(logout.removed.map{$0.id})==Set([replaced.scheduled.id,c.id]))
precondition(Set(logout.records.map{$0.id})==Set([b.id,a2.id]))
let repeated=BananaReminderLedger.cancelRecord(records:manual.records,id:replaced.scheduled.id)
precondition(repeated.removed.isEmpty && repeated.records.count==manual.records.count)

var full: [BananaReminderRecord]=[]
for i in 0..<24 {
    full=plan(full,account:accountA,peer:peerA,key:"fixture-\\(i)",at:now.addingTimeInterval(3600))!.records
}
precondition(full.count==24)
precondition(plan(full,account:accountA,peer:peerA,key:"new",at:now.addingTimeInterval(3600))==nil,"Capacity cannot silently evict")
let atCapacity=plan(full,account:accountA,peer:peerA,key:"fixture-0",at:now.addingTimeInterval(10800))!
precondition(atCapacity.records.count==24 && atCapacity.removed.count==1,"Replacing existing is valid at cap")
print("Reminder ledger: permission/expired, 24 cap, replacement, opaque IDs, record/peer scope, logout and idempotent cancel")
"""
with tempfile.TemporaryDirectory() as tmp:
    path=Path(tmp)/"main.swift"
    path.write_text(model+"\n"+cases)
    out=path.with_name("reminder-ledger")
    subprocess.run(["swiftc","-warnings-as-errors",str(path),"-o",str(out)],check=True)
    subprocess.run([str(out)],check=True)

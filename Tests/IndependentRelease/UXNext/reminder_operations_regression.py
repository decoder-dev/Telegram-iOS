"""Freeze actual async-operation ordering semantics (no notifications or timers)."""
from pathlib import Path
import subprocess
import tempfile

ROOT=Path(__file__).resolve().parents[3]
model=(ROOT/"submodules/TelegramUIPreferences/Sources/BananaReminderLedger.swift").read_text()
cases="""
import Foundation
var operations=BananaReminderOperations()
let a=BananaReminderOperationKey(accountId:101,accountPeerId:1001,identity:"p:0:42")
let b=BananaReminderOperationKey(accountId:202,accountPeerId:2002,identity:"p:0:42")
let samePeerOther=BananaReminderOperationKey(accountId:303,accountPeerId:1001,identity:"p:0:42")
let differentMessage=BananaReminderOperationKey(accountId:101,accountPeerId:1001,identity:"p:0:43")
let first=operations.begin(a)!
let second=operations.begin(a)!
precondition(first != second && !operations.isCurrent(a,first) && operations.isCurrent(a,second))
precondition(!operations.finish(a,first) && operations.isCurrent(a,second),
             "Late A completion cannot remove or overwrite newer B")
let other=operations.begin(b)!
let samePeer=operations.begin(samePeerOther)!
let otherMessage=operations.begin(differentMessage)!
operations.cancel(a)
precondition(!operations.isCurrent(a,second), "Cancel before permission/pending callback must prevent resurrection")
precondition(!operations.finish(a,second), "A canceled callback can't finish successfully")
precondition(operations.isCurrent(b,other) && operations.isCurrent(samePeerOther,samePeer))
let third=operations.begin(a)!
precondition(third != second && operations.isCurrent(a,third))
operations.cancelBookmark(accountPeerId:1001,identity:"p:0:42")
precondition(!operations.isCurrent(a,third) && !operations.isCurrent(samePeerOther,samePeer),
             "Done/delete cancels all records for same underlying account peer+bookmark")
precondition(operations.isCurrent(b,other) && operations.isCurrent(differentMessage,otherMessage))
operations.retainActive(Set([202]))
precondition(operations.isCurrent(b,other) && !operations.isCurrent(differentMessage,otherMessage))
precondition(operations.finish(b,other))
precondition(!operations.finish(b,other) && !operations.isCurrent(b,other))
var full=BananaReminderOperations()
var keys:[BananaReminderOperationKey]=[]
var tokens:[UUID]=[]
for n in 0..<24 {
    let key=BananaReminderOperationKey(accountId:101,accountPeerId:1001,identity:"fixture-\\(n)")
    keys.append(key); tokens.append(full.begin(key)!)
}
let overflow=BananaReminderOperationKey(accountId:101,accountPeerId:1001,identity:"overflow")
precondition(full.begin(overflow)==nil)
let newer=full.begin(keys[0])!
precondition(!full.isCurrent(keys[0],tokens[0]) && full.isCurrent(keys[0],newer))
precondition(full.finish(keys[1],tokens[1]))
let accepted=full.begin(overflow)!
precondition(full.isCurrent(overflow,accepted))
full.retainActive([])
precondition(!full.isCurrent(overflow,accepted) && !full.isCurrent(keys[0],newer))
print("Reminder operations: newest wins, pending cancellation, exact scope, logout, bounded active operations, no resurrection")
"""
with tempfile.TemporaryDirectory() as tmp:
    path=Path(tmp)/"main.swift"
    path.write_text(model+"\n"+cases)
    exe=path.with_name("operations")
    subprocess.run(["swiftc","-warnings-as-errors",str(path),"-o",str(exe)],check=True)
    subprocess.run([str(exe)],check=True)

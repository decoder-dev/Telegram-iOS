"""Frozen one-time contextual tip claim, independent account-scoped preferences."""
from pathlib import Path
import subprocess
import tempfile
import os

ROOT=Path(__file__).resolve().parents[3]
model=(ROOT/"submodules/TelegramUIPreferences/Sources/BananaContextualTip.swift").read_text()
cases="""
import Foundation
let suite="BananaGram-independent-tip-"+UUID().uuidString
let defaults=UserDefaults(suiteName:suite)!
let a:Int64=1001
let b:Int64=1002
func exercise(){
    defer { defaults.removePersistentDomain(forName:suite) }
    defaults.set("custom-theme",forKey:"independent.existing.theme")
    let tip=BananaContextualTip.focusQueue
    precondition(tip.claimPresentation(accountId:a,defaults:defaults), "First eligible open can show the tip")
    for _ in 0..<100 {
        precondition(!tip.claimPresentation(accountId:a,defaults:defaults), "Never spam a repeated tip")
    }
    precondition(tip.claimPresentation(accountId:b,defaults:defaults), "Other account has independent first visit")
    precondition(!tip.claimPresentation(accountId:b,defaults:defaults))
    let reopened=UserDefaults(suiteName:suite)!
    precondition(!tip.claimPresentation(accountId:a,defaults:reopened) && !tip.claimPresentation(accountId:b,defaults:reopened))
    precondition(reopened.string(forKey:"independent.existing.theme")=="custom-theme")
    let stored=reopened.persistentDomain(forName:suite) ?? [:]
    precondition(stored.count<=3,"Tip state grew with repeated visits instead of bounded per-account flags")
}
exercise()
print("Context tip: once per account, persistent dismissal, no preferences reset or growing visit history")
"""
with tempfile.TemporaryDirectory() as tmp:
    path=Path(tmp)/"main.swift"
    path.write_text(model+"\n"+cases)
    exe=path.with_name("tip")
    subprocess.run(["swiftc","-warnings-as-errors",str(path),"-o",str(exe)],check=True)
    subprocess.run([str(exe)],check=True,env=dict(os.environ,HOME=tmp,XDG_CONFIG_HOME=tmp))

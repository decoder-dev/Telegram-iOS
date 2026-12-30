"""Independent Simple Mode and quick templates production-model tests (isolated defaults)."""
from pathlib import Path
import subprocess
import tempfile
import os
import re

ROOT = Path(__file__).resolve().parents[3]

def declaration(text, regex):
    found = re.search(regex, text)
    if found is None: return None
    start = found.start()
    opening = text.index("{", found.end())
    depth, end = 1, opening+1
    while depth:
        depth += (text[end] == "{") - (text[end] == "}")
        end += 1
    return text[start:end]

# Exact identified files; compile genuine models with no UI/runtime stubs.
models = {}
for rel, types in (
    ("submodules/TelegramUIPreferences/Sources/BananaSimpleMode.swift", [("BananaSimpleMode","enum")]),
    ("submodules/TelegramUIPreferences/Sources/BananaQuickReplies.swift", [("BananaQuickReplyStore","enum"), ("BananaQuickReply","struct")]),
):
    content=(ROOT/rel).read_text()
    for typ, word in types:
        result=declaration(content, r"(?:public\s+|private\s+)?"+word+r"\s+"+typ+r"\b")
        if result: models[typ]=result
assert set(models)=={"BananaSimpleMode","BananaQuickReplyStore","BananaQuickReply"}, "Production model declarations not present"

tests = """
import Foundation
let domain = "BananaGram-independent-local-UX-" + UUID().uuidString
let defaults = UserDefaults(suiteName:domain)!
let a: Int64 = 1001
let b: Int64 = 1002
func checkSimpleMode() {
    let sentinels: [String: Any] = ["independent.font":22,"independent.theme":"halloween","independent.archiveLock":true]
    for (key,value) in sentinels { defaults.set(value,forKey:key) }
    precondition(!BananaSimpleMode.isEnabled(accountId:a,defaults:defaults))
    precondition(!BananaSimpleMode.isEnabled(accountId:b,defaults:defaults))
    BananaSimpleMode.setEnabled(true,accountId:a,defaults:defaults)
    precondition(BananaSimpleMode.isEnabled(accountId:a,defaults:defaults))
    precondition(!BananaSimpleMode.isEnabled(accountId:b,defaults:defaults))
    BananaSimpleMode.setEnabled(true,accountId:b,defaults:defaults)
    BananaSimpleMode.setEnabled(false,accountId:a,defaults:defaults)
    precondition(!BananaSimpleMode.isEnabled(accountId:a,defaults:defaults))
    precondition(BananaSimpleMode.isEnabled(accountId:b,defaults:defaults))
    precondition(defaults.integer(forKey:"independent.font")==22)
    precondition(defaults.string(forKey:"independent.theme")=="halloween")
    precondition(defaults.bool(forKey:"independent.archiveLock"))
    let essential: [Int32] = [1998,1540,3,1997,2,1995,1999,4,8,5,2380]
    for id in essential {
        precondition(BananaSimpleMode.includesHubItem(id,enabled:true), "Essential hub control hidden")
        precondition(BananaSimpleMode.includesHubItem(id,enabled:false))
    }
    precondition(BananaSimpleMode.includesHubItem(Int32.max,enabled:false), "Off must restore all controls")
    precondition(!BananaSimpleMode.includesHubItem(Int32.max,enabled:true), "Simplified hub must not expand unknown advanced control")
}
func checkTemplates() {
    precondition(BananaQuickReplyStore.templates(accountId:a,defaults:defaults).isEmpty)
    precondition(BananaQuickReplyStore.templates(accountId:b,defaults:defaults).isEmpty)
    precondition(BananaQuickReplyStore.add(text:"  \\n ",accountId:a,defaults:defaults)==nil)
    precondition(BananaQuickReplyStore.add(text:String(repeating:"x",count:10_000),accountId:a,defaults:defaults)==nil)
    precondition(BananaQuickReplyStore.add(text:String(repeating:"x",count:513),accountId:a,defaults:defaults)==nil)
    let text="I will reply later"
    let first=BananaQuickReplyStore.add(text:text,accountId:a,defaults:defaults)!
    let other=BananaQuickReplyStore.add(text:text,accountId:b,defaults:defaults)!
    precondition(first.text==text && other.text==text)
    precondition(BananaQuickReplyStore.templates(accountId:a,defaults:defaults).map{$0.id} == [first.id])
    precondition(BananaQuickReplyStore.templates(accountId:b,defaults:defaults).map{$0.id} == [other.id])
    let draft="keep this draft"
    let suffix=BananaQuickReplyStore.insertionSuffix(draft:draft,template:text)!
    precondition(suffix.hasSuffix(text) && (draft+suffix).hasPrefix(draft) && suffix.count>text.count,
                 "Insert should append separator and content, preserving exact prior draft")
    precondition(BananaQuickReplyStore.insertionSuffix(draft:"",template:text) == text)
    precondition(BananaQuickReplyStore.insertionSuffix(draft:draft,template:"   ") == nil)
    precondition(BananaQuickReplyStore.insertionSuffix(draft:String(repeating:"x",count:100_000),template:text)==nil)
    // Removing one account's immutable identity leaves the same text in the other.
    BananaQuickReplyStore.remove(id:first.id,accountId:a,defaults:defaults)
    precondition(BananaQuickReplyStore.templates(accountId:a,defaults:defaults).isEmpty)
    precondition(BananaQuickReplyStore.templates(accountId:b,defaults:defaults).map{$0.id} == [other.id])
    var accepted: [BananaQuickReply] = []
    for i in 0..<101 {
        let before=BananaQuickReplyStore.templates(accountId:a,defaults:defaults)
        if let new=BananaQuickReplyStore.add(text:"template \\(i)",accountId:a,defaults:defaults) {
            accepted.append(new)
        } else {
            precondition(BananaQuickReplyStore.templates(accountId:a,defaults:defaults).map{$0.id} == before.map{$0.id},
                         "Rejected add must not mutate existing templates")
        }
    }
    let remaining=BananaQuickReplyStore.templates(accountId:a,defaults:defaults)
    precondition(!remaining.isEmpty && remaining.count==24 && accepted.count==remaining.count,
                 "Capacity should be bounded; no silent eviction")
    precondition(Set(remaining.map{$0.id})==Set(accepted.map{$0.id}))
    precondition(BananaQuickReplyStore.templates(accountId:b,defaults:defaults).map{$0.id} == [other.id])
}
func exercise() {
    defer { defaults.removePersistentDomain(forName:domain) }
    checkSimpleMode()
    checkTemplates()
}
exercise()
print("Simple Mode reversible per-account, unrelated prefs intact; templates bounded, isolated, append-only")
"""
with tempfile.TemporaryDirectory() as tmp:
    path=Path(tmp)/"main.swift"
    path.write_text("import Foundation\n"+"\n".join(models.values())+"\n"+tests)
    exe=path.with_name("local-ux")
    subprocess.run(["swiftc","-warnings-as-errors",str(path),"-o",str(exe)],check=True)
    subprocess.run([str(exe)],check=True,env=dict(os.environ,HOME=tmp,XDG_CONFIG_HOME=tmp))

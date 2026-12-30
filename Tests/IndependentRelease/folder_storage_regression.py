"""Distinguish never-saved default from explicit All with real isolated preferences."""
from pathlib import Path
import subprocess
import tempfile
import os

ROOT = Path(__file__).resolve().parents[2]
path = ROOT / "submodules/TelegramUIPreferences/Sources/ForkExtrasSettings.swift"
source = path.read_text()
i = source.index("public enum ForkLastChatListFilter")
storage = source[i:source.index("\n}", i) + 2]
# Use the real production code and actual UserDefaults semantics, but redirect just
# its preferences backend to a unique disposable suite, never a user's preferences.
storage = storage.replace("UserDefaults.standard", "isolated")
cases = """
import Foundation
public enum EnginePeer {
    public struct Id {
        let value: Int64
        public func toInt64() -> Int64 { value }
    }
}
let domain = "BananaGramIndependentFolder-" + UUID().uuidString
let isolated = UserDefaults(suiteName: domain)!
"""
checks = """
func exercise() {
    defer { isolated.removePersistentDomain(forName: domain) }
    let a = EnginePeer.Id(value: 1001)
    let b = EnginePeer.Id(value: 1002)
    let c = EnginePeer.Id(value: 1003)
    let d = EnginePeer.Id(value: 1004)
    precondition(ForkLastChatListFilter.storedIdIfPresent(accountPeerId: a) == nil,
                 "Absent key is not an explicit All Chats preference")
    ForkLastChatListFilter.setStoredId(0, accountPeerId: a)
    precondition(ForkLastChatListFilter.storedIdIfPresent(accountPeerId: a) == 0,
                 "Explicit All Chats must be written even from absent key")
    precondition(ForkLastChatListFilter.storedIdIfPresent(accountPeerId: b) == nil,
                 "Different account must not receive A's folder preference")
    ForkLastChatListFilter.setStoredId(12, accountPeerId: b)
    precondition(ForkLastChatListFilter.storedIdIfPresent(accountPeerId: b) == 12)
    precondition(ForkLastChatListFilter.storedIdIfPresent(accountPeerId: a) == 0)
    isolated.set(0, forKey: "ForkExtras.lastChatListFilterId")
    precondition(ForkLastChatListFilter.storedIdIfPresent(accountPeerId: c) == 0,
                 "A legacy explicitly-saved All must migrate as a real value")
    precondition(ForkLastChatListFilter.storedIdIfPresent(accountPeerId: d) == nil,
                 "Legacy value is consumed once, not shared across accounts")
    isolated.set(9, forKey: "ForkExtras.lastChatListFilterId")
    precondition(ForkLastChatListFilter.storedIdIfPresent(accountPeerId: b) == 12,
                 "Existing scoped key must never be overwritten by legacy value")
    precondition(ForkLastChatListFilter.storedIdIfPresent(accountPeerId: d) == 9)
    precondition(isolated.object(forKey: "ForkExtras.lastChatListFilterId") == nil)
    precondition(ForkLastChatListFilter.storedIdIfPresent(accountPeerId: c) == 0)
}
exercise()
print("Absent vs explicit 0, account-scoped round-trip and one-shot migration passed")
"""
with tempfile.TemporaryDirectory() as tmp:
    main = Path(tmp) / "main.swift"
    main.write_text(cases + "\n" + storage + "\n" + checks)
    exe = main.with_name("preferences")
    subprocess.run(["swiftc", "-warnings-as-errors", str(main), "-o", str(exe)], check=True)
    env = dict(os.environ, HOME=tmp, XDG_CONFIG_HOME=tmp)
    subprocess.run([str(exe)], check=True, env=env)

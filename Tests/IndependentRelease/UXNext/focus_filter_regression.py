"""Truth table and finite bounds for the production metadata-only Focus Queue predicates."""
from pathlib import Path
import subprocess
import tempfile

ROOT=Path(__file__).resolve().parents[3]
model=(ROOT/"submodules/TelegramUIPreferences/Sources/BananaFocusFilter.swift").read_text()
cases="""
import Foundation
precondition(BananaFocusFilter.maxSourceChats == 100, "Source scan must remain bounded")
precondition(BananaFocusFilter.maxVisibleChats == 50, "Visible queue must remain bounded")
precondition(Set(BananaFocusFilter.allCases.map{$0.rawValue}) == Set(["important","unread","mentions","drafts"]))
for n in 0..<32 {
    let unread = n & 1 != 0
    let mentions = n & 2 != 0
    let draft = n & 4 != 0
    let muted = n & 8 != 0
    let protected = n & 16 != 0
    let data=BananaFocusMetadata(unread:unread,mentions:mentions,draft:draft,muted:muted,protected:protected)
    let permitted = !protected
    precondition(BananaFocusFilter.important.matches(data) == (permitted && ((unread && !muted) || mentions || draft)),
                 "Important should include unmuted unread, mention OR draft, never protected")
    precondition(BananaFocusFilter.unread.matches(data) == (permitted && unread))
    precondition(BananaFocusFilter.mentions.matches(data) == (permitted && mentions))
    precondition(BananaFocusFilter.drafts.matches(data) == (permitted && draft))
}
print("Focus Queue: all 32 metadata combinations, independent filters, protected fail-closed, 100/50 finite caps")
"""
with tempfile.TemporaryDirectory() as tmp:
    path=Path(tmp)/"main.swift"
    path.write_text(model+"\n"+cases)
    out=path.with_name("focus-filter")
    subprocess.run(["swiftc","-warnings-as-errors",str(path),"-o",str(out)],check=True)
    subprocess.run([str(out)],check=True)

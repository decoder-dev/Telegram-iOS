"""Exercise the production bookmark model, local token search and independent filter facets."""
from pathlib import Path
import tempfile
import subprocess

ROOT = Path(__file__).resolve().parents[2]
source = (ROOT / "submodules/TelegramUIPreferences/Sources/ForkLocalChatData.swift").read_text()
model = source[source.index("public struct ForkMessageBookmark:"):source.index("public enum ForkMessageBookmarks")]
fixture = r"""
let a = ForkMessageBookmark(peerId: 1, threadId: 42, messageNamespace: 0, messageId: 8, chatTitle: "Work Group", snippet: "Read the report", tags: ["planning", "work"], messageDate: 0, createdAt: 0)
var later = a
later.readingState = .later
var done = a
done.readingState = .done
precondition(later.matches(query: "GROUP REPORT", tag: "planning", readingState: .later))
precondition(later.matches(query: "  group  report  ", tag: "planning", readingState: .later))
precondition(!later.matches(query: "group report", tag: "home", readingState: .later))
precondition(!later.matches(query: "group report", tag: "planning", readingState: .done))
precondition(!later.matches(query: "nonexistent", tag: nil, readingState: nil))
precondition(done.matches(query: "planning", tag: nil, readingState: .done))
precondition(a.matches(query: "", tag: nil, readingState: nil))
let revived = try JSONDecoder().decode(ForkMessageBookmark.self, from: JSONEncoder().encode(later))
precondition(revived == later && revived.threadId == 42 && revived.identity == a.identity)
print("Bookmark text + tag + status independent facets, thread identity and persistence passed.")
"""
with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp) / "main.swift"
    path.write_text("import Foundation\n" + model + fixture)
    out = Path(tmp) / "test"
    subprocess.run(["swiftc", str(path), "-o", str(out)], check=True)
    subprocess.run([str(out)], check=True)

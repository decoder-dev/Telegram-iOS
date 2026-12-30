"""Portable observable transitions from the next UX packet; no network or UIKit."""
from pathlib import Path
import subprocess
import tempfile
ROOT = Path(__file__).resolve().parents[2]
src = ROOT / "submodules/TelegramUIPreferences/Sources"
local = (src / "ForkLocalChatData.swift").read_text()
model = local[local.index("public struct ForkMessageBookmark:"):local.index("public enum ForkMessageBookmarks")]
fixture = r"""
let saved = ForkMessageBookmark(peerId: 1, threadId: 42, messageNamespace: 0, messageId: 8, chatTitle: "Team", snippet: "Reply", tags: ["work"], messageDate: 1, createdAt: 3)
let later = bananaBookmarkMarkForLater([], bookmark: saved)
precondition(later.count == 1 && later[0].readingState == .later && later[0].threadId == 42)
var stale = saved
stale.tags = []
stale.createdAt = 99
let updated = bananaBookmarkMarkForLater(later, bookmark: stale)
precondition(updated == later)
var done = later[0]
done.readingState = .done
precondition(bananaBookmarkMarkForLater([done], bookmark: stale) == later)
precondition(BananaUXSearchAliases.terms(settingId: 1827).contains("reply later"))
precondition(BananaUXSearchAliases.terms(settingId: 2381).contains("нагрев"))
precondition(BananaUXSearchAliases.terms(settingId: -1).isEmpty)
print("One-step Reply Later preserves bookmark identity/tags and existing timestamp; semantic Settings aliases pass.")
"""
with tempfile.TemporaryDirectory() as td:
    directory = Path(td)
    main = directory / "main.swift"
    main.write_text("import Foundation\n" + model + fixture)
    out = directory / "check"
    subprocess.run(["swiftc", str(src / "BananaUXSearchAliases.swift"), str(main), "-o", str(out)], check=True)
    subprocess.run([str(out)], check=True)

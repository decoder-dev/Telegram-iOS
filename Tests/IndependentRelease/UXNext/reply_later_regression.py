"""Production Reply Later mutation and real per-account list storage, isolated defaults."""
from pathlib import Path
import subprocess
import tempfile
import os

ROOT = Path(__file__).resolve().parents[3]
src = (ROOT / "submodules/TelegramUIPreferences/Sources/ForkLocalChatData.swift").read_text()
# Keep the model and actual store facade. The unrelated account preference types are not needed.
begin = src.index("public struct ForkMessageBookmark:")
end = src.index("/// Preferred slot after Gallery", begin)
production = src[begin:end]
if "func bananaBookmarkMarkForLater(" not in production and "func bananaBookmarkMarkForLater(" in src:
    i = src.index("func bananaBookmarkMarkForLater(")
    j = src.index("\n}", i) + 2
    production += "\n" + src[i:j]
store = (ROOT / "submodules/TelegramCore/Sources/Arena/BananaAccountListStore.swift").read_text()
store = store.replace("import Postbox", "").replace("UserDefaults.standard", "isolated")
harness = """
import Foundation
public struct PeerId: Hashable {
    public let id: Int64
    public init(_ id: Int64) { self.id = id }
    public func toInt64() -> Int64 { id }
}
public enum EnginePeer { public typealias Id = PeerId }
let domain = "BananaGram-Independent-ReplyLater-" + UUID().uuidString
let isolated = UserDefaults(suiteName: domain)!
/// Test seam for OS bridge. Record production facade cancellation handoff,
/// without scheduling or touching real UserNotifications on Linux.
enum BananaBookmarkReminders {
    static var cancellations: [(Int64,String)] = []
    static func cancelBookmark(accountPeerId: Int64, identity: String) {
        cancellations.append((accountPeerId,identity))
    }
}
"""
cases = """
func exercise() {
    defer { isolated.removePersistentDomain(forName: domain) }
    let a = PeerId(1001), b = PeerId(1002)
    let peer = Int64(Int32.max) + 24
    // Two namespaces / messages distinguish independent bookmarks in account A.
    let old = ForkMessageBookmark(peerId: peer, threadId: 901, messageNamespace: 0, messageId: 9,
                                  chatTitle: "Original title", snippet: "Existing snippet", tags: ["blue", "work"],
                                  messageDate: 1, createdAt: 2)
    let other = ForkMessageBookmark(peerId: peer, threadId: 902, messageNamespace: 0, messageId: 10,
                                   chatTitle: "Other topic", snippet: "Do not modify", tags: ["other"],
                                   messageDate: 3, createdAt: 4)
    // Stale menu may carry an empty/new snapshot. Mark Later must not destroy stored metadata.
    let supplied = ForkMessageBookmark(peerId: peer, threadId: nil, messageNamespace: 0, messageId: 9,
                                       chatTitle: "Newer menu title", snippet: "Newer menu text", tags: [],
                                       messageDate: 80, createdAt: 99)
    var done = old; done.readingState = .done
    var later = old; later.readingState = .later
    let output = bananaBookmarkMarkForLater([done, other], bookmark: supplied)
    precondition(output.count == 2)
    precondition(output.filter { $0.identity == old.identity } == [later],
                 "Reply Later must preserve stored thread, dates, title, snippet and tags")
    precondition(output.filter { $0.identity == other.identity } == [other])
    let replay = bananaBookmarkMarkForLater(output, bookmark: supplied)
    precondition(replay.filter { $0.identity == old.identity } == [later] && replay.count == 2,
                 "Repeated explicit Reply Later must not create a duplicate")
    let created = bananaBookmarkMarkForLater([other], bookmark: old)
    precondition(created.count == 2 && created.contains(later),
                 "An explicit mark on an unbookmarked message creates exactly one later item")

    // Exercise the actual facade and production keyed-on-account storage, not just the helper.
    ForkMessageBookmarks.upsert(accountPeerId: a, old)
    ForkMessageBookmarks.upsert(accountPeerId: a, other)
    ForkMessageBookmarks.setReadingState(accountPeerId: a, identity: old.identity, state: .done)
    ForkMessageBookmarks.upsert(accountPeerId: b, supplied)
    let untouchedB = ForkMessageBookmarks.all(accountPeerId: b)
    let countBeforeMark = BananaBookmarkReminders.cancellations.count
    ForkMessageBookmarks.markForLater(accountPeerId: a, supplied)
    precondition(BananaBookmarkReminders.cancellations.count == countBeforeMark,
                 "Mark Later alone does not cancel or imply a reminder action")
    precondition(ForkMessageBookmarks.all(accountPeerId: a).contains(later))
    precondition(ForkMessageBookmarks.all(accountPeerId: a).contains(other))
    precondition(ForkMessageBookmarks.all(accountPeerId: a).count == 2)
    precondition(ForkMessageBookmarks.all(accountPeerId: b) == untouchedB)
    // Stored JSON must reflect the actual mutation without touching B.
    let rawA = isolated.data(forKey: "ForkExtras.messageBookmarks.1001")!
    let rawB = isolated.data(forKey: "ForkExtras.messageBookmarks.1002")!
    let decodedA = try! JSONDecoder().decode([ForkMessageBookmark].self, from: rawA)
    let decodedB = try! JSONDecoder().decode([ForkMessageBookmark].self, from: rawB)
    precondition(decodedA.contains(later) && decodedB == untouchedB)
    ForkMessageBookmarks.remove(accountPeerId: a, identity: old.identity)
    precondition(BananaBookmarkReminders.cancellations.last?.0 == a.toInt64()
                 && BananaBookmarkReminders.cancellations.last?.1 == old.identity,
                 "Deleting bookmark must hand off precise cancellation to the OS bridge")
    precondition(ForkMessageBookmarks.all(accountPeerId: a) == [other])
    precondition(ForkMessageBookmarks.all(accountPeerId: b) == untouchedB)
}
exercise()
print("Explicit Reply Later: idempotent, non-destructive metadata, per-account actual JSON, exact scoped removal")
"""
with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp) / "main.swift"
    path.write_text(harness + "\n" + store + "\n" + production + "\n" + cases)
    out = path.with_name("check-reply-later")
    subprocess.run(["swiftc", "-warnings-as-errors", str(path), "-o", str(out)], check=True)
    subprocess.run([str(out)], check=True, env=dict(os.environ, HOME=tmp, XDG_CONFIG_HOME=tmp))

"""Execute the actual production bookmark route resolver with a typed minimal host harness.

This pins semantic results, not the spelling of the implementation. Apple UI navigation is
separately verified with the real ordinary-channel bookmark-jump Simulator scenario.
"""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
controller = (root / "submodules/SettingsUI/Sources/ForkMessageBookmarksController.swift").read_text()
start = controller.index("private func bookmarkNavigateLocation(")
end = controller.index("\n}", start) + 2
resolver = controller[start:end]
fixture = """
import Foundation

struct Channel {
    var isForum: Bool
    var isMonoForum: Bool
    var isForumOrMonoForum: Bool { isForum || isMonoForum }
}
enum EnginePeer {
    case channel(Channel, Int64)
    case user(Int64)
    var id: Int64 {
        switch self { case let .channel(_, value), let .user(value): return value }
    }
}
struct ChatReplyThreadMessage {
    enum Anchor { case automatic }
    let peerId: Int64
    let threadId: Int64
    let channelMessageId: Int64?
    let isChannelPost: Bool
    let isForumPost: Bool
    let isMonoforumPost: Bool
    let maxMessage: Int64?
    let maxReadIncomingMessageId: Int64?
    let maxReadOutgoingMessageId: Int64?
    let unreadCount: Int
    let initialFilledHoles: IndexSet
    let initialAnchor: Anchor
    let isNotAvailable: Bool
}
struct NavigateToChatControllerParams {
    enum Location { case peer(EnginePeer); case replyThread(ChatReplyThreadMessage) }
}
"""
# Mirror the original enum's associated value shape (.channel(channel)), without depending on
# UIKit or network. Put the peer identity into the Channel itself, not a second associated value.
fixture = fixture.replace("    var isForum: Bool", "    var peerId: Int64\n    var isForum: Bool")
fixture = fixture.replace("case channel(Channel, Int64)", "case channel(Channel)")
fixture = fixture.replace("case let .channel(_, value), let .user(value): return value", "case let .channel(value): return value.peerId; case let .user(value): return value")
cases = """
func requireThread(peer: EnginePeer, id: Int64, mono: Bool) {
    guard case let .replyThread(thread) = bookmarkNavigateLocation(peer: peer, threadId: id) else {
        fatalError("Bookmark lost its topic")
    }
    precondition(thread.peerId == peer.id)
    precondition(thread.threadId == id, "Thread id truncated or replaced")
    precondition(thread.isForumPost && !thread.isChannelPost)
    precondition(thread.isMonoforumPost == mono, "Monoforum flag must match the destination")
}
func requirePeer(_ peer: EnginePeer, id: Int64?) {
    guard case let .peer(actual) = bookmarkNavigateLocation(peer: peer, threadId: id) else {
        fatalError("A bare/non-forum peer acquired a fabricated topic")
    }
    precondition(actual.id == peer.id)
}
let forum = EnginePeer.channel(Channel(peerId: 11, isForum: true, isMonoForum: false))
let mono = EnginePeer.channel(Channel(peerId: 12, isForum: false, isMonoForum: true))
let broadcast = EnginePeer.channel(Channel(peerId: 13, isForum: false, isMonoForum: false))
requireThread(peer: forum, id: 42, mono: false)
requireThread(peer: mono, id: Int64(Int32.max) + 1024, mono: true)
requirePeer(forum, id: nil)
requirePeer(mono, id: nil)
requirePeer(broadcast, id: 42)
requirePeer(.user(14), id: 42)
print("Bookmark route: both forum types, full-width thread IDs and bare destinations passed")
"""
with tempfile.TemporaryDirectory() as tmp:
    main = Path(tmp) / "main.swift"
    main.write_text(fixture + "\n" + resolver + "\n" + cases)
    exe = main.with_name("bookmark_route")
    subprocess.run(["swiftc", str(main), "-warnings-as-errors", "-o", str(exe)], check=True)
    subprocess.run([str(exe)], check=True)

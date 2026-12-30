"""Portable behavior of source-model changes from recent public fork findings."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
def block(path, marker):
    src = (ROOT / path).read_text()
    start = src.index(marker)
    opening = src.index("{", start)
    depth, end = 1, opening + 1
    while depth:
        depth += (src[end] == "{") - (src[end] == "}")
        end += 1
    return src[start:end]

folders_source = "submodules/TelegramUI/Components/ChatList/ChatListV2Model/Sources/ChatListV2Folders.swift"
folder_model = (ROOT / folders_source).read_text().split("/// The pages that exist:")[0].replace("import CoreGraphics", "")
dedup = block("submodules/TelegramCore/Sources/TelegramEngine/Peers/RecentPeers.swift", "private func uniqueRankedRecentBots")
base = "submodules/TelegramUI/Components/PeerInfo/"
members = block(base + "PeerInfoPanes/Sources/Panes/PeerInfoMembersPane.swift", "public func updateIslandMaskColor")
groups = block(base + "PeerInfoPanes/Sources/Panes/PeerInfoGroupsInCommonPaneNode.swift", "public func updateIslandMaskColor")
media = block(base + "PeerInfoVisualMediaPaneNode/Sources/PeerInfoVisualMediaPaneNode.swift", "public func updateIslandMaskColor")
fixture = r"""
struct UIColor: Equatable { var id: Int }
final class MaskView { var current = UIColor(id: 0); var isHidden = false }
struct ThemeList { let blocksBackgroundColor = UIColor(id: 9) }
struct Theme { let list = ThemeList() }
struct Data { let theme = Theme() }
struct Params { let presentationData = Data() }
struct ContainedViewLayoutTransition {
    func updateTintColor(view: MaskView, color: UIColor) { view.current = color }
}
func peerInfoApplyPageTint(view: MaskView, color: UIColor, transition: ContainedViewLayoutTransition) { view.current = color }
class MemberPane {
    var islandMaskColor: UIColor?; let listMaskView = MaskView()
    var currentParams: Params? = Params()
    var animatesThemeChanges = true
    var appliedBlocksBackgroundColor: UIColor? = UIColor(id: 9)
    MEMBERS
}
class GroupPane {
    var islandMaskColor: UIColor?; let listMaskView = MaskView()
    var currentParams: Params? = Params()
    var animatesThemeChanges = true
    GROUPS
}
class MediaPane {
    var islandMaskColor: UIColor?; let listMaskView = MaskView()
    var currentParams: Params? = Params()
    var followsLayoutPresentationData = true
    MEDIA
}

let raw: [ChatListV2FolderId] = [.filter(9), .all, .filter(12)]
let free = chatListV2FolderOrder(items: raw, isPremium: false)
let paid = chatListV2FolderOrder(items: raw, isPremium: true)
precondition(chatListV2InitialFolder(order: free, remembered: nil, canOpenRemembered: false) == .all)
precondition(chatListV2InitialFolder(order: paid, remembered: nil, canOpenRemembered: false) == .filter(9))
precondition(chatListV2InitialFolder(order: free, remembered: .filter(12), canOpenRemembered: true) == .filter(12))
precondition(chatListV2InitialFolder(order: free, remembered: .filter(12), canOpenRemembered: false) == .all)
precondition(chatListV2InitialFolder(order: free, remembered: .filter(33), canOpenRemembered: true) == .all)
precondition(chatListV2ResolvedFolderSelection(selected: .filter(9), previousOrder: paid, order: free, first: .all) == .filter(9))

let ranked = uniqueRankedRecentBots([(11, 2.0), (12, 9.0), (11, 10.0), (13, 9.0), (12, 1.0)])
precondition(ranked.map { $0.0 } == [11, 12, 13] && ranked.map { $0.1 } == [10.0, 9.0, 9.0])
let empty: [(Int, Double)] = uniqueRankedRecentBots([])
precondition(empty.isEmpty)
let transition = ContainedViewLayoutTransition()
let m = MemberPane(), g = GroupPane(), media = MediaPane()
for tint in [UIColor(id: 1), UIColor(id: 2)] {
    m.updateIslandMaskColor(tint, transition: transition)
    g.updateIslandMaskColor(tint, transition: transition)
    media.updateIslandMaskColor(tint, transition: transition)
    precondition(m.listMaskView.current == tint && g.listMaskView.current == tint && media.listMaskView.current == tint)
}
m.updateIslandMaskColor(nil, transition: transition)
g.updateIslandMaskColor(nil, transition: transition)
media.updateIslandMaskColor(nil, transition: transition)
// A nil color must not flash the old theme while a new theme/layout is pending.
precondition(m.listMaskView.current.id == 2 && g.listMaskView.current.id == 2 && media.listMaskView.current.id == 2)
media.listMaskView.isHidden = true
media.updateIslandMaskColor(UIColor(id: 3), transition: transition)
precondition(media.listMaskView.current.id == 2 && media.islandMaskColor?.id == 3)
print("Folder default/restore and bot dedup passed; pane mask updates passed geometry-free transition fixture.")
"""
fixture = fixture.replace("MEMBERS", members).replace("GROUPS", groups).replace("MEDIA", media)
with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp) / "main.swift"
    path.write_text(folder_model + "\n" + dedup + "\n" + fixture)
    binary = Path(tmp) / "check"
    subprocess.run(["swiftc", str(path), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)

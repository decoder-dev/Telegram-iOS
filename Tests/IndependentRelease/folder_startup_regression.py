"""Execute actual folder selection/order helpers with independently frozen requirements."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
source = (ROOT / "submodules/TelegramUI/Components/ChatList/ChatListV2Model/Sources/ChatListV2Folders.swift").read_text()
start = source.index("public enum ChatListV2FolderId")
end = source.index("/// The pages that exist", start)
model = source[start:end]
marker = "public func chatListV2InitialFolder("
if marker not in model and marker in source:
    i = source.index(marker)
    model += "\n" + source[i:source.index("\n}", i) + 2]
cases = """
let raw: [ChatListV2FolderId] = [.filter(9), .all, .filter(12)]
let free = chatListV2FolderOrder(items: raw, isPremium: false)
let premium = chatListV2FolderOrder(items: raw, isPremium: true)
let unknown = chatListV2FolderOrder(items: raw, isPremium: nil)
precondition(free == [.all, .filter(9), .filter(12)])
precondition(premium == [.filter(9), .all, .filter(12)])
precondition(unknown == premium)
precondition(chatListV2InitialFolder(order: free, remembered: nil, canOpenRemembered: false) == .all,
             "Known free account opens resolved first, not raw server first")
precondition(chatListV2InitialFolder(order: premium, remembered: nil, canOpenRemembered: false) == .filter(9))
precondition(chatListV2InitialFolder(order: free, remembered: .filter(12), canOpenRemembered: true) == .filter(12))
precondition(chatListV2InitialFolder(order: free, remembered: .filter(12), canOpenRemembered: false) == .all,
             "Disabled opt-in or locked/hidden target must use default")
precondition(chatListV2InitialFolder(order: free, remembered: .filter(99), canOpenRemembered: true) == .all,
             "Missing saved folder never resurrected")
precondition(chatListV2InitialFolder(order: premium, remembered: .all, canOpenRemembered: true) == .all)
precondition(chatListV2InitialFolder(order: [], remembered: .filter(12), canOpenRemembered: false) == .all)
let reordered: [ChatListV2FolderId] = [.all, .filter(12), .filter(9)]
let startup = chatListV2InitialFolder(order: reordered, remembered: .filter(12), canOpenRemembered: true)
precondition(chatListV2ResolvedFolderSelection(selected: .filter(9), previousOrder: free, order: reordered, first: startup) == .filter(9),
             "Explicit live selection wins over obsolete startup preference")
precondition(chatListV2ResolvedFolderSelection(selected: .filter(12), previousOrder: free, order: [.all,.filter(9)], first: .all) == .filter(9),
             "Deleted folder falls back to nearest surviving neighbor")
print("Resolved folder order, startup opt-in/eligibility/missing, explicit selection and safe fallback passed")
"""
with tempfile.TemporaryDirectory() as tmp:
    main = Path(tmp) / "main.swift"
    main.write_text("import Foundation\n" + model + "\n" + cases)
    out = main.with_name("folder-start")
    subprocess.run(["swiftc", "-warnings-as-errors", str(main), "-o", str(out)], check=True)
    subprocess.run([str(out)], check=True)

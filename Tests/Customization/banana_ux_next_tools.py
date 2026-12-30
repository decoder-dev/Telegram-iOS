"""Exercise the actual bounded local models behind the next UX surfaces."""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
src = ROOT / "submodules/TelegramUIPreferences/Sources"
fixture = r"""
import Foundation
let suite = "banana-ux-test-" + UUID().uuidString
let defaults = UserDefaults(suiteName: suite)!
defer { defaults.removePersistentDomain(forName: suite) }
precondition(BananaContextualTip.focusQueue.shouldPresent(accountId: 3, defaults: defaults))
precondition(BananaContextualTip.focusQueue.shouldPresent(accountId: 3, defaults: defaults))
BananaContextualTip.focusQueue.dismiss(accountId: 3, defaults: defaults)
precondition(!BananaContextualTip.focusQueue.shouldPresent(accountId: 3, defaults: defaults))
precondition(BananaContextualTip.focusQueue.shouldPresent(accountId: 4, defaults: defaults))
precondition(BananaContextualTip.focusQueue.claimPresentation(accountId: 1, defaults: defaults))
precondition(!BananaContextualTip.focusQueue.claimPresentation(accountId: 1, defaults: defaults))
precondition(BananaContextualTip.focusQueue.claimPresentation(accountId: 2, defaults: defaults))
precondition(!BananaSimpleMode.isEnabled(accountId: 1, defaults: defaults))
defaults.set("keep", forKey: "unrelated")
BananaSimpleMode.setEnabled(true, accountId: 1, defaults: defaults)
precondition(BananaSimpleMode.isEnabled(accountId: 1, defaults: defaults))
precondition(!BananaSimpleMode.isEnabled(accountId: 2, defaults: defaults))
precondition(BananaSimpleMode.includesHubItem(2701, enabled: true))
precondition(BananaSimpleMode.includesHubItem(1995, enabled: true))
precondition(BananaSimpleMode.includesHubItem(2702, enabled: true))
precondition(!BananaSimpleMode.includesHubItem(7, enabled: true))
precondition(BananaSimpleMode.includesHubItem(7, enabled: false))
BananaSimpleMode.setEnabled(false, accountId: 1, defaults: defaults)
precondition(defaults.string(forKey: "unrelated") == "keep")

let samePrefix = String(repeating: "a", count: 100)
let longA = samePrefix + " first tail"
let longB = samePrefix + " second tail"
precondition(BananaQuickReplyStore.previewTitle(text: longA, index: 0) != BananaQuickReplyStore.previewTitle(text: longB, index: 1))
precondition(BananaQuickReplyStore.previewTitle(text: longA, index: 0).contains("first tail"))
precondition(BananaQuickReplyStore.previewTitle(text: longB, index: 1).contains("second tail"))
precondition(BananaQuickReplyStore.fullAccessibilityTitle(text: longA, index: 0) == "1. " + longA)
precondition(BananaQuickReplyStore.requiresPreview(longA))
precondition(!BananaQuickReplyStore.requiresPreview("short"))
for multiline in ["A\nB", "A\rB", "A\u{2028}B", "A\u{2029}B", "A\tB"] {
    precondition(BananaQuickReplyStore.requiresPreview(multiline))
    precondition(BananaQuickReplyStore.previewTitle(text: multiline, index: 0) != BananaQuickReplyStore.previewTitle(text: "A B", index: 0))
    precondition(BananaQuickReplyStore.fullAccessibilityTitle(text: multiline, index: 0) == "1. " + multiline)
}

precondition(BananaQuickReplyStore.add(text: "   ", accountId: 1, defaults: defaults) == nil)
let first = BananaQuickReplyStore.add(text: " Hello ", accountId: 1, defaults: defaults)!
precondition(first.text == "Hello")
precondition(BananaQuickReplyStore.add(text: "Hello", accountId: 1, defaults: defaults) == first)
precondition(BananaQuickReplyStore.templates(accountId: 2, defaults: defaults).isEmpty)
precondition(BananaQuickReplyStore.add(text: String(repeating:"x", count: 10_000), accountId: 1, defaults: defaults) == nil)
for i in 1..<BananaQuickReplyStore.maxCount {
    precondition(BananaQuickReplyStore.add(text: "Template \(i)", accountId: 1, defaults: defaults) != nil)
}
precondition(BananaQuickReplyStore.add(text: "excess", accountId: 1, defaults: defaults) == nil)
BananaQuickReplyStore.remove(id: first.id, accountId: 2, defaults: defaults)
precondition(BananaQuickReplyStore.templates(accountId: 1, defaults: defaults).count == BananaQuickReplyStore.maxCount)
BananaQuickReplyStore.remove(id: first.id, accountId: 1, defaults: defaults)
precondition(!BananaQuickReplyStore.templates(accountId: 1, defaults: defaults).contains(first))
precondition(BananaQuickReplyStore.insertionSuffix(draft: String(repeating: "x", count: 100_000), template: "Hello") == nil)
precondition(BananaQuickReplyStore.insertionSuffix(draft: "", template: "Hello") == "Hello")
precondition(BananaQuickReplyStore.insertionSuffix(draft: "Existing", template: "Hello") == "\nHello")
precondition(BananaQuickReplyStore.insertionSuffix(draft: "Existing ", template: "Hello") == "Hello")

let phrases: [(String, BananaSearchCategory, String)] = [
    ("find photos beach", .media, "beach"), ("show files Report", .files, "Report"),
    ("find links example", .links, "example"), ("find music song", .music, "song"),
    ("find voice messages meeting", .voice, "meeting"), ("show round videos trip", .instantVideo, "trip"),
    ("найди файлы отчёт", .files, "отчёт"), ("TYPE:FILES  Report ", .files, "Report"),
]
for (phrase, category, query) in phrases {
    let parsed = BananaSearchParser.parse(phrase)
    precondition(parsed?.category == category && parsed?.query == query)
}
precondition(BananaSearchParser.parse("find filesx") == nil)
precondition(BananaSearchParser.parse("ordinary files report") == nil)
precondition(BananaSearchParser.parse("find files " + String(repeating: "x", count: 10_000)) == nil)

func state(_ unread: Bool = false, _ mentions: Bool = false, _ draft: Bool = false, _ muted: Bool = false, _ protected: Bool = false) -> BananaFocusMetadata {
    BananaFocusMetadata(unread: unread, mentions: mentions, draft: draft, muted: muted, protected: protected)
}
precondition(BananaFocusFilter.important.matches(state(true)))
precondition(!BananaFocusFilter.important.matches(state(true, false, false, true)))
precondition(BananaFocusFilter.important.matches(state(false, true, false, true)))
precondition(BananaFocusFilter.important.matches(state(false, false, true, true)))
for f in BananaFocusFilter.allCases { precondition(!f.matches(state(true, true, true, false, true))) }
precondition(BananaFocusFilter.unread.matches(state(true, false, false, true)))
precondition(BananaFocusFilter.mentions.matches(state(false, true)))
precondition(BananaFocusFilter.drafts.matches(state(false, false, true)))
precondition(BananaFocusFilter.maxSourceChats == 100 && BananaFocusFilter.maxVisibleChats == 50)
print("Simple Settings account isolation, bounded templates & draft suffix, local typed search and protected-aware focus filters passed.")
"""
with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp) / "main.swift"
    path.write_text(fixture)
    out = Path(tmp) / "run"
    modules = ["BananaSimpleMode.swift", "BananaQuickReplies.swift", "BananaSearchParser.swift", "BananaFocusFilter.swift", "BananaContextualTip.swift"]
    subprocess.run(["swiftc", *[str(src / x) for x in modules], str(path), "-o", str(out)], check=True)
    subprocess.run([str(out)], check=True)

focus = (ROOT / "submodules/SettingsUI/Sources/BananaFocusQueueController.swift").read_text()
assert "focusQueue.shouldPresent(accountId: tipAccountId)" in focus
assert "focusQueue.dismiss(accountId: tipAccountId)" in focus
assert "case .tip: return -3" in focus and "case let .peer(index" in focus
assert "let snapshot = refresh.get()" in focus and "checked.3 == refreshGeneration" in focus
assert "guard snapshotReady" in focus and "take(1)" in focus
menu = (ROOT / "submodules/TelegramUI/Sources/ChatInterfaceStateContextMenus.swift").read_text()
local_menu = menu.split("// Local quick replies", 1)[1].split("if messages.count == 1", 1)[0]
assert "ForkMessageMenuItem.insertSavedReply" in local_menu and 'UIImage(systemName: "doc.on.clipboard")' in local_menu
assert "ForkMessageMenuItem.reply" not in local_menu
assert "fullAccessibilityTitle" in local_menu and "ActionSheetTextItem(title: template.text, parseMarkdown: false)" in local_menu
assert "confirmTemplate(template, deleting: true)" in local_menu and "confirmTemplate(template, deleting: false)" in local_menu
assert local_menu.count("BananaQuickReplyStore.remove(") == 1
assert "BananaQuickReplyStore.templates(accountId: accountId).contains(template)" in local_menu
ax = (ROOT / "submodules/Display/Source/ActionSheetButtonItem.swift").read_text()
assert "accessibilityArea.accessibilityLabel = item.accessibilityLabel ?? item.title" in ax
print("Visible dismissible top tip, cancellable explicit refresh, separate template menu, full AX and exact confirmation source contract passed.")

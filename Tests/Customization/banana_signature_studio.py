#!/usr/bin/env python3
"""Test the production draft merge and theme contrast without UIKit."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
source = (root / "submodules/SettingsUI/Sources/Themes/ThemeSettingsController.swift").read_text()
palette = (root / "submodules/TelegramPresentationData/Sources/MakePresentationTheme.swift").read_text()
start = source.index("private struct BananaStudioDraft:")
end = source.index("private struct BananaStudioEntry:")
production = source[start:end]
swift = '''
import Foundation
enum PresentationBuiltinThemeReference: Equatable { case bananaGramCream, bananaGramGraphite }
enum PresentationFontSize: Equatable { case regular, large, small }
enum Reference: Equatable { case builtin(PresentationBuiltinThemeReference) }
enum Preset { case blue }
enum PeerColor { case preset(Preset) }
struct ChatPreviewMessageItem {
    let outgoing: Bool
    let reply: (String, String)?
    let text: String
    let nameColor: PeerColor
    let backgroundEmojiId: Int64?
}
struct PresentationStrings {
    let Appearance_PreviewIncomingText = "Incoming"
    let Appearance_PreviewOutgoingText = "Outgoing"
}
struct Bubble: Equatable { var mainRadius: Int32 = 16; var auxiliaryRadius: Int32 = 8; var mergeBubbleCorners = true; var bubbleMode = false }
struct PresentationThemeSettings: Equatable {
    var theme = Reference.builtin(.bananaGramGraphite)
    var useSystemFont = false
    var fontSize = PresentationFontSize.regular
    var listsFontSize = PresentationFontSize.small
    var chatBubbleSettings = Bubble()
    var savedWallpaper = 77
    var customAccent = 42
    var reducedMotion = true
}
func selectingTheme(_ theme: Reference, in current: PresentationThemeSettings) -> PresentationThemeSettings {
    var result = current; result.theme = theme; return result
}
''' + production + '''
private func test() {
    for russian in [false, true] {
        let samples = bananaStudioPreviewMessages(strings: PresentationStrings(), russian: russian)
        assert(samples.count == 3)
        assert(samples.map { $0.outgoing } == [false, true, true])
        assert(samples.last!.text == (russian ? "Отлично, договорились!" : "Sounds good!"))
    }
    let initial = BananaStudioDraft(theme: nil, systemFont: false, fontSize: .regular, radius: 16, merge: true, iconName: "Blue")
    var current = PresentationThemeSettings()
    // Concurrent preference changes must survive applying untouched draft values.
    current.fontSize = .small; current.chatBubbleSettings.mainRadius = 19
    assert(bananaStudioApplyingDraft(initial: initial, selection: initial, to: current) == current)
    var draft = initial
    draft.theme = .bananaGramCream; draft.systemFont = true; draft.fontSize = .large; draft.radius = 99; draft.merge = false; draft.iconName = "Yellow"
    let applied = bananaStudioApplyingDraft(initial: initial, selection: draft, to: current)
    assert(applied.theme == .builtin(.bananaGramCream) && applied.useSystemFont && applied.fontSize == .large)
    assert(applied.chatBubbleSettings.mainRadius == 30 && applied.chatBubbleSettings.auxiliaryRadius == 14 && !applied.chatBubbleSettings.mergeBubbleCorners)
    assert(applied.savedWallpaper == 77 && applied.customAccent == 42 && applied.reducedMotion && applied.listsFontSize == .small && !applied.chatBubbleSettings.bubbleMode)
    // Selected radius affects only the adjacent radius fields.
    draft = initial; draft.radius = -9
    let clamped = bananaStudioApplyingDraft(initial: initial, selection: draft, to: current)
    assert(clamped.chatBubbleSettings.mainRadius == 4 && clamped.chatBubbleSettings.auxiliaryRadius == 4 && clamped.chatBubbleSettings.mergeBubbleCorners)
}
test()
'''
with tempfile.TemporaryDirectory() as d:
    path = Path(d) / "studio.swift"
    path.write_text(swift)
    subprocess.run(["swift", str(path)], check=True)
studio = source[source.index("private func bananaStudioController"):]
assert studio.count("updatePresentationThemeSettingsInteractively") == 1
assert studio.index("let apply: () -> Void") < studio.index("updatePresentationThemeSettingsInteractively")
assert "ThemeSettingsChatPreviewItem" in production or "ThemeSettingsChatPreviewItem" in source[end:]
assert "let reset: () -> Void = { update { $0 = initial }; scrollToPreview?() }" in studio
assert "animated: !data.reduceMotion && !UIAccessibility.isReduceMotionEnabled" in studio
renderer = (root / "submodules/SettingsUI/Sources/Themes/ThemeSettingsChatPreviewItem.swift").read_text()
assert "item.messageItems.reversed().enumerated()" in renderer
assert "stableId: UInt32(sampleId)" in renderer and "id: sampleId)" in renderer
assert "messageItem.outgoing ? otherPeerId : peerId" in renderer and "timestamp: 66000" in renderer
assert "author: messageItem.outgoing ? TelegramUser(id: otherPeerId" in renderer
assert "isStandalone: false" in renderer and "neighbors: ListViewItemNeighbors(previous:" in renderer
assert "previous?.chatBubbleCorners == item.chatBubbleCorners" in renderer
assert "selectIcon(icon)" in studio and "selection.iconName != initial.iconName" in studio
assert "themeSpecificChatWallpapers[coloredThemeIndex" in studio and "themeSpecificAccentColors" in studio
assert "accessibilityIdentifier: \"studio.theme." in source[end:]
def luminance(c):
    parts=[int(c[i:i+2],16)/255 for i in (0,2,4)]
    return sum(w*(v/12.92 if v<=0.04045 else ((v+0.055)/1.055)**2.4) for v,w in zip(parts,[.2126,.7152,.0722]))
def contrast(a,b):
    a,b=sorted((luminance(a),luminance(b)))
    return (b+.05)/(a+.05)
for text, backgrounds in [
    ("302C28",["FFFDF9","F4DEAE","EFDAA7"]),("635B51",["FCF9F3","FFFDF9"]),("76501A",["FCF9F3","FFFDF9"]),
    ("5D4D36",["F4DEAE","EFDAA7"]),("65420F",["F4DEAE","EFDAA7"]),
    ("F3EFE8",["33312E","514938","433D32"]),("C1BBB0",["272624","33312E"]),("DFC67E",["272624","33312E","514938","433D32"]),("D6CBBB",["514938","433D32"]),
    ("FFFFFF",["76501A"]),("1B1A16",["DFC67E"])
]:
    for bg in backgrounds:
        assert f"0x{text}" in palette and f"0x{bg}" in palette
        assert contrast(text,bg)>=4.5,(text,bg,contrast(text,bg))
print("Studio production draft isolation, field-scoped apply, reset and clamping; Cream/Graphite declared text/accent contrast passed (UIKit rendering not verified).")


assert "update { $0.systemFont = value } }, rowWideToggle: true" in source
assert "update { $0.merge = value } }, rowWideToggle: true" in source
print("Banana Studio real System and adjacent-corners row-wide switches wired.")

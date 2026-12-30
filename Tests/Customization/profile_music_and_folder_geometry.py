"""Exercise real layout helpers, then check actual view/scroll wiring."""
from pathlib import Path
import tempfile, subprocess
ROOT = Path(__file__).resolve().parents[2]
model = ROOT / "submodules/TelegramUI/Components/PeerInfo/ProfileModel/Sources"
geometry = ROOT / "submodules/ReactionSelectionNode/Geometry/ContextMenuPointPlacement.swift"
with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp)
    sources = []
    for source in [model / "ProfileHeaderLayout.swift", model / "ProfileMusicIsland.swift", geometry]:
        target = path / source.name
        target.write_text("import Foundation\n" + source.read_text().replace("import CoreGraphics", "#if canImport(CoreGraphics)\nimport CoreGraphics\n#endif"))
        sources.append(str(target))
    main = path / "main.swift"
    main.write_text("""
import Foundation
var input = ProfileHeaderLayoutInput(width: 402, rowCenterY: 86, sideInsetLeft: 0, sideInsetRight: 0, nameLineCount: 1, hasLevel: true, buttonCount: 4, cardRowHeights: [64])
let without = profileHeaderLayout(input)
input.musicIslandWidth = 242
let with = profileHeaderLayout(input)
let music = with.musicIslandFrame!
precondition(music.height == 44)
precondition(ProfileMusicIslandMetrics.height == 24)
precondition(music.maxY <= with.buttonFrames[0].minY)
precondition(with.buttonFrames[0].minY - without.buttonFrames[0].minY == 60)
input.balancePillSize = CGSize(width: 120, height: 24)
let both = profileHeaderLayout(input)
precondition(both.musicIslandFrame!.maxX <= both.balancePillFrame!.minX)
precondition(both.balancePillFrame!.midY == both.musicIslandFrame!.midY)
precondition(contextMenuDownwardReferenceTop(sourceFrame: CGRect(x: 166, y: -38, width: 220, height: 44), spacing: 8, minY: 70) == 70)
precondition(contextMenuDownwardReferenceTop(sourceFrame: CGRect(x: 166, y: 50, width: 220, height: 44), spacing: 8, minY: 70) == 102)
precondition(contextMenuDownwardReferenceTop(sourceFrame: CGRect(x: 166, y: 100, width: 220, height: 44), spacing: 8, minY: 70) == 100)
precondition(contextMenuSafeBelowReferenceTop(sourceFrame: CGRect(x: 200, y: 172, width: 180, height: 36), spacing: 8, minY: 64, maxY: 840) == 216)
precondition(contextMenuSafeBelowReferenceTop(sourceFrame: CGRect(x: 200, y: -38, width: 180, height: 44), spacing: 8, minY: 64, maxY: 840) == 64)
precondition(contextMenuSafeBelowReferenceTop(sourceFrame: CGRect(x: 200, y: 800, width: 180, height: 36), spacing: 8, minY: 64, maxY: 840) == 64)
print("Production profile music target and downward menu safe geometry passed.")
""")
    binary = path / "run"
    subprocess.run(["swiftc", *sources, str(main), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
view = (ROOT / "submodules/TelegramUI/Components/PeerInfo/ProfileScreen/Sources/ProfileMusicIslandView.swift").read_text()
assert "self.isAccessibilityElement = true" in view and 'self.accessibilityIdentifier = "PeerInfo.ProfileMusic"' in view
assert "height: ProfileMusicIslandMetrics.height" in view and "frame: visualFrame" in view
page = (ROOT / "submodules/TelegramUI/Components/PeerInfo/ProfileScreen/Sources/PageCore/ProfilePageCore+Music.swift").read_text()
assert "PeerInfo.ProfileMusic.Expanded" in page
assert "backing = color.mixedWith(.black, alpha: 0.75)" in page
menu = (ROOT / "submodules/TelegramUI/Components/ContextControllerImpl/Sources/ContextControllerExtractedPresentationNode.swift").read_text()
assert menu.count("contextMenuDownwardReferenceTop(") == 2
assert "safeBelowReferenceTop != nil || (morphMenuAnchor.map { !$0.growsUpward } ?? false)" in menu and "defaultScrollY = 0.0" in menu
assert "actionsFrame.origin.y = safeBelowReferenceTop" in menu
legacy = (ROOT / "submodules/ChatListUI/Sources/ChatListController.swift").read_text()
folder = legacy.split("private final class ChatListHeaderBarContextReferenceContentSource", 1)[1].split("private final class ChatListHeaderBarContextExtractedContentSource", 1)[0]
assert "actionsPosition: opensAbove ? .top : .bottom" in folder and "prefersSafeBelowAnchor: !opensAbove" in folder
assert "anchor.convert(anchor.bounds, to: window).midY > usableBounds.midY" in folder
footer = legacy.split("private final class ChatListTabBarContextReferenceContentSource", 1)[1].split("private final class ChatListHeaderBarContextReferenceContentSource", 1)[0]
assert "actionsPosition: .top" in footer and "prefersSafeBelowAnchor" not in footer
v2 = (ROOT / "submodules/TelegramUI/Components/ChatList/ChatListV2Screen/Sources/ChatListV2ScreenFolderMenus.swift").read_text()
assert "actionsPosition: .bottom,\n            prefersSafeBelowAnchor: true" in v2
print("Actual profile visual/AX and downward menu scroll wiring passed.")

layout = (ROOT / "submodules/TelegramUI/Components/PeerInfo/ProfileScreen/Sources/PageCore/ProfilePageCore+Layout.swift").read_text()
assert "headerTint.mixedWith(.black, alpha: 0.70).withAlphaComponent(0.90)" in layout
assert "headerTint.mixedWith(.white, alpha: 0.72).withAlphaComponent(0.90)" in layout
# Conservative linear-light compositing of maximum/minimum tint channels.
linear = lambda v: v / 12.92 if v <= 0.04045 else ((v + 0.055) / 1.055) ** 2.4
assert 1.05 / (linear(.3) * .9 + .1 + .05) >= 4.5
assert (linear(.72) * .9 + .05) / .05 >= 4.5
assert 1.05 / (linear(.25) * .88 + .12 + .05) >= 4.5
print("Local profile glass and music progress worst-case contrast bounds passed.")

nav = (ROOT / "submodules/TelegramUI/Components/PeerInfo/PeerInfoPaneNode/Sources/PeerInfoNavigationButtons.swift").read_text()
assert "underKeysLight ? .lightTinted(UIColor(white: 1.0, alpha: 0.85)) : .tinted(UIColor(white: 0.0, alpha: 0.90))" in nav
profile = (ROOT / "submodules/TelegramUI/Components/PeerInfo/ProfileScreen/Sources/ProfileScreenComponent.swift").read_text()
settings = (ROOT / "submodules/TelegramUI/Components/PeerInfo/ProfileScreen/Sources/Settings/SettingsScreenComponent.swift").read_text()
assert "peerInfoExpandedPhotoNavigationGlass(underKeysLight: self.photoView.currentPageTopLightness().underKeys)" in profile
assert "peerInfoExpandedPhotoNavigationGlass(underKeysLight: self.core.photoView.currentPageTopLightness().underKeys)" in settings
# Worst-case linear-light composite: white keys on black backing over white
# and black keys on white backing over black. Both exceed 4.5.
assert 1.05 / ((1.0 - 0.90) + .05) >= 4.5
assert (0.85 + .05) / .05 >= 4.5
print("Expanded profile/settings local nav-glass contrast bounds and actual paths passed.")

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
assert "return .expandedPhoto(underKeysLight: underKeysLight)" in nav
assert "buttonColor = underKeysLight ? .black : .white" in nav
assert "glassBackingColor = underKeysLight ? UIColor(white: 0.92, alpha: 0.86) : UIColor(white: 0.24, alpha: 0.92)" in nav
row = (ROOT / "submodules/TelegramUI/Components/NavigationBarComponent/Sources/NavigationBarRowLayout.swift").read_text()
glass = (ROOT / "submodules/TelegramUI/Components/GlassBackgroundComponent/Sources/GlassBackgroundComponent.swift").read_text()
assert "innerColor: backingColor, innerInset: backingColor == nil ? 3.0 : 1.5" in row
assert "UIAccessibility.isReduceTransparencyEnabled || UIAccessibility.isDarkerSystemColorsEnabled || ProcessInfo.processInfo.isLowPowerModeEnabled" in row
assert "return color.withAlphaComponent(1.0)" in row
assert "self.contentView.insertSubview(innerBackgroundView, at: 0)" in glass
assert "innerBackgroundView.isUserInteractionEnabled = false" in glass
assert "innerBackgroundView.backgroundColor = innerColor" in glass
assert "transition.setAlpha(view: innerBackgroundView, alpha: isVisible ? 1.0 : 0.0)" in glass
profile = (ROOT / "submodules/TelegramUI/Components/PeerInfo/ProfileScreen/Sources/ProfileScreenComponent.swift").read_text()
settings = (ROOT / "submodules/TelegramUI/Components/PeerInfo/ProfileScreen/Sources/Settings/SettingsScreenComponent.swift").read_text()
assert "peerInfoExpandedPhotoNavigationGlass(underKeysLight: self.photoView.currentPageTopLightness().underKeys)" in profile
assert "peerInfoExpandedPhotoNavigationGlass(underKeysLight: self.core.photoView.currentPageTopLightness().underKeys)" in settings
# Static light/dark profile screenshots deliberately force the actual legacy
# route. A V2-only fix can pass the host math but leave those pixels unchanged.
capture = (ROOT / "build-system/codemagic-sim-qa.sh").read_text()
assert 'elif [[ "$target" == chat:user:1001:profile && ( "$appearance" == light || "$appearance" == dark ) ]]; then' in capture
assert 'args+=(--ui-test-profile-legacy)' in capture
router = (ROOT / "submodules/TelegramUI/Sources/SharedAccountContext.swift").read_text()
assert 'if CommandLine.arguments.contains("--ui-test-profile-legacy") {\n            debugFlag = false' in router
legacy = (ROOT / "submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoHeaderNode.swift").read_text()
assert "self.updateNavigationGlass?(peerInfoLegacyNavigationGlass(isAvatarExpanded: self.isAvatarExpanded, navigationContentsCanBeExpanded: navigationContentsCanBeExpanded, headerButtonBackgroundColor: headerButtonBackgroundColor), navigationTransition)" in legacy
assert "if navigationContentsCanBeExpanded {\n        return .plain" in nav
assert "if isAvatarExpanded {\n        return peerInfoExpandedPhotoNavigationGlass(underKeysLight: false)" in nav
assert "return .tinted(headerButtonBackgroundColor)" in nav
legacy_screen = (ROOT / "submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift").read_text()
assert "self?.applyNavigationGlass(glass, transition: transition)" in legacy_screen
assert "peerInfoNavigationBarTheme(glass: glass, base: base.theme)" in legacy_screen
# Unlike UIGlassEffect.tintColor, the inner view actually composites a local
# source over the glass. Check both sRGB and more conservative linear-light
# source-over extremes, independently of any underlying photo or material.
for worst in [i / 255.0 for i in range(256)]:
    assert 1.05 / (linear(.24 * .92 + worst * .08) + .05) >= 4.5
    assert (linear(.92 * .86 + worst * .14) + .05) / .05 >= 4.5
    assert 1.05 / (linear(.24) * .92 + linear(worst) * .08 + .05) >= 4.5
    assert (linear(.92) * .86 + linear(worst) * .14 + .05) / .05 >= 4.5
fade = (ROOT / "submodules/TelegramUI/Components/PeerInfo/ProfileScreen/Sources/ProfileScreen.swift").read_text()
assert "let backingColor = fraction < 0.5 ? fromBackingColor : toTheme.glassBackingColor" in fade
assert "hasBacking ? (fraction < 0.5 ? fromButtonColor : toTheme.buttonColor)" in fade
print("Expanded profile/settings actual local nav backing, contrast bounds and accessibility paths passed.")

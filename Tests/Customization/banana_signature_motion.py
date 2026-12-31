"""Production adaptive chrome decision regression; native visual behavior requires simulator QA."""
from pathlib import Path
import tempfile, subprocess
ROOT = Path(__file__).resolve().parents[2]
src = ROOT / "submodules/TelegramUIPreferences/Sources/BananaChatChromePolicy.swift"
fixture = """
import Foundation
var p = BananaChatChromePolicy()
precondition(!p.isCompact)
precondition(!p.update(distanceFromLatest: 95, allowsCompact: true))
precondition(p.update(distanceFromLatest: 96, allowsCompact: true) && p.isCompact)
for n in 33...160 { precondition(!p.update(distanceFromLatest: Double(n), allowsCompact: true)) }
precondition(!p.update(distanceFromLatest: nil, allowsCompact: true))
precondition(!p.update(distanceFromLatest: .nan, allowsCompact: true))
precondition(p.update(distanceFromLatest: 32, allowsCompact: true) && !p.isCompact)
precondition(p.update(distanceFromLatest: 100, allowsCompact: true))
precondition(p.update(distanceFromLatest: 100, allowsCompact: false) && !p.isCompact)
precondition(!p.update(distanceFromLatest: 100, allowsCompact: false))
for m in 0..<8 {
    let reduceMotion = (m & 1) != 0
    let low = (m & 2) != 0
    let transparency = (m & 4) != 0
    precondition(BananaChatChromePolicy.allowsDecorativeMotion(reduceMotion: reduceMotion, lowPower: low, reduceTransparency: transparency) == (m == 0))
}
for m in 0..<32 {
    let requested = (m & 1) != 0
    let compact = (m & 2) != 0
    let verified = (m & 4) != 0
    let fallback = (m & 8) != 0
    let low = (m & 16) != 0
    precondition(BananaChatChromePolicy.permitsClear(requested: requested, compact: compact, contrastVerified: verified, accessibilityFallback: fallback, lowPower: low) == (m == 5))
}
print("Actual two-state chrome hysteresis, invalid offsets, fallback and clear contrast policy passed.")
"""
with tempfile.TemporaryDirectory() as tmp:
    main = Path(tmp) / "main.swift"
    main.write_text(fixture)
    binary = Path(tmp) / "run"
    subprocess.run(["swiftc", str(src), str(main), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
controller = (ROOT / "submodules/TelegramUI/Sources/ChatController.swift").read_text()
assert "signatureChromeUpdatePending" in controller
assert "guard !self.signatureChromeUpdatePending" in controller
assert "case .none = state.inputMode" in controller
assert "self.chatDisplayNode.emptyType != nil" in controller
assert "readableThemeColor(on: composite, minimumRatio: 4.5)" in controller
assert "titleView.window != nil" in controller
assert "resolve" in controller
callback = (ROOT / "submodules/TelegramUI/Sources/Chat/ChatControllerLoadDisplayNode.swift").read_text()
assert "case let .known(distance): strongSelf.updateSignatureChrome" in callback
title = (ROOT / "submodules/TelegramUI/Components/ChatTitleView/Sources/ChatTitleComponent.swift").read_text()
assert "component.compactGlass ? 10.0 : 14.0" in title and "height: 44.0" in title
assert 'self.accessibilityIdentifier = "chat.title"' in title
composer = (ROOT / "submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/ChatTextInputPanelNode.swift").read_text()
assert "compact: interfaceState.preferredGlassType == .compact" in composer
assert 'input.accessibilityIdentifier = "chat.input"' in composer
assert "let input = node.inputAccessibilityView" in composer
assert "input.isAccessibilityElement = true" in composer and "input.accessibilityLabel = label" in composer
assert composer.count("configureChatInputAccessibility(richTextInputNode, label:") >= 2
legacy = (ROOT / "submodules/TelegramUI/Components/Chat/ChatInputTextNode/Sources/ChatRichTextInputNode.swift").read_text()
native = (ROOT / "submodules/TelegramUI/Components/Chat/ChatRichTextEditorComposer/Sources/RichTextEditorChatInputNode.swift").read_text()
canvas = (ROOT / "submodules/TelegramUI/Components/RichTextEditor/Sources/RichTextEditorUIKit/RichTextEditorView.swift").read_text()
engine = (ROOT / "submodules/TelegramUI/Components/RichTextEditor/Sources/RichTextEngineEditor/RichTextEngineEditorView.swift").read_text()
assert "var inputAccessibilityView: UIView {\n        return self.textInputNodeImpl.textView" in legacy
assert "return editor.inputAccessibilityView" in native
# Match the engine constructor's availability gate on the actual AX field.
assert "if useInputDecEngine, #available(iOS 18.4, *)" in native
assert "else if #available(iOS 18.4, *), let editor = self.editorView as? RichTextEngineEditorView" in native

assert "public var inputAccessibilityView: UIView { self.canvas }" in canvas
assert "public var inputAccessibilityView: UIView { self.engine }" in engine
assert "aiButton.button.isHidden = !isAIButtonVisible" in composer
assert "aiButton.button.accessibilityElementsHidden = !isAIButtonVisible" in composer
assert 'aiButton.button.accessibilityIdentifier = isAIButtonVisible ? "chat.ai-editor" : nil' in composer
glass = (ROOT / "submodules/TelegramUI/Components/GlassBackgroundComponent/Sources/GlassBackgroundComponent.swift").read_text()
assert "opaqueColor.withAlphaComponent(0.96)" in glass
assert "UIAccessibility.isReduceTransparencyEnabled || UIAccessibility.isDarkerSystemColorsEnabled || ProcessInfo.processInfo.isLowPowerModeEnabled" in glass
for name in ("ChatMessageBubbleItemNode", "ChatMessageAnimatedStickerItemNode", "ChatMessageStickerItemNode", "ChatMessageInstantVideoItemNode"):
    swipe = (ROOT / f"submodules/TelegramUI/Components/Chat/{name}/Sources/{name}.swift").read_text()
    assert "self.swipeToReplyFeedback?.impact(.light, intensity: 0.5)" in swipe
    assert "!self.playedSwipeToReplyHaptic" in swipe
photo = (ROOT / "submodules/TelegramUI/Components/PeerInfo/ProfileScreen/Sources/PageCore/ProfilePageCore+Photo.swift").read_text()
assert "HapticFeedback.interactionFeedbackEnabled" in photo and "signaturePhotoMotionAllowed" in photo
gallery = (ROOT / "submodules/TelegramUI/Sources/OpenChatMessage.swift").read_text()
assert "GalleryControllerPresentationArguments(animated: allowsLiveTransition" in gallery
assert "selectedTransitionNode.0.view.window != nil" in gallery
fixture_src = (ROOT / "submodules/TelegramCore/Sources/Utils/TestOfflineFixture.swift").read_text()
assert 'CommandLine.arguments.contains("--ui-test-signature-motion")' in fixture_src
assert "Signature photo card" in fixture_src
print("Production scroll, regular/compact material, live source/fallback, scoped fixture and light once-per-gesture haptics wired.")

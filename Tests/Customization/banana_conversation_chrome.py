"""Actual direct-conversation geometry policy + integration checks. Native QA measures the views."""
from pathlib import Path
import tempfile
import subprocess

root = Path(__file__).resolve().parents[2]
policy = root / "submodules/TelegramUIPreferences/Sources/BananaChatChromePolicy.swift"
fixture = """
import Foundation
typealias G = BananaConversationComposerGeometry
precondition(G.target(direct: true) == 44 && G.lane(direct: true) == 48)
precondition(G.target(direct: false) == 40 && G.lane(direct: false) == 46)
precondition(G.panelHeight(current: 40, verticalInsets: 0, maximum: 100, direct: true, showsAI: false) == 44)
precondition(G.panelHeight(current: 80, verticalInsets: 0, maximum: 100, direct: true, showsAI: true) == 88)
precondition(G.panelHeight(current: 80, verticalInsets: 4, maximum: 100, direct: true, showsAI: true) == 92)
precondition(G.panelHeight(current: 80, verticalInsets: 0, maximum: 83, direct: true, showsAI: true) == 83)
precondition(G.panelHeight(current: 110, verticalInsets: 0, maximum: 100, direct: true, showsAI: true) == 110)
precondition(G.panelHeight(current: 80, verticalInsets: 0, maximum: 100, direct: false, showsAI: true) == 80)
precondition(G.slotHeight(pillHeight: 44, target: 44, showsAI: false) == 44)
precondition(G.slotHeight(pillHeight: 88, target: 44, showsAI: true) == 44)
for height in 60...160 {
    let slot = G.slotHeight(pillHeight: Double(height), target: 44, showsAI: true)
    precondition(slot * 2 <= Double(height))
    precondition(slot <= 44)
}
print("Direct composer target 44, lane, bounded expanded height and disjoint physical slots passed.")
"""
with tempfile.TemporaryDirectory() as tmp:
    main = Path(tmp) / "main.swift"
    main.write_text(fixture)
    binary = Path(tmp) / "test"
    subprocess.run(["swiftc", str(policy), str(main), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)

def read(path):
    return (root / path).read_text()

state = read("submodules/ChatPresentationInterfaceState/Sources/ChatPresentationInterfaceState.swift")
assert "peerId.namespace == Namespaces.Peer.CloudUser && peerId != self.accountPeerId && !self.isNotAccessible" in state
composer = read("submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/ChatTextInputPanelNode.swift")
assert 'self.attachmentButton.accessibilityIdentifier = "chat.attachment"' in composer
assert "insets.left += self.attachmentLaneWidth" in composer
assert "attachmentButtonX += self.attachmentLaneWidth" in composer
assert "BananaConversationComposerGeometry.panelHeight(current:" in composer
assert "BananaConversationComposerGeometry.slotHeight(pillHeight:" in composer
assert "y: attachmentButtonFrame.height - attachmentSlotHeight), size: attachmentSlotSize" in composer
assert "let aiSlot = CGRect(origin: CGPoint(), size: attachmentSlotSize)" in composer
assert "aiButton.button.isUserInteractionEnabled = isAIButtonVisible" in composer
assert "conversation: interfaceState.usesDirectConversationChrome" in composer
assert "centeringInset" in composer
pin = read("submodules/TelegramUI/Sources/ChatPinnedMessageTitlePanelNode.swift")
assert 'self.tapButton.accessibilityIdentifier = "chat.pinned"' in pin
assert "self.tapButton.addTarget(self, action: #selector(self.tapped)" in pin
container = read("submodules/TelegramUI/Components/HeaderPanelContainerComponent/Sources/HeaderPanelContainerComponent.swift")
assert "component.quietConversationAccessory ? 16.0" in container
assert "component.quietConversationAccessory && ProcessInfo.processInfo.isLowPowerModeEnabled" in container
node = read("submodules/TelegramUI/Sources/ChatControllerNode.swift")
assert "headerPanels.count == 1 && titleAccessoryPanelNode is ChatPinnedMessageTitlePanelNode" in node
text = read("submodules/TelegramUI/Components/Chat/ChatMessageTextBubbleContentNode/Sources/ChatMessageTextBubbleContentNode.swift")
assert "item.message.media.isEmpty, item.bubbleStyle == .bubble" in text
assert "layoutConstants.text.bubbleInsets.top += 1.0" in text
assert "layoutConstants.text.bubbleInsets.bottom += 1.0" in text
assert "readableConversationTimestamp: directText" in text
date = read("submodules/TelegramUI/Components/Chat/ChatMessageDateAndStatusNode/Sources/ChatMessageDateAndStatusNode.swift")
assert "arguments.readableConversationTimestamp ? 12.0 : 11.0" in date
file = read("submodules/TelegramUI/Components/Chat/ChatMessageInteractiveFileNode/Sources/ChatMessageInteractiveFileNode.swift")
assert "peerId != context.account.peerId, !isAudio" in file
assert "if !flatDirectDocument && incoming && arguments.bubbleStyle.isBubbleless" in file
assert "UIColor.white.readableThemeColor(on: backgroundNodeColor, minimumRatio: 3.0)" in file
print("Scoped direct text, native attachment and pin IDs, accessory treatment, flat document control and accessibility fallback wired.")

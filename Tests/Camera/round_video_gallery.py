"""Host source contracts plus fixture validation; native encoder/UI must run on macOS."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]

def read(path):
    return (ROOT / path).read_text(encoding="utf-8")

class RoundGalleryTests(unittest.TestCase):
    def test_both_preview_routes_use_explicit_action(self):
        picker = read("submodules/MediaPickerUI/Sources/MediaPickerScreen.swift")
        self.assertEqual(picker.count("roundVideoAction: { [weak self] id, host in"), 3)
        modern = read("submodules/TelegramUI/Components/ChatMediaEditorScreen/Sources/ChatMediaEditorScreen.swift")
        self.assertIn("controller.gallery?.roundVideoAction", modern)
        self.assertIn("action(id, controller.view)", modern)
        legacy = read("submodules/MediaPickerUI/Sources/LegacyMediaPickerGallery.swift")
        action = legacy.split("sendAsRoundVideo = {", 1)[1].split("if let sourceView", 1)[0]
        self.assertIn("roundVideoAction(id, legacyController.view)", action)
        self.assertNotIn("send()", action)
        self.assertNotIn("setAdjustments", action)
        self.assertIn("interaction.editingState.spoiler(for: item)", picker)
        self.assertIn("controller.chatMediaEditorItemStore?.isEdited(id) != true", picker)
        self.assertIn("selected.count == 1", picker)

    def test_export_is_local_bounded_and_preserves_audio(self):
        preview = read("submodules/MediaPickerUI/Sources/BananaRoundVideoPreview.swift")
        self.assertIn("options.isNetworkAccessAllowed = false", preview)
        self.assertIn("self.playerView.playerLayer.videoGravity = .resizeAspectFill", preview)
        self.assertIn("bananaRoundVideoGeometry(size: oriented.size", preview)
        self.assertIn("session.videoComposition = composition", preview)
        self.assertIn("session.audioMix = self.audioMix", preview)
        self.assertIn("!requiresAudio || !output.tracks(withMediaType: .audio).isEmpty", preview)
        self.assertIn("duration <= 60", preview)
        self.assertIn("session.fileLengthLimit = Self.maximumBytes", preview)
        self.assertEqual(preview.count("session.exportAsynchronously"), 1)
        self.assertIn("flags: [.instantRoundVideo]", preview)
        self.assertIn("self.export?.cancelExport()", preview)
        self.assertIn("self.window != nil", preview)
        self.assertIn("UIApplication.willResignActiveNotification", preview)
        self.assertIn("session.metadata = []", preview)
        self.assertIn("session.metadataItemFilter = .forSharing()", preview)
        self.assertIn("!bananaRoundVideoHasPrivateMetadata(output)", preview)
        self.assertIn("self.isExplicitSendTargetVisible(in: host), self.validate()", preview)
        self.assertIn("window.hitTest(point, with: nil)", preview)
        self.assertIn("owner.traceVisibility()", read("submodules/MediaPickerUI/Sources/MediaPickerScreen.swift"))
        self.assertIn("readableThemeColor(on: sendFill, minimumRatio: 4.5)", preview)
        self.assertIn("class BananaRoundTrimSlider: UISlider", preview)

    def test_export_completion_checks_visible_viewport_not_disabled_send_target(self):
        preview = read("submodules/MediaPickerUI/Sources/BananaRoundVideoPreview.swift")
        visibility = preview.split("public func isForegroundVisible(in host: UIView)", 1)[1].split("private func isExplicitSendTargetVisible", 1)[0]
        explicit = preview.split("private func isExplicitSendTargetVisible", 1)[1].split("@objc private func sendPressed", 1)[0]
        finish = preview.split("session.exportAsynchronously", 1)[1].split("private func fail", 1)[0]
        self.assertIn("self.scrollViewport.convert(self.scrollViewport.bounds", visibility)
        self.assertIn("window.hitTest(point, with: nil)", visibility)
        self.assertIn("self.cancelButton", visibility)
        self.assertNotIn("self.sendButton", visibility)
        self.assertIn("self.sendButton.isEnabled", explicit)
        self.assertIn("hit === self.sendButton", explicit)
        self.assertIn("self.isForegroundVisible(in: host)", finish)
        self.assertNotIn("isExplicitSendTargetVisible", finish)
        self.assertNotIn("scrollViewport.isScrollEnabled = false", preview)
        self.assertIn("guard self.validate()", finish)
        self.assertIn("UIAccessibility.post(notification: .announcement", finish)
        self.assertIn("self.cancelFromGallery()", finish)

    def test_chat_guard_and_unsent_fixture(self):
        chat = read("submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift")
        start = chat.index("controller.configureRoundVideo")
        guards = chat[chat.index("let destination = self.chatLocation", start - 3000):start]
        for required in ("self.chatLocation == destination", "state.interfaceState.replyMessageSubject == reply",
                         "state.sendPaidMessageStars == nil", "state.slowmodeState == nil",
                         "state.voiceMessagesAvailable", ".banSendInstantVideos", "Namespaces.Peer.SecretChat",
                         "!state.copyProtectionEnabled", "state.autoremoveTimeout == nil", "state.interfaceState.postSuggestionState == nil"):
            self.assertIn(required, guards)
        self.assertIn("self.enqueuePreparedMediaMessages(.single([prepared])", chat[start:])
        fixture = read("submodules/TelegramUI/Sources/UITestScreens.swift")
        route = fixture.split('case "round-video-gallery":', 1)[1].split('case "recordings":', 1)[0]
        self.assertIn("777001", route)
        self.assertIn('"enqueued": false', route)
        self.assertIn("preview.open(asset: AVURLAsset(url: source))", route)
        self.assertNotIn("enqueuePreparedMediaMessages", route)
        media = (ROOT / "Tests/Camera/round-gallery-source.mp4").read_bytes()
        self.assertIn(b"ftyp", media[:32])
        self.assertIn(b"avc1", media)
        self.assertIn(b"mp4a", media)
        self.assertIn(b"+00.0000+000.0000/", media)
        self.assertIn(b"QA-Not-a-Device", media)
        self.assertIn('"privateMetadata": bananaRoundVideoHasPrivateMetadata(asset)', route)

if __name__ == "__main__":
    unittest.main()

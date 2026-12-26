"""Pin the BananaGram vs official Telegram-iOS 13.5 audit restorations."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


class Audit135Regressions(unittest.TestCase):
    def test_files_picker_waits_out_uikit_presentation_delay(self):
        presentation = read("submodules/LegacyMediaPickerUI/Sources/DocumentPickerPresentation.swift")
        self.assertIn("static let presentationDelayLimit: Double = 4.0", presentation)
        self.assertIn("return self.now() >= requestTime + DocumentPickerPresentation.presentationDelayLimit", presentation)
        picker = read("submodules/LegacyMediaPickerUI/Sources/LegacyICloudFilePicker.swift")
        self.assertIn("DocumentPickerPresentation.presentationDelayLimit + 0.1", picker)

    def test_voice_pause_music_migrates_from_the_legacy_flag(self):
        source = read("submodules/TelegramUIPreferences/Sources/MediaInputSettings.swift")
        self.assertIn('decodeIfPresent(Bool.self, forKey: "pauseMusicOnVoiceRecording") ?? self.pauseMusicOnRecording', source)
        self.assertNotIn('decodeIfPresent(Bool.self, forKey: "pauseMusicOnVoiceRecording") ?? true', source)

    def test_legacy_round_video_camera_keeps_official_audio_and_error_paths(self):
        camera = read("submodules/Camera/CameraLegacy/Sources/CameraOutput.swift")
        self.assertNotIn("audioWatchdogTriggered", camera)
        self.assertNotIn("audioInterrupted", camera)
        self.assertNotIn("lastAudioSampleWallTime", camera)
        screen = read("submodules/TelegramUI/Components/VideoMessageCameraScreen/Sources/VideoMessageCameraScreen.swift")
        error = screen.split("camera.startRecording()", 1)[1].split("if initialDuration > 0.0", 1)[0]
        self.assertIn("self.recordingFailed(", error)
        self.assertIn("controller.node.restoreRecordedSegments()", screen)
        self.assertIn("controller.completion(nil, nil, nil, nil)", screen)
        self.assertNotIn("requestDismiss", error)
        watchdog = screen.split("case .giveUp:", 1)[1].split("case .stopWatching:", 1)[0]
        self.assertIn("controller.completion(nil, nil, nil, nil)", watchdog)
        self.assertNotIn("requestDismiss", watchdog)

    def test_unreadable_round_video_adjustments_still_fail_closed(self):
        fetch = read("submodules/TelegramUI/Components/Resources/FetchVideoMediaResource/Sources/FetchVideoMediaResource.swift")
        self.assertIn("mediaEditorValues == nil, adjustments == nil, videoMediaResourceAdjustmentsAreRoundVideo(adjustments: videoAdjustments, decoded: (mediaEditorValues, adjustments))", fetch)
        self.assertIn("mediaEditorValues == nil, adjustments == nil, videoMediaResourceAdjustmentsAreRoundVideo(adjustments: adjustmentsValue, decoded: (mediaEditorValues, adjustments))", fetch)
        self.assertIn("Local round video has invalid adjustments", fetch)
        self.assertIn("Library round video has invalid adjustments", fetch)
        self.assertNotIn("if isStory && mediaEditorValues == nil", fetch)

    def test_streaming_writer_killswitches_reach_the_exporter(self):
        auxiliary = read("submodules/TelegramUI/Components/TelegramAccountAuxiliaryMethods/Sources/TelegramAccountAuxiliaryMethods.swift")
        self.assertIn("ios_killswitch_disable_story_streaming_video_writer", auxiliary)
        self.assertIn("ios_killswitch_disable_chat_streaming_video_writer", auxiliary)
        self.assertIn("useStreamingStoryVideoWriter: settings.useStreamingStoryVideoWriter", auxiliary)
        self.assertIn("useStreamingChatVideoWriter: settings.useStreamingChatVideoWriter", auxiliary)
        fetch = read("submodules/TelegramUI/Components/Resources/FetchVideoMediaResource/Sources/FetchVideoMediaResource.swift")
        self.assertEqual(fetch.count("configuration.useStreamingWriter = isStory ? useStreamingStoryVideoWriter : useStreamingChatVideoWriter"), 2)
        self.assertNotIn("configuration.useStreamingWriter = true", fetch)
        debug = read("submodules/TelegramUI/Sources/SharedAccountContext.swift")
        self.assertIn("MediaEditorVideoExport.forceLegacyStoryWriter", debug)
        self.assertIn("MediaEditorVideoExport.forceLegacyChatWriter", debug)

    def test_chat_list_placeholder_avatar_and_hidden_blocked_preview(self):
        source = read("submodules/ChatListUI/Sources/Node/ChatListItem.swift")
        self.assertIn("theme: item.baseTheme ?? item.presentationData.theme, peer: avatarPeer, overrideImage: overrideImage, emptyColor: item.presentationData.theme.list.mediaPlaceholderColor, clipStyle: avatarClipStyle, synchronousLoad: synchronousLoads, displayDimensions: CGSize(width: avatarDiameter, height: avatarDiameter))", source)
        filtered = source.split("if isLastMessageFiltered {", 1)[1].split("contentData = .chat", 1)[0]
        self.assertIn('messageText = russian ? "Сообщение скрыто" : "Hidden message"', filtered)
        self.assertIn("spoilers = nil", filtered)
        self.assertNotIn("spoilers = length == 0 ? nil : [NSRange(location: 0, length: length)]", source)

    def test_locked_notifications_mask_only_the_body(self):
        source = read("Telegram/NotificationService/Sources/NotificationService.swift")
        locked = source.split("if let isLockedMessage = self.isLockedMessage {", 1)[1].split("if let threadId", 1)[0]
        self.assertIn("content.body = isLockedMessage", locked)
        self.assertNotIn("content.title = isLockedMessage", locked)
        self.assertNotIn('content.subtitle = ""', locked)

    def test_promotion_animations_are_not_capped_at_60hz(self):
        gifts = read("submodules/TelegramUI/Components/PeerInfo/PeerInfoCoverComponent/Sources/PeerInfoGiftsCoverComponent.swift")
        self.assertIn("CAFrameRateRange(minimum: 60.0, maximum: 120.0, preferred: 120.0)", gifts)
        snow = read("submodules/TelegramPresentationData/Sources/BananaSnowView.swift")
        self.assertIn("CAFrameRateRange(minimum: 60.0, maximum: 120.0, preferred: 120.0)", snow)
        self.assertNotIn("maximum: 60.0, preferred: 60.0", snow)


if __name__ == "__main__":
    unittest.main()

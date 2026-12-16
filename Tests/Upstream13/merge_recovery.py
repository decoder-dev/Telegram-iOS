"""Guard restored declarations and fork hooks across the upstream integration."""
import pathlib
import re
import unittest
import importlib.util

ROOT = pathlib.Path(__file__).resolve().parents[2]


def source(path):
    return (ROOT / path).read_text(encoding="utf-8")


class MergeRecoveryTests(unittest.TestCase):
    def test_webrtc_compatibility_check_detects_namespace_change(self):
        spec = importlib.util.spec_from_file_location("webrtc_compat", ROOT / "Tests/Upstream13/webrtc_compat.py")
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)
        engine = "rtc::make_ref_counted rtc::NetworkMonitorFactory"
        self.assertTrue(module.incompatibilities(engine, "namespace webrtc {"))
        self.assertFalse(module.incompatibilities(engine, "namespace rtc {"))
        self.assertFalse(module.incompatibilities("webrtc::make_ref_counted", "namespace webrtc {"))

    def test_audio_session_types_have_one_definition(self):
        sources = ROOT / "submodules/TelegramAudio/Sources"
        files = list(sources.glob("*.swift"))
        for name in ("ManagedAudioSessionType", "AudioSessionPortType", "AudioSessionPort", "AudioSessionOutput", "AudioSessionOutputMode"):
            definitions = [path.name for path in files if re.search(rf"(?m)^public (?:enum|struct) {name}\b", path.read_text(encoding="utf-8"))]
            self.assertEqual(definitions, ["ManagedAudioSessionTypes.swift"], name)

    def test_tgvoip_build_has_unique_target_names(self):
        build = source("submodules/TgVoipWebrtc/BUILD")
        names = re.findall(r'(?m)^\w+\(\s*\n\s*name\s*=\s*["\']([^"\']+)["\']', build)
        self.assertTrue(names)
        self.assertEqual(len(names), len(set(names)), "Duplicate Bazel targets prevent package analysis")

    def test_chat_list_sync_has_both_paths(self):
        fetch = source("submodules/TelegramCore/Sources/State/FetchChatList.swift")
        holes = source("submodules/TelegramCore/Sources/State/Holes.swift")
        for name in ("fetchedFirstLaunchPage", "chatListPageLimit", "fetchChatListAttempt", "resolvedChatListOffset"):
            self.assertRegex(fetch, rf"\bfunc {name}\(")
        self.assertRegex(holes, r"\bfunc writeFetchedChatListPage\(")
        self.assertIn("bananaResetIncomingReadStates(", holes)
        self.assertIn("bananaKeepingPinnedBannedChats(", holes)
        self.assertIn("bananaIsPreservedBannedChat(", holes)

    def test_theme_and_camera_helpers_are_defined(self):
        files = {
            "submodules/TelegramPresentationData/Sources/MakePresentationTheme.swift": ["makeBubblelessPresentationTheme"],
            "submodules/TelegramPresentationData/Sources/PresentationData.swift": ["bubblelessPresentationData"],
            "submodules/TelegramUI/Components/VideoMessageCameraScreen/Sources/VideoMessageCameraLayout.swift": [
                "videoMessageCameraPassesTouchToInputPanel", "videoMessageCameraPreviewClaimsTouch",
                "videoMessageCameraInterfaceOrientation",
            ],
            "submodules/ChatListUI/Sources/ChatListController.swift": [
                "chatListDownloadsState", "chatListMarkAllRecentDownloadsAsSeen", "chatListDownloadsSearchAccessory",
            ],
        }
        for path, names in files.items():
            for name in names:
                with self.subTest(name=name):
                    self.assertRegex(source(path), rf"\bfunc {name}\(")

    def test_statistics_remain_opt_in(self):
        logs = source("submodules/TelegramCore/Sources/State/SynchronizeAppLogEventsOperation.swift")
        self.assertEqual(logs.count("guard ForkTelegramStatisticsSettings.enabled"), 3)
        self.assertRegex(logs, r"\bfunc trimAppLogEvents\(")
        self.assertIn("collectionId: collectionId", logs)


if __name__ == "__main__":
    unittest.main()

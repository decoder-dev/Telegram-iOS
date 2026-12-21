from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[2]


def source(path):
    return (ROOT / path).read_text(encoding="utf8")


class MediaAndThemes(unittest.TestCase):
    def test_simulator_palettes(self):
        script = source("build-system/codemagic-sim-qa.sh")
        ui = source("submodules/TelegramUI/Sources/UITestScreens.swift")
        themes = re.search(r"for theme in ([^;]+); do", script)[1].split()
        self.assertEqual(len(set(themes)), 9)
        for theme in themes:
            self.assertIn(f'case "{theme}": builtin =', ui)
        self.assertIn("trigger: .explicitNone", ui)

    def test_switch_contrast(self):
        def luminance(rgb):
            values = [int(rgb[i:i+2], 16) / 255 for i in (0, 2, 4)]
            return sum(w * (v / 12.92 if v <= .04045 else ((v + .055) / 1.055)**2.4)
                       for v, w in zip(values, (.2126, .7152, .0722)))

        swift = source("submodules/TelegramPresentationData/Sources/MakePresentationTheme.swift")
        def colors(name):
            line = next(line for line in swift.splitlines() if f"let {name} = UIColor(rgb:" in line)
            return re.findall(r"0x([0-9A-Fa-f]{6})", line)

        for name in ("surface", "switchTrack"):
            self.assertEqual(len(colors(name)), 3)
        for pair in zip(colors("surface"), colors("switchTrack")):
            low, high = sorted(map(luminance, pair))
            self.assertGreaterEqual((high + .05) / (low + .05), 3, pair)

    def test_music_preview_is_transient(self):
        music = source("submodules/TelegramCore/Sources/TelegramEngine/Peers/SavedMusic.swift")
        prepare = music.split("public func preparePlayback", 1)[1].split("private func pushState", 1)[0]
        self.assertIn("self.count == nil, self.files.isEmpty, self.pendingMutations.isEmpty", prepare)
        self.assertNotIn("self.files =", prepare)
        self.assertIn("self.previewTrack = nil", music)
        manager = source("submodules/AccountContext/Sources/MediaManager.swift")
        self.assertIn("UInt32(bitPattern: messageId)", manager)

    def test_round_video_tap_uses_player_status(self):
        video = source("submodules/TelegramUI/Components/Chat/ChatMessageInteractiveInstantVideoNode/Sources/ChatMessageInteractiveInstantVideoNode.swift")
        tap = video.split("private func activateVideoPlayback()", 1)[1].split("override", 1)[0]
        self.assertIn("if self.ownsVoicePlayback", tap)
        self.assertNotIn("infoBackgroundNode.alpha", tap)
        self.assertIn("openMessage", tap)

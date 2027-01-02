"""Inventory parser regression: keep candidate semantics, bound attribute backtracking."""
from pathlib import Path
import runpy
import subprocess
import sys
import unittest

SCRIPT = Path(__file__).resolve().parents[2] / "build-system/qa/screen_source_candidates.py"
PATTERNS = runpy.run_path(str(SCRIPT))


class ScreenSourceCandidateTests(unittest.TestCase):
    def test_existing_declaration_grammar(self):
        pattern = PATTERNS["TYPE"]
        examples = {
            "public final class ChatScreen: UIView {}": "ChatScreen",
            "  @MainActor  final class DetailController: Base {}": "DetailController",
            "@a  @b\t\tstruct SettingsSheet<T>: View {}": "SettingsSheet",
            "private struct ProfileOverlay {": "ProfileOverlay",
            "@MainActor final class DetailController: Base {}": "DetailController",
            "class NotAScreenValue {}": None,
            "// class FakeScreen {}": None,
        }
        for source, expected in examples.items():
            with self.subTest(source=source):
                match = pattern.match(source)
                self.assertEqual(match[1] if match else None, expected)

    def test_factory_grammar(self):
        pattern = PATTERNS["FACTORY"]
        for source in ("public static func makeChatScreen(",
                       "@MainActor public func makeChatScreen(",
                       "nonisolated func makeChatScreen("):
            with self.subTest(source=source):
                self.assertEqual(pattern.match(source)[1], "makeChatScreen")

    def test_repeated_attributes_reject_without_backtracking(self):
        # A separate process ensures a regressed regex cannot hang the suite.
        script = (
            "import runpy, sys; "
            "patterns = runpy.run_path(sys.argv[1]); "
            "text = '@0   ' * 5000 + 'not a declaration'; "
            "assert all(patterns[key].match(text) is None for key in ('TYPE', 'FACTORY'))"
        )
        result = subprocess.run(
            [sys.executable, "-c", script, str(SCRIPT)],
            capture_output=True, text=True, timeout=5,
        )
        self.assertEqual(result.returncode, 0, result.stderr)


if __name__ == "__main__":
    unittest.main()

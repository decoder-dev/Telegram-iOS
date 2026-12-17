import importlib.util
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location("select_macos_toolchain", ROOT / "build-system/lean/select_macos_toolchain.py")
TOOLCHAIN = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(TOOLCHAIN)


class LeanToolchainSelection(unittest.TestCase):
    def test_intel_archive_is_pinned(self):
        source = (ROOT / "MODULE.bazel").read_text(encoding="utf-8")
        selected = TOOLCHAIN.select_intel_toolchain(source)
        self.assertIn(TOOLCHAIN.INTEL_ARCHIVE + ".tar.zst", selected)
        self.assertIn(TOOLCHAIN.INTEL_SHA256, selected)
        self.assertNotIn(TOOLCHAIN.ARM_SHA256, selected)
        self.assertIn('strip_prefix = "' + TOOLCHAIN.INTEL_ARCHIVE + '"', selected)

    def test_unexpected_pin_is_rejected(self):
        with self.assertRaises(ValueError):
            TOOLCHAIN.select_intel_toolchain("unexpected module")

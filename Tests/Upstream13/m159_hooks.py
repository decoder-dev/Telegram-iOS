"""Checks for the local hooks in the M159 diagnostic checkout.
Managed media routing is still required before any release.
"""
from pathlib import Path
import sys
import unittest

ROOT = Path(sys.argv.pop(1)).resolve() / 'tgcalls'

class LocalHooks(unittest.TestCase):
    def test_recording_observers(self):
        for name in ('InstanceV2Impl.cpp', 'InstanceV2CompatImpl.cpp', 'InstanceV2ReferenceImpl.cpp'):
            with self.subTest(name=name):
                source = (ROOT / 'v2' / name).read_text(encoding='utf-8')
                self.assertIn('JokerAudioRecorder', source)
                self.assertIn('onCapture(', source)
                self.assertIn('onRender(', source)

    def test_group_and_capture_hooks(self):
        source = (ROOT / 'group/GroupInstanceCustomImpl.cpp').read_text(encoding='utf-8')
        self.assertIn('JokerAudioRecorder', source)
        self.assertIn('onPlayoutFrame', source)
        self.assertTrue((ROOT / 'platform/darwin/CustomExternalCapturer.mm').is_file())

    def test_negotiation_retry(self):
        source = (ROOT / 'v2/ContentNegotiation.cpp').read_text(encoding='utf-8')
        self.assertIn('_pendingOutgoingOffer.reset();\n                _needNegotiation = true;', source)

if __name__ == '__main__':
    unittest.main()

import os
import pathlib
import tempfile
import time
import unittest
import runpy

ROOT = pathlib.Path(__file__).resolve().parents[2]
PRUNE = runpy.run_path(str(ROOT / 'build-system/prune_bazel_caches.py'))


class PruneBazelCaches(unittest.TestCase):
    def test_keeps_newest_files_under_the_budget(self):
        with tempfile.TemporaryDirectory() as tmp:
            older = pathlib.Path(tmp, 'old')
            newer = pathlib.Path(tmp, 'new')
            older.write_bytes(b'a' * 80)
            time.sleep(0.02)
            newer.write_bytes(b'b' * 80)
            remaining, removed = PRUNE['prune'](tmp, 80)
            self.assertEqual(removed, 1)
            self.assertLessEqual(remaining, 80)
            self.assertFalse(older.exists())
            self.assertTrue(newer.exists())

    def test_parse_limit_accepts_bazel_suffixes(self):
        self.assertEqual(PRUNE['parse_limit']('1800M'), 1800 * 1024 ** 2)
        self.assertEqual(PRUNE['parse_limit']('7G'), 7 * 1024 ** 3)

    def test_missing_directory_is_a_noop(self):
        remaining, removed = PRUNE['prune']('/no/such/bazel-cache', 10)
        self.assertEqual((remaining, removed), (0, 0))


if __name__ == '__main__':
    unittest.main()

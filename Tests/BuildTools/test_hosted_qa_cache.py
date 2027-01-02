import importlib.util
import os
from pathlib import Path
import tempfile
import unittest
import re

ROOT=Path(__file__).resolve().parents[2]
loader=importlib.util.spec_from_file_location("hosted_cache",ROOT/"build-system/qa/hosted_cache.py")
cache=importlib.util.module_from_spec(loader)
loader.loader.exec_module(cache)


class HostedQACache(unittest.TestCase):
    def test_prune_removes_oldest_inside_budget(self):
        with tempfile.TemporaryDirectory() as d:
            root=Path(d)/"cache"
            root.mkdir()
            old=root/"old"; new=root/"new"
            old.write_bytes(b"old");new.write_bytes(b"new")
            os.utime(old,(1,1));os.utime(new,(2,2))
            self.assertEqual(cache.sanitize(root,3),3)
            self.assertFalse(old.exists()); self.assertEqual(new.read_bytes(),b"new")

    def test_symlink_and_hardlink_never_mutate_outside(self):
        with tempfile.TemporaryDirectory() as d:
            parent=Path(d); outside=parent/"outside"; outside.mkdir()
            original=outside/"keep";original.write_bytes(b"secret")
            root=parent/"cache";root.symlink_to(outside,target_is_directory=True)
            self.assertEqual(cache.sanitize(root,0),0)
            self.assertFalse(root.is_symlink());self.assertTrue(original.exists())
            (root/"symlink").symlink_to(outside,target_is_directory=True)
            os.link(original,root/"hard")
            self.assertEqual(cache.sanitize(root,100),0)
            self.assertFalse((root/"symlink").exists());self.assertFalse((root/"hard").exists())
            self.assertEqual(original.read_bytes(),b"secret")

    def test_shared_cache_is_bounded_and_never_contains_native_evidence(self):
        expected={"~/banana-bazel-qa-actions","~/banana-bazel-qa-repositories","~/banana-libxray-verified"}
        keys=[]
        for name in ("banana136-native-arm64.yml","banana136-signature-arm64.yml"):
            raw=(ROOT/".github/workflows"/name).read_text()
            self.assertIn("runs-on: macos-26",raw)
            # Parse only the deliberately fixed indentation of the two cache steps;
            # avoid adding PyYAML as a dependency to the existing portable host suite.
            steps=re.findall(r"(?ms)^      - name: ([^\n]+)\n((?:(?!^      - name: ).)*?)(?=^      - name: |\Z)",raw)
            steps=[body for _,body in steps if "uses: actions/cache/" in body]
            self.assertEqual(len(steps),2)
            step_keys=[]
            for body in steps:
                path=re.search(r"(?m)^          path: \|\n((?:            [^\n]+\n)+)",body)
                self.assertIsNotNone(path,body)
                self.assertEqual(set(path.group(1).split()),expected)
                self.assertIn("continue-on-error: true",body)
                self.assertIn("@0057852bfaa89a56745cba8c7296529d2fc39830",body)
                step_keys.append(re.search(r"(?m)^          key: (.+)$",body).group(1))
            self.assertEqual(step_keys[0],step_keys[1])
            keys.append(step_keys[0])
        self.assertEqual(keys[0],keys[1])
        self.assertEqual(sum(cache.LIMITS.values()),(4*1024+256)*1024**2)

    def test_real_unit_result_cache_stays_disabled(self):
        unit=(ROOT/"build-system/codemagic-signature-unit.sh").read_text()
        self.assertEqual(unit.count("--cache_test_results=no"),4)
        new=(ROOT/"build-system/qa/round_native_evidence.py").read_text()
        self.assertIn("--cache_test_results=no",new)
        prepare=(ROOT/"build-system/codemagic-prepare.sh").read_text()
        self.assertIn('banana-libxray-verified/libxray-v26.9.9-apple-cgo.zip',prepare)
        self.assertIn('84a11f0923efb65be7631b3c4cac75bd4351fc13b9cc2394def6af5c1696e9fa',prepare)


if __name__=="__main__":
    unittest.main()

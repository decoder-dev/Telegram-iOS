import importlib.util
from pathlib import Path
import unittest

HERE = Path(__file__).resolve().parent
spec = importlib.util.spec_from_file_location("release_readiness", HERE / "verify_banana_release_readiness.py")
readiness = importlib.util.module_from_spec(spec)
spec.loader.exec_module(readiness)


class BananaReleaseReadiness(unittest.TestCase):
    def test_scope_and_version_validation(self):
        for version in ("13.5", "13.5.99", "12.10.3"):
            self.assertFalse(readiness.version_needs_hold(version))
        for version in ("13.6", "13.6.0", "13.7", "14.0"):
            self.assertTrue(readiness.version_needs_hold(version))
        for version in ("13", "13.6-pre", "", None):
            with self.assertRaises(ValueError):
                readiness.version_needs_hold(version)

    def test_all_candidate_blockers(self):
        b = readiness.blockers(236, "unknown", {}, False)
        self.assertEqual(len(b), 6, b)
        for field in readiness.FLAGS:
            self.assertTrue(any(field in line for line in b), field)

    def test_hold_is_independent_of_flag_and_layer_assertions(self):
        all_flags = dict.fromkeys(readiness.FLAGS, True)
        self.assertEqual(len(readiness.blockers(240, readiness.EXPECTED_SCHEMA_SHA256, all_flags, False)), 1)
        self.assertEqual(readiness.blockers(240, readiness.EXPECTED_SCHEMA_SHA256, all_flags, True), [])
        for field in readiness.FLAGS:
            flags = {**all_flags, field: False}
            self.assertEqual(len(readiness.blockers(240, readiness.EXPECTED_SCHEMA_SHA256, flags, True)), 1)

    def test_ambiguous_or_missing_declaration_fails(self):
        pat = r"^let x = (true|false)$"
        self.assertEqual(readiness.exactly_one(pat, "let x = false", "x"), "false")
        for s in ("let x = expression", "let x = false\nlet x = true", ""):
            with self.assertRaises(ValueError):
                readiness.exactly_one(pat, s, "x")

    def test_workflow_checks_hold_before_publication(self):
        workflow = (HERE.parents[1] / ".github/workflows/build.yml").read_text(encoding="utf-8")
        publish = workflow.split("\n  publish:\n", 1)[1]
        guard = "python3 Tests/BuildTools/verify_banana_release_readiness.py"
        self.assertEqual(publish.count(guard), 1)
        self.assertLess(publish.index(guard), publish.index("gh release "))
        self.assertLess(publish.index(guard), publish.index("Download sideload IPA artifact"))
        self.assertNotIn("continue-on-error:", publish[publish.index("Verify BananaGram release readiness"):publish.index("Download sideload IPA artifact")])


if __name__ == "__main__":
    unittest.main()

import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
HELPER = ROOT / "build-system/qa/native_provider.sh"
COMMIT = "a" * 40


class NativeQAProvider(unittest.TestCase):
    def run_identity(self, env, expected=COMMIT):
        clean = {k:v for k,v in os.environ.items() if not k.startswith(("GITHUB_", "RUNNER_", "CM_", "BANANA_NATIVE_"))}
        clean.update(env)
        return subprocess.run(["bash", "-c", 'set -e; source "$1"; banana_native_identity signature "$2"; printf "%s:%s" "$BANANA_NATIVE_PROVIDER" "$BANANA_NATIVE_BUILD_ID"', "test", str(HELPER), expected], env=clean, text=True, capture_output=True)

    def test_codemagic_exact_identity_preserved(self):
        r = self.run_identity({"CM_BUILD_ID":"fixture-abc123", "CM_COMMIT":COMMIT})
        self.assertEqual(r.returncode,0,r.stderr)
        self.assertEqual(r.stdout,"codemagic:fixture-abc123")

    def test_codemagic_requires_exact_commit_and_id(self):
        for values in ({"CM_BUILD_ID":"fixture", "CM_COMMIT":"b"*40}, {"CM_COMMIT":COMMIT}):
            self.assertNotEqual(self.run_identity(values).returncode,0)

    def test_github_wrong_ref_or_environment_refuses_even_if_cm_present(self):
        base = {"GITHUB_ACTIONS":"true","GITHUB_REPOSITORY":"decoder-dev/Telegram-iOS",
                "GITHUB_REF":"refs/heads/banana-136-native-qa","RUNNER_ENVIRONMENT":"github-hosted",
                "RUNNER_ARCH":"ARM64","GITHUB_SHA":COMMIT,"GITHUB_RUN_ID":"123","GITHUB_RUN_ATTEMPT":"1",
                "GITHUB_WORKFLOW_REF":"decoder-dev/Telegram-iOS/.github/workflows/banana136-signature-arm64.yml@refs/heads/banana-136-native-qa",
                "CM_COMMIT":COMMIT,"CM_BUILD_ID":"must-not-fallback"}
        for field,value in (("GITHUB_REF","refs/heads/main"),("RUNNER_ENVIRONMENT","self-hosted"),("RUNNER_ARCH","X64"),
                            ("GITHUB_REPOSITORY","other/repo"),("GITHUB_SHA","b"*40)):
            result=self.run_identity({**base,field:value})
            self.assertNotEqual(result.returncode,0)
            self.assertNotIn("codemagic:",result.stdout)


if __name__=="__main__":
    unittest.main()

import json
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

    def test_github_fixture_identity_and_receipt_are_provider_specific(self):
        # A shell fixture exercises receipt construction, not a real macOS runner.
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp)
            fake_uname=root/"uname"
            fake_uname.write_text("#!/bin/bash\ncase $1 in -s) echo Darwin;; -m) echo arm64;; *) exit 1;; esac\n")
            fake_uname.chmod(0o755)
            event=root/"event.json"
            event.write_text(json.dumps({"repository":{"full_name":"decoder-dev/Telegram-iOS","private":False}}))
            env={**os.environ,"PATH":str(root)+":"+os.environ["PATH"],"GITHUB_ACTIONS":"true",
                 "GITHUB_REPOSITORY":"decoder-dev/Telegram-iOS","GITHUB_REF":"refs/heads/banana-136-native-qa",
                 "RUNNER_ENVIRONMENT":"github-hosted","RUNNER_ARCH":"ARM64","GITHUB_SHA":COMMIT,
                 "GITHUB_RUN_ID":"123","GITHUB_RUN_ATTEMPT":"2","GITHUB_EVENT_PATH":str(event),
                 "GITHUB_WORKFLOW_REF":"decoder-dev/Telegram-iOS/.github/workflows/banana136-signature-arm64.yml@refs/heads/banana-136-native-qa"}
            command=["bash","-c",'set -e; source "$1"; banana_native_identity signature "$2"; banana_native_provider_receipt "$3" signature "$2"', "test",str(HELPER),COMMIT,str(root)]
            r=subprocess.run(command,env=env,text=True,capture_output=True)
            self.assertEqual(r.returncode,0,r.stderr)
            receipt=json.loads((root/"provider-provenance.json").read_text())
            self.assertEqual(receipt["provider"],"github")
            self.assertEqual(receipt["buildId"],"github-123-2-signature")
            self.assertEqual(receipt["commit"],COMMIT)
            self.assertFalse(receipt["repositoryPrivate"])
            self.assertEqual(receipt["workflowRef"],env["GITHUB_WORKFLOW_REF"])
            event.write_text(json.dumps({"repository":{"full_name":"decoder-dev/Telegram-iOS","private":True}}))
            self.assertNotEqual(subprocess.run(command,env=env,capture_output=True).returncode,0)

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

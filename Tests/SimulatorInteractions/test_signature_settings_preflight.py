"""Host-only policy tests; native Settings and final app proof remain required."""
import json
import os
from pathlib import Path
import tempfile
import unittest
from unittest.mock import MagicMock,patch

# Import exactly as the command-line preflight script does.
import sys
ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/"tools"))
import signature_settings_preflight as preflight


class SignatureSettingsPreflightTests(unittest.TestCase):
    def command(self,out):
        return ["signature_settings_preflight.py","--udid","owned-disposable","--axe","pinned",
                "--output",str(out),"--layout","narrow","--model","SE","--runtime","iOS-26",
                "--commit","a"*40,"--build-id","native-build","--appearance","light"]

    def test_settings_only_result_requires_actual_helper_and_exact_owner(self):
        with tempfile.TemporaryDirectory() as td:
            out=Path(td)
            sim=MagicMock()
            with patch.object(sys,"argv",self.command(out)),patch.dict(os.environ,{"BANANA_QA_CREATED_UDID":"owned-disposable"}),patch.object(preflight,"Simulator",return_value=sim),patch.object(preflight,"signature_enable_reduced_traits") as native:
                self.assertEqual(preflight.main(),0)
            native.assert_called_once_with(sim)
            record=json.loads((out/"result.json").read_text())
            self.assertEqual(record["scope"],"settings-only")
            self.assertNotIn("layoutTraits",record)
        with tempfile.TemporaryDirectory() as td:
            out=Path(td)
            for owner,fail in (("other-device",False),("owned-disposable",True)):
                with patch.object(sys,"argv",self.command(out)),patch.dict(os.environ,{"BANANA_QA_CREATED_UDID":owner}),patch.object(preflight,"Simulator",return_value=MagicMock()),patch.object(preflight,"signature_enable_reduced_traits",side_effect=AssertionError("native failure") if fail else None) as native:
                    with self.assertRaises(AssertionError):
                        preflight.main()
                self.assertEqual(native.call_count,int(fail))
                self.assertFalse((out/"result.json").exists())

    def test_preflight_runs_before_build_and_never_replaces_final_matrix(self):
        main=(ROOT/"build-system/codemagic-sim-qa.sh").read_text()
        child=(ROOT/"build-system/codemagic-signature-settings-preflight.sh").read_text()
        self.assertLess(main.index('qa_stage=signature-settings-preflight'),main.index('qa_stage=prepare'))
        self.assertIn('if [ "$QA_PHASE" = signature ]; then',main)
        self.assertIn('length == 8',main)
        self.assertIn('for layout in narrow tablet; do',main)
        self.assertIn('for layout in narrow tablet; do',child)
        self.assertIn('simctl delete "$owned_udid"',child)
        self.assertNotIn('simctl install',child)
        self.assertIn('456772eeec29cc3a4bcdf7f8fa46dfea39aa5e21350feea027e7e7c2f1c76922',child)

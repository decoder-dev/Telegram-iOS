"""Host driver contracts with synthetic native surfaces, never reported as iOS QA."""
import itertools
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import Mock,patch
from tools import simulator_interactions as qa

# The CI workflow discovers SimulatorInteractions directly from the repo root.
sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "IndependentRelease"))
from test_system_settings_toggle import fixture_png,fixture_tree,fixture_ocr
from system_settings_toggle import verify_toggle_evidence


class SignatureSystemToggleDriverTests(unittest.TestCase):
    def run_driver(self,label,uid,start=False,visual=True,will_enable=True,ambiguous=False,
                   first_transient=False,ocr_offset=False,missing_ocr=False,malformed_ocr=False):
        with tempfile.TemporaryDirectory() as td:
            sim=Mock(udid="disposable",output=Path(td))
            def state():
                return start or (will_enable and sim.tap_at.call_count>0)
            def screen(**_):
                tree=fixture_tree(label,uid,None if visual else ("On" if state() else "Off"))
                if first_transient and sim.screen.call_count<=2:
                    tree[0]["children"][-1]["frame"]["y"]+=60
                return tree
            def simctl(*args,**_):
                self.assertEqual(args[:2],("io","screenshot"))
                Path(args[2]).write_bytes(fixture_png(state(),ambiguous))
            def run(args,**_):
                if args[:2]==["xcrun","swiftc"]:
                    Path(args[-1]).write_bytes(b"mock binary")
                    return ""
                raw=Path(args[1]).read_bytes()
                if malformed_ocr:
                    return "malformed real OCR output"
                observations=fixture_ocr(label,raw)["observations"]
                if missing_ocr:
                    observations=[]
                elif ocr_offset:
                    observations[0]["box"]=[.1,.12,.27,.015]
                return json.dumps(observations)
            sim.screen.side_effect=screen
            sim.simctl.side_effect=simctl
            sim.run.side_effect=run
            clock=itertools.count(0,5)
            with patch.dict(os.environ,{"BANANA_QA_CREATED_UDID":"disposable"}),patch.object(qa.time,"sleep"),patch.object(qa.time,"monotonic",side_effect=lambda:next(clock)):
                no_input_failure=ambiguous or missing_ocr or malformed_ocr or (ocr_offset and label!="Reduce Motion")
                if no_input_failure or not will_enable:
                    with self.assertRaises((ValueError,AssertionError)):
                        qa.signature_system_toggle(sim,label)
                else:
                    # Use smaller monotonic increments for a successful proof.
                    with patch.object(qa.time,"monotonic",side_effect=lambda:0.):
                        qa.signature_system_toggle(sim,label)
            self.assertEqual(sim.tap_at.call_count,0 if start or no_input_failure else 1)
            # No scroll is allowed while an actual matching row is transient
            # or the exact visible label failed to map. These test cases
            # deliberately never exercise ordinary offscreen-list search.
            sim.input.assert_not_called()
            if first_transient or no_input_failure:
                prefix=Path(td)/("native-settings-"+label.lower().replace(" ","-")+"-capture-001")
                for suffix in (".ax-before.json",".png",".ocr.raw.txt",".status.json"):
                    self.assertTrue(prefix.with_suffix(suffix).is_file(),suffix)
                status=json.loads(prefix.with_suffix(".status.json").read_text())
                self.assertIn(status["result"],("error","unsettled"))
                if not malformed_ocr:
                    self.assertTrue(prefix.with_suffix(".ocr.json").is_file())
                    self.assertTrue(prefix.with_suffix(".ax-after.json").is_file())
            if will_enable and not no_input_failure:
                stem=Path(td)/("native-settings-"+label.lower().replace(" ","-"))
                before=stem.with_name(stem.name+"-before")
                verify_toggle_evidence(label,json.loads(before.with_suffix(".json").read_text()),
                    before.with_suffix(".png").read_bytes(),json.loads(stem.with_suffix(".json").read_text()),
                    stem.with_suffix(".png").read_bytes(),json.loads(stem.with_suffix(".state.json").read_text()))

    def test_real_off_only_one_tap_both_setting_routes(self):
        self.run_driver("Reduce Motion","REDUCE_MOTION")
        self.run_driver("Reduce Transparency","actual-ocr-discovered-id")
        self.run_driver("Reduce Transparency","labeled-row",visual=False)

    def test_transient_wrong_geometry_only_observes_and_retains_raw_inputs(self):
        self.run_driver("Reduce Motion","REDUCE_MOTION",first_transient=True)
        self.run_driver("Reduce Transparency","actual-ocr-discovered-id",first_transient=True)

    def test_known_motion_text_is_corroboration_not_unknown_row_pointer(self):
        self.run_driver("Reduce Motion","REDUCE_MOTION",ocr_offset=True)
        self.run_driver("Reduce Transparency","actual-ocr-discovered-id",ocr_offset=True)
        self.run_driver("Reduce Motion","REDUCE_MOTION",missing_ocr=True)
        self.run_driver("Reduce Motion","REDUCE_MOTION",malformed_ocr=True)

    def test_already_enabled_and_ambiguous_never_tap(self):
        self.run_driver("Reduce Motion","REDUCE_MOTION",start=True)
        self.run_driver("Reduce Motion","REDUCE_MOTION",ambiguous=True)

    def test_unconfirmed_after_one_touch_is_terminal(self):
        self.run_driver("Reduce Motion","REDUCE_MOTION",will_enable=False)

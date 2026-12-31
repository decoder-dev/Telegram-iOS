"""Regression for actual native lock setup: sheet-local identity, masked value only."""
from pathlib import Path
import sys
import unittest
from unittest.mock import Mock

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools"))
import simulator_interactions as qa


def node(kind,label,x,y,w,h,**kwargs):
    return dict(type=kind,AXLabel=label,enabled=True,frame=dict(x=x,y=y,width=w,height=h),**kwargs)


def dialog(*,title="Set Chat Password",action="Continue",identifier="archive.password.input",label="Password",value=None,offset=0):
    # Same measured geometry as the actual b042723a native failure, with
    # the stable semantic metadata the corrected real UITextField provides.
    field=node("TextField",label,71,303.333+offset,260,35,AXUniqueId=identifier,AXValue=value)
    button=node("Button",action,205,364.333+offset,140,48)
    return node("Sheet",title,41,172.333+offset,320,256.333,children=[
        node("StaticText",title,71,194.333+offset,260,20.333),
        node("Button","Cancel",57,364.333+offset,140,48),
        field,button
    ])


class SignatureShelfPassword(unittest.TestCase):
    def test_missing_persistent_label_or_id_rejected(self):
        for sheet in (dialog(label=None,value="••••"),dialog(identifier=None,value="••••")):
            self.assertIsNone(qa.signature_password_dialog_controls(sheet,"Set Chat Password","Continue","archive.password.input"))

    def test_empty_and_masked_same_actual_field(self):
        first=dialog(value=None)
        last=dialog(value="••••",offset=-70)
        fields=[qa.signature_password_dialog_controls(t,"Set Chat Password","Continue","archive.password.input")[0] for t in (first,last)]
        self.assertFalse(qa.signature_masked_fixture_password(fields[0]))
        self.assertTrue(qa.signature_masked_fixture_password(fields[1]))
        for a,b in zip(qa.signature_password_field_geometry(first,fields[0]),qa.signature_password_field_geometry(last,fields[1])):
            self.assertAlmostEqual(a,b)
        for invalid in ("", "•••", "•••••", "abcd", "4 bullets"):
            self.assertFalse(qa.signature_masked_fixture_password({"AXValue":invalid}))
        self.assertTrue(qa.signature_masked_fixture_password({"AXValue":"4 characters"}))

    def test_wrong_dialog_or_duplicate_fields_rejected(self):
        self.assertIsNone(qa.signature_password_dialog_controls(dialog(),"Confirm Password","Done","archive.password.confirm"))
        sheet=dialog()
        sheet["children"].append(node("TextField","Password",71,280,260,20,AXUniqueId="archive.password.input"))
        self.assertIsNone(qa.signature_password_dialog_controls(sheet,"Set Chat Password","Continue","archive.password.input"))
        sheet=dialog()
        sheet["children"][-1]["frame"]["y"]=752 # keyboard action cannot satisfy dialog
        self.assertIsNone(qa.signature_password_dialog_controls(sheet,"Set Chat Password","Continue","archive.password.input"))

    def test_real_same_sheet_confirmation_not_keyboard(self):
        first=dialog(title="Confirm Password",action="Done",identifier="archive.password.confirm")
        after=dialog(title="Confirm Password",action="Done",identifier="archive.password.confirm",value="••••")
        sim=Mock(axe="/private/axe",udid="fixture")
        states=iter((first,after))
        def wait(_desc,predicate):
            sheet=next(states)
            self.assertTrue(predicate(sheet))
            return sheet
        sim.wait.side_effect=wait
        qa.signature_enter_shelf_password(sim,"Confirm Password","Done","archive.password.confirm")
        self.assertEqual(sim.tap_at.call_count,2)
        self.assertEqual(sim.run.call_count,1)
        x,y=sim.tap_at.call_args_list[-1].args
        self.assertAlmostEqual(x,275)
        self.assertAlmostEqual(y,388.333)

    def test_input_error_never_exposes_command(self):
        sim=Mock(axe="/private/axe",udid="fixture")
        first=dialog()
        sim.wait.return_value=first
        sim.run.side_effect=RuntimeError("private input command")
        with self.assertRaisesRegex(AssertionError,"^Secure fixture input failed$"):
            qa.signature_enter_shelf_password(sim,"Set Chat Password","Continue","archive.password.input")
        self.assertEqual(sim.run.call_count,1)
        self.assertEqual(sim.tap_at.call_count,1)


if __name__=="__main__":
    unittest.main()

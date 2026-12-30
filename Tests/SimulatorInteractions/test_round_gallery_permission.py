"""Host regressions for narrowly scoped real simulator Photo Library prompt."""
import json
import os
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import Mock, patch

sys.path.insert(0,str(Path(__file__).resolve().parents[2]/"tools"))
import signature_round_gallery_qa as qa

BUNDLE="ph.teleg.Telegrapf"
TITLE='“BananaGram” would like full access to your Photo Library.'
BUTTON={"role":"AXButton","AXLabel":"Allow Full Access","enabled":True,
        "frame":{"x":57,"y":643,"width":288,"height":48}}


class RoundGalleryPhotoPermissionTests(unittest.TestCase):
    def test_actual_prompt_shape_only_for_correct_card(self):
        sheet={"role":"AXSheet","AXLabel":TITLE,"children":[BUTTON]}
        tree=[{"AXUniqueId":"card:"+BUNDLE+":sceneID:"+BUNDLE+"-default"},sheet]
        self.assertIs(qa.photo_permission_button(tree,BUNDLE),BUTTON)
        self.assertIsNone(qa.photo_permission_button(tree,"unrelated.app"))
        self.assertIsNone(qa.photo_permission_button([{"AXUniqueId":"card:"+BUNDLE+":sceneID:x"},dict(sheet,AXLabel="Different permission")],BUNDLE))
        self.assertIsNone(qa.photo_permission_button([sheet],BUNDLE))
        self.assertIsNone(qa.photo_permission_button([tree[0],dict(sheet,children=[dict(BUTTON,enabled=False)])],BUNDLE))

    def test_modern_media_cell_discriminates_stock_photos(self):
        cell={"AXLabel":"Video","AXValue":"0:04, Dec 30, 2026","frame":{"x":0,"y":200,"width":100,"height":100}}
        self.assertTrue(qa.synthetic_video_cell(cell))
        self.assertFalse(qa.synthetic_video_cell(dict(cell,AXLabel="Photo")))
        self.assertFalse(qa.synthetic_video_cell(dict(cell,AXValue="0:40, Dec 30, 2026")))
        self.assertFalse(qa.synthetic_video_cell(dict(cell,AXValue="Recorded 0:04")))

    def test_grant_is_exact_disposable_app_only(self):
        with tempfile.TemporaryDirectory() as d:
            sim=Mock(udid="test-created-udid",bundle_id=BUNDLE,output=Path(d))
            with patch.dict(os.environ,{"BANANA_QA_CREATED_UDID":"different-device"}):
                with self.assertRaises(AssertionError):qa.grant_fixture_photos(sim)
            sim.simctl.assert_not_called()
            with patch.dict(os.environ,{"BANANA_QA_CREATED_UDID":sim.udid}):
                qa.grant_fixture_photos(sim)
            sim.simctl.assert_called_once_with("privacy","grant","photos",BUNDLE)
            marker=json.loads((Path(d)/"photo-permission-grant.json").read_text())
            self.assertEqual(marker["udid"],sim.udid)
            self.assertEqual(marker["bundleId"],BUNDLE)
            self.assertTrue(marker["afterKeychainReset"])

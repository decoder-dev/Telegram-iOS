"""Host regression for the actual native forwarded-row AX representation."""
import sys
from pathlib import Path
import unittest

sys.path.insert(0,str(Path(__file__).resolve().parents[2]/"tools"))
import saved_profile_scroll_qa as qa


class SavedProfileNativeAXTests(unittest.TestCase):
    def test_forwarded_metadata_does_not_mask_actual_message_value(self):
        row={"type":"GenericElement","AXUniqueId":"message.777001.0.72",
             "AXLabel":"Forwarded from: Мария Козлова. Анна Смирнова",
             "AXValue":"Saved scroll item 36\nDec 30, 2026 at 22:17",
             "frame":{"x":45,"y":242,"width":268.3,"height":58}}
        self.assertEqual(qa.saved_row(row),(36,"message.777001.0.72"))
        self.assertTrue(qa.is_saved_row(row))
        self.assertIsNone(qa.saved_row(dict(row,AXUniqueId="message.999999.0.72")))
        self.assertIsNone(qa.saved_row(dict(row,AXValue="")))
        saved={"type":"RadioButton","AXLabel":"Избранное","AXValue":1,
               "frame":{"x":181.3,"y":124,"width":114,"height":40}}
        media={"type":"RadioButton","AXLabel":"Media","AXValue":0,
               "frame":{"x":106.3,"y":124,"width":75,"height":40}}
        self.assertTrue(qa.tab_selected(qa.find_tab([saved,media],qa.SAVED_TAB)))
        self.assertFalse(qa.tab_selected(qa.find_tab([saved,media],qa.MEDIA_TAB)))
        self.assertEqual(set(qa.visible_rows([saved,media,row],402,874)),{36})
        self.assertEqual(qa.visible_rows([dict(saved,AXValue=0),dict(media,AXValue=1),row],402,874),{})
        self.assertEqual(set(qa.visible_rows([dict(saved,AXValue=0),dict(media,AXValue=1),row],402,874,qa.MEDIA_TAB)),{36})

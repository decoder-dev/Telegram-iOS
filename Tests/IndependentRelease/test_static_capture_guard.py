"""Synthetic policy tests; actual Mac OCR is not executed on host."""
import hashlib
import json
from pathlib import Path
import tempfile
import unittest
import zipfile
from static_capture_guard import classify, make_record, inspect_static_guard


class NarrowCaptureGuardTests(unittest.TestCase):
    def test_actual_banner_copy_and_ordinary_localized_nav(self):
        self.assertEqual(classify({"texts":["Ready for Apple Intelligence","Time to experience the new personal","intelligence system."]})["status"],"banner_detected")
        for title in ("Изм.","Соединение…","Обновление...","Чаты","Connecting..."):
            self.assertEqual(classify({"texts":[title,"Поиск"]})["status"],"verified_clean")
        self.assertEqual(classify({"texts":["09:41","Поиск"]})["status"],"needs_visual_review")

    def test_final_actual_hash_binding_and_explicit_unverified_state(self):
        fake=b"synthetic test PNG bytes"
        sha=hashlib.sha256(fake).hexdigest()
        with tempfile.TemporaryDirectory() as td:
            path=Path(td)/"static.zip"
            def verify(record):
                with zipfile.ZipFile(path,"w") as z:
                    z.writestr("commit.txt","synthetic")
                    z.writestr("screens/narrow-chats.png",fake)
                    z.writestr("traits/narrow-chats-capture-guard.json",json.dumps(record))
                return inspect_static_guard(path)
            issues,proof=verify(make_record(sha,1,{"texts":["Изм.","Поиск"]}))
            self.assertFalse(issues);self.assertEqual(proof["status"],"verified_clean")
            issues,proof=verify(make_record(sha,3,{"texts":["Ready for Apple Intelligence"]}))
            self.assertTrue(issues)
            issues,proof=verify(make_record(sha,2,None))
            self.assertFalse(issues);self.assertEqual(proof["status"],"ocr_unavailable")
            issues,_=verify(make_record("a"*64,2,{"texts":["Изм."]}))
            self.assertTrue(issues)

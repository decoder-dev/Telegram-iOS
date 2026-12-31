"""Host regression for QA171's bounded full-case retry (not native evidence)."""
from contextlib import nullcontext
import json
import os
from pathlib import Path
import subprocess
import tempfile
import unittest
from unittest.mock import Mock, call, patch
from tools import simulator_interactions as qa

NAME="light-reply-later-preserves-draft"
FAILURE="ui-test-screen.started did not confirm bookmarks"
PNG_MAGIC=b"\x89PNG\r\n\x1a\n"


def make_checkpoints(output,before="Off",enabled="On",movie=b""):
    for stage,value in (("before",before),("enabled",enabled)):
        stem=output/f"light-reply-later-setting-{stage}"
        stem.with_suffix(".png").write_bytes(PNG_MAGIC)
        stem.with_suffix(".json").write_text(json.dumps([{"AXLabel":"Message Bookmarks with Tags","AXValue":value,
            "role":"AXButton","frame":{"x":16,"y":300,"width":370,"height":52}}]))
    path=output/(NAME+".mp4")
    path.write_bytes(movie)
    return path


class ReplyLaterRecoveryTests(unittest.TestCase):
    def test_first_bookmarks_capture_and_original_preference_required(self):
        with tempfile.TemporaryDirectory() as d:
            out=Path(d)
            movie=make_checkpoints(out)
            sim=Mock(output=out,udid="disposable",reply_later_original_preference=False,reply_later_first_bookmarks_launch=True)
            with patch.dict(os.environ,{"BANANA_QA_CREATED_UDID":"disposable"}):
                self.assertIs(qa.reply_later_first_bookmark_interruption(sim,"light",FAILURE,movie),False)
                self.assertIsNone(qa.reply_later_first_bookmark_interruption(sim,"light","Actual Later bookmark did not appear",movie))
                sim.reply_later_first_bookmarks_launch=False
                self.assertIsNone(qa.reply_later_first_bookmark_interruption(sim,"light",FAILURE,movie))
                sim.reply_later_first_bookmarks_launch=True
                sim.reply_later_original_preference=True
                self.assertIsNone(qa.reply_later_first_bookmark_interruption(sim,"light",FAILURE,movie))
                sim.reply_later_original_preference=False
                movie.write_bytes(b"actual video")
                self.assertIsNone(qa.reply_later_first_bookmark_interruption(sim,"light",FAILURE,movie))
                movie.write_bytes(b"")
                bookmark=out/"light-reply-later-bookmark.png"
                bookmark.write_bytes(PNG_MAGIC)
                self.assertIsNone(qa.reply_later_first_bookmark_interruption(sim,"light",FAILURE,movie))
                bookmark.unlink()
                (out/"light-reply-later-setting-before.png").unlink()
                self.assertIsNone(qa.reply_later_first_bookmark_interruption(sim,"light",FAILURE,movie))
            with patch.dict(os.environ,{"BANANA_QA_CREATED_UDID":"different-device"}):
                self.assertIsNone(qa.reply_later_first_bookmark_interruption(sim,"light",FAILURE,movie))

    def test_missing_marker_alone_cannot_qualify_complete_case_retry(self):
        for capture in (True,False):
            with self.subTest(capture=capture),tempfile.TemporaryDirectory() as d:
                out=Path(d)
                make_checkpoints(out)
                sim=Mock(output=out,udid="disposable",reply_later_original_preference=False,reply_later_first_bookmarks_launch=True)
                sim.recording.return_value=nullcontext()
                def failure(sim):
                    raise RuntimeError(FAILURE)
                failure.__name__="reply_later_preserves_draft"
                if capture:sim.snapshot.side_effect=subprocess.TimeoutExpired(["xcrun","simctl","io","disposable","screenshot","test.png"],60)
                with patch.object(qa,"reply_later_preserves_draft",failure),patch.dict(os.environ,{"BANANA_QA_CREATED_UDID":"disposable"}),patch("builtins.print"):
                    result=qa.run_test(sim,failure,"light","extras:messagesMore")
                self.assertFalse(result["passed"])
                self.assertEqual(result.get("simulator_capture_stalled"),True if capture else None)
                self.assertIs(result.get("reply_later_original_preference"),False if capture else None)

    def test_entire_retry_archives_every_old_checkpoint_and_preserves_second_failure(self):
        with tempfile.TemporaryDirectory() as d:
            out=Path(d)
            make_checkpoints(out)
            extra=out/(NAME+".mp4.sb-temp")
            extra.write_bytes(b"incomplete movie")
            sim=Mock(output=out,udid="disposable")
            first=dict(scenario=NAME,passed=False,failure=FAILURE,simulator_capture_stalled=True,reply_later_original_preference=False)
            second=dict(scenario=NAME,passed=False,failure="actual semantic assertion failed")
            calls=[]
            def run(sim,test,appearance,screen):
                calls.append((test,appearance,screen))
                if len(calls)==1:return first
                self.assertIs(sim.reply_later_restore_preference,False)
                for path in out.glob("light-reply-later-*"):
                    self.assertEqual(path.name,NAME+"-interruption.json")
                self.assertTrue((out/"interrupted"/NAME/extra.name).exists())
                return second
            with patch.object(qa,"run_test",side_effect=run):
                self.assertIs(qa.run_signed_in(sim,qa.reply_later_preserves_draft,"light","extras:messagesMore",True,out),second)
            self.assertEqual(calls,[(qa.reply_later_preserves_draft,"light","extras:messagesMore")]*2)
            sim.seed.assert_called_once_with(archive_gestures=False)
            self.assertIsNone(sim.reply_later_restore_preference)

    def test_replayed_scenario_physically_restores_original_preference_before_new_evidence(self):
        sim=Mock(reply_later_restore_preference=False,appearance="light")
        sim.snapshot.side_effect=RuntimeError("stop after initial real-state capture")
        with patch.object(qa,"ux_next_toggle",side_effect=[True,False]) as toggle:
            with self.assertRaisesRegex(RuntimeError,"stop after initial"):
                qa.reply_later_preserves_draft(sim)
        self.assertEqual(toggle.call_args_list,[call(sim,"Message Bookmarks with Tags",False,hit="control"),call(sim,"Message Bookmarks with Tags")])
        self.assertIs(sim.reply_later_original_preference,False)
        sim.snapshot.assert_called_once_with("light-reply-later-setting-before")

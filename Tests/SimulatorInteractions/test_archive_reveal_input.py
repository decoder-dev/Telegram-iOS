"""Host-only tests for command admission and receipts; no native pass is claimed."""
import io
import tempfile
import unittest
from pathlib import Path
from unittest.mock import Mock, patch

from tools import simulator_interactions as qa


def node(kind,label,x,y,w,h,children=()):
    return {"type":kind,"AXLabel":label,"enabled":True,"frame":{"x":x,"y":y,"width":w,"height":h},
            "children":list(children)}


def tree_with(*nodes):
    return [node("Application","BananaGram",0,0,402,874,nodes)]


class ArchiveRevealInputTests(unittest.TestCase):
    def setUp(self):
        self.target = node("RadioButton","Settings",289,793,88,56)
        self.sim = Mock(axe="pinned-axe",udid="disposable")
        self.sim.run.side_effect = (
            "--step --ax-cache --wait-timeout --verbose",
            "--label --element-type --tap-style --post-delay",
        )

    def test_unique_actual_target(self):
        fake_heading = node("Heading","Settings",0,64,402,40)
        self.assertIs(qa.containment_reveal_target(tree_with(fake_heading,self.target)),self.target)
        for nodes in ((fake_heading,), (self.target,self.target),
                      (node("RadioButton","Settings",289,793,42,56),),
                      (node("RadioButton","Settings",289,100,88,56),),
                      (node("RadioButton","Settings",350,793,88,56),),
                      ({**self.target,"enabled":False},)):
            with self.subTest(nodes=nodes),self.assertRaises(AssertionError):
                qa.containment_reveal_target(tree_with(*nodes))

    def batch(self,receipts=10,summary=10,status=0):
        process=Mock()
        process.stdout=io.StringIO("HID event performed successfully.\n"*receipts
                                   +f"✓ Batch completed successfully ({summary} steps)\n")
        process.wait.return_value=status
        opener=Mock()
        opener.__enter__=Mock(return_value=process)
        opener.__exit__=Mock(return_value=False)
        self.sim.run.side_effect=(
            "--step --ax-cache --wait-timeout --verbose",
            "--label --element-type --tap-style --post-delay",
        )
        return opener

    def test_one_cached_batch_ten_actual_step_requests_and_log(self):
        with tempfile.TemporaryDirectory() as td:
            log=Path(td)/"receipt.log"
            with patch.object(qa.time,"sleep"),patch.object(qa.subprocess,"Popen",return_value=self.batch()) as spawn:
                qa.containment_reveal_batch(self.sim,self.target,log)
            spawn.assert_called_once()
            cmd=spawn.call_args.args[0]
            self.assertEqual(cmd[:9],["pinned-axe","batch","--udid","disposable","--ax-cache","perBatch","--wait-timeout","0","--verbose"])
            self.assertEqual(len(cmd),29)
            self.assertEqual(cmd[9::2],["--step"]*10)
            self.assertEqual(cmd[10::2],["tap --label Settings --element-type RadioButton --tap-style simulator --post-delay 0.08"]*10)
            text=log.read_text()
            self.assertEqual(text.count("HID event performed successfully."),10)
            self.assertIn("host_receipt_gaps_seconds=",text)

    def test_missing_duplicate_or_failed_receipts_fail_without_replay(self):
        for receipts,summary,status in ((9,10,0),(11,10,0),(10,9,0),(10,10,1)):
            with self.subTest(receipts=receipts,summary=summary,status=status),tempfile.TemporaryDirectory() as td:
                log=Path(td)/"receipt.log"
                with patch.object(qa.time,"sleep"),patch.object(qa.subprocess,"Popen",return_value=self.batch(receipts,summary,status)) as spawn:
                    with self.assertRaisesRegex(AssertionError,"ten complete native tap"):
                        qa.containment_reveal_batch(self.sim,self.target,log)
                spawn.assert_called_once()
                self.assertTrue(log.is_file())
                self.assertNotIn("host_receipt_gaps_seconds=",log.read_text())

    def test_unverified_tool_capability_never_sends_input(self):
        self.sim.run.side_effect=("missing flags","--label --element-type --tap-style --post-delay")
        with patch.object(qa.subprocess,"Popen") as spawn,self.assertRaisesRegex(AssertionError,"cached native batch support"):
            qa.containment_reveal_batch(self.sim,self.target,Path("unused"))
        spawn.assert_not_called()


if __name__=="__main__":
    unittest.main()

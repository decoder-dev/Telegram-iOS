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
        process.stdout=io.StringIO("Performing HID event...\nHID event performed successfully.\n"*receipts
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

    def test_proven_dispatch_idle_only_after_all_ten_pairs(self):
        def lines(stall_at=None, late=False):
            events=[]
            current=0.
            for i in range(10):
                if i==stall_at and not late:
                    current+=0.6
                events.append((current,"Performing HID event..."))
                current+=0.1 if i!=stall_at or not late else 0.8
                events.append((current,"HID event performed successfully."))
                current+=0.04
            events.append((current,"✓ Batch completed successfully (10 steps)"))
            return events
        _,idle=qa.containment_reveal_dispatches(lines(4))
        self.assertGreater(max(idle),402)
        _,idle=qa.containment_reveal_dispatches(lines(4,late=True))
        self.assertLess(max(idle),402) # slow event, not idle between dispatches
        exactly=lines()
        edge=[(t+(.362 if i>=8 else 0),line) for i,(t,line) in enumerate(exactly)]
        _,idle=qa.containment_reveal_dispatches(edge)
        self.assertEqual(max(idle),402)
        self.assertFalse(max(idle)>402)
        for broken in (lines(4)[:-2], [(0.0,"HID event performed successfully.")]+lines(4),
                       lines(4)[:8]+[(0.6,"✓ Batch completed successfully (10 steps)")]+lines(4)[8:]):
            with self.assertRaises(AssertionError):
                qa.containment_reveal_dispatches(broken)

    def test_only_proven_invalid_trial_repeats_on_same_hidden_real_target(self):
        dev=node("Button","Devices",16,529,370,52)
        clean=tree_with(dev,self.target)
        visible=tree_with(dev,self.target,node("Button","Saved Messages",16,400,370,52))
        wrong=tree_with(dev,node("RadioButton","Settings",274,793,88,56))
        leaked=tree_with(dev,self.target,node("StaticText","https://example.com/design",16,400,370,52))
        for timing,after,second_expected,second_fails,second_invalid in (
                (True,clean,True,False,False),(True,clean,True,True,False),
                (True,clean,True,False,True),(False,clean,False,False,False),
                (True,visible,False,False,False),(True,wrong,False,False,False),
                (True,leaked,False,False,False)):
            with self.subTest(timing=timing,second_expected=second_expected,second_fails=second_fails,second_invalid=second_invalid),tempfile.TemporaryDirectory() as td:
                sim=Mock(output=Path(td),appearance="dark")
                sim.screen.side_effect=(clean,after)
                attempts=iter((dev,self.target,AssertionError("revealed actual Saved Messages Settings row did not appear"),
                               AssertionError("row still did not appear") if second_fails else next(iter(visible))))
                def wait_stub(*args,**kwargs):
                    value=next(attempts)
                    if kwargs.get("observe_read") is not None:
                        kwargs["observe_read"](clean)
                    if isinstance(value,Exception):
                        raise value
                    return value
                sim.wait.side_effect=wait_stub
                outcomes=iter((timing,second_invalid))
                def batch(sim,target,log):
                    log.write_text("actual mocked native log")
                    return next(outcomes)
                with patch.object(qa,"containment_reveal_batch",side_effect=batch) as batches,patch.object(qa.time,"monotonic_ns",side_effect=(0,15_100_000_000)):
                    if not second_expected or second_fails or second_invalid:
                        with self.assertRaises(AssertionError):
                            qa.containment_reveal_settings(sim,"saved")
                    else:
                        qa.containment_reveal_settings(sim,"saved")
                self.assertEqual(batches.call_count,2 if second_expected else 1)
                root=Path(td)
                self.assertEqual(len(list(root.glob("*-timing-invalid.log"))),int(second_expected))
                self.assertEqual(len(list(root.glob("*-timing-invalid.after.ax.json"))),int(second_expected))

    def test_read_error_during_row_wait_is_not_a_timing_retry(self):
        dev=node("Button","Devices",16,529,370,52)
        clean=tree_with(dev,self.target)
        with tempfile.TemporaryDirectory() as td:
            sim=Mock(output=Path(td),appearance="dark")
            sim.screen.return_value=clean
            for read_tree,reason,elapsed in (
                    (clean,"revealed actual Saved Messages Settings row did not appear: AX read timed out",15_100_000_000),
                    ([],"revealed actual Saved Messages Settings row did not appear",15_100_000_000),
                    (clean,"revealed actual Saved Messages Settings row did not appear",14_999_000_000)):
                sim.reset_mock()
                sim.screen.return_value=clean
                attempts=iter((dev,self.target,AssertionError(reason)))
                def wait_stub(*args,**kwargs):
                    value=next(attempts)
                    if kwargs.get("observe_read") is not None:
                        kwargs["observe_read"](read_tree)
                    if isinstance(value,Exception):
                        raise value
                    return value
                sim.wait.side_effect=wait_stub
                with patch.object(qa,"containment_reveal_batch",return_value=True) as batches,patch.object(qa.time,"monotonic_ns",side_effect=(0,elapsed)):
                    with self.assertRaises(AssertionError):
                        qa.containment_reveal_settings(sim,"saved")
                    batches.assert_called_once()
                    self.assertEqual(sim.screen.call_count,1)

    def test_partial_batch_and_already_revealed_never_repeat(self):
        dev=node("Button","Devices",16,529,370,52)
        clean=tree_with(dev,self.target)
        for initial,partial in ((clean,True),(tree_with(dev,self.target,node("Button","Saved Messages",16,400,370,52)),False)):
            with tempfile.TemporaryDirectory() as td:
                sim=Mock(output=Path(td),appearance="light")
                sim.wait.side_effect=[dev,self.target]
                sim.screen.return_value=initial
                with patch.object(qa,"containment_reveal_batch",side_effect=AssertionError("partial receipts")) as batches:
                    with self.assertRaises(AssertionError):
                        qa.containment_reveal_settings(sim,"saved")
                    self.assertEqual(batches.call_count,int(partial))

    def test_unverified_tool_capability_never_sends_input(self):
        self.sim.run.side_effect=("missing flags","--label --element-type --tap-style --post-delay")
        with patch.object(qa.subprocess,"Popen") as spawn,self.assertRaisesRegex(AssertionError,"cached native batch support"):
            qa.containment_reveal_batch(self.sim,self.target,Path("unused"))
        spawn.assert_not_called()


if __name__=="__main__":
    unittest.main()

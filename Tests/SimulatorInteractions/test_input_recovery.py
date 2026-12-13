import tempfile
import unittest
from pathlib import Path
from unittest.mock import patch

from tools.simulator_interactions import Simulator


class SimulatorInputTests(unittest.TestCase):
    def test_clears_quarantine_and_retries_once(self):
        with tempfile.TemporaryDirectory() as temporary_directory:
            quarantine = Path(temporary_directory) / "axe.sock.quarantine.json"
            quarantine.write_text("{}", encoding="utf-8")
            simulator = Simulator("device", "bundle", "axe", Path(temporary_directory))
            error = RuntimeError(
                "Device input is quarantined; nothing was sent. Check the simulator, then delete "
                f"{quarantine} to allow input again."
            )
            with patch.object(Simulator, "run", side_effect=[error, "sent"]) as run:
                result = simulator.input("tap", "-x", "10", "-y", "20")
            self.assertEqual(result, "sent")
            self.assertEqual(run.call_count, 2)
            self.assertFalse(quarantine.exists())

    def test_does_not_repeat_input_that_may_have_been_sent(self):
        with tempfile.TemporaryDirectory() as temporary_directory:
            simulator = Simulator("device", "bundle", "axe", Path(temporary_directory))
            error = RuntimeError("Input stopped. Some input may have been sent; it was not repeated.")
            with patch.object(Simulator, "run", side_effect=error) as run:
                result = simulator.input("tap", "-x", "10", "-y", "20")
            self.assertEqual(result, "")
            run.assert_called_once()

    def test_continues_from_a_verified_partial_text_prefix(self):
        simulator = Simulator("device", "bundle", "axe", Path("."))
        observations = ({"AXValue": "start "}, {"AXValue": "start Reply "}, {"AXValue": "start Reply draft"})
        with patch.object(simulator, "wait", side_effect=observations), patch.object(simulator, "input") as send:
            simulator.type_append(lambda node: True, "Reply draft")
        self.assertEqual([invocation.args for invocation in send.call_args_list], [
            ("type", "Reply draft"), ("type", "draft"),
        ])

    def test_does_not_repeat_text_when_the_observed_input_is_not_a_prefix(self):
        simulator = Simulator("device", "bundle", "axe", Path("."))
        observations = ({"AXValue": "start"}, {"AXValue": "other"}, AssertionError("unexpected text"))
        with patch.object(simulator, "wait", side_effect=observations), patch.object(simulator, "input") as send:
            with self.assertRaisesRegex(AssertionError, "unexpected text"):
                simulator.type_append(lambda node: True, "Reply draft")
        send.assert_called_once_with("type", "Reply draft")

    def test_ui_test_launch_skips_system_permission_prompts(self):
        with tempfile.TemporaryDirectory() as temporary_directory:
            simulator = Simulator("device", "bundle", "axe", Path(temporary_directory))
            with patch.object(Simulator, "run", return_value="") as run:
                simulator.launch("--ui-test-keep-data", "--ui-test-screen", "chats")
            command = run.call_args.args[0]
            self.assertIn("--ui-test-skip-permission-prompts", command)


if __name__ == "__main__":
    unittest.main()

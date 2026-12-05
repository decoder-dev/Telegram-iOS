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


if __name__ == "__main__":
    unittest.main()

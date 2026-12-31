"""Host policy tests for settled native Signature row geometry (not native run)."""
import sys
from pathlib import Path
import unittest
from unittest.mock import Mock, patch

sys.path.insert(0,str(Path(__file__).resolve().parents[2]/"tools"))
import simulator_interactions as qa


def row(y, label="BananaGram Cream", identifier="studio.theme.3"):
    # Actual 18bb dark failure row was x16/y385.333/w370/h52.
    return {"role":"AXButton","AXLabel":label,"AXUniqueId":identifier,
            "frame":{"x":16,"y":y,"width":370,"height":52}}


class SignatureSettledScrollTests(unittest.TestCase):
    def test_tap_uses_settled_real_row_after_inertial_geometry(self):
        sim=Mock()
        sim.screen.side_effect=[[row(520)],[row(407)],[row(385.333)],[row(385.333)]]
        with patch.object(qa,"ux_next_viewport",return_value=(0,0,402,874)),patch.object(qa.time,"sleep"):
            qa.signature_tap_scroll(sim,"Cream",qa.has_id("studio.theme.3"),direction="earlier")
        sim.tap_at.assert_called_once_with(201,411.333)
        self.assertEqual(sim.screen.call_count,4)

    def test_reject_row_under_chrome_or_bottom_indicator(self):
        self.assertEqual(qa.signature_visible_rows([row(94),row(800),row(385.333)],qa.has_id("studio.theme.3"),402,874),[row(385.333)])
        self.assertFalse(qa.signature_same_row(row(385.333),row(387)))
        self.assertFalse(qa.signature_same_row(row(385.333),row(385.333,identifier="studio.theme.4")))

    def test_reacquire_offscreen_previous_section_without_blind_tap(self):
        sim=Mock()
        sim.screen.side_effect=[[row(60)],[row(385.333)],[row(385.333)]]
        with patch.object(qa,"ux_next_viewport",return_value=(0,0,402,874)),patch.object(qa.time,"sleep"),patch.object(qa,"signature_swipe") as swipe:
            qa.signature_tap_scroll(sim,"Cream",qa.has_id("studio.theme.3"),direction="later")
        swipe.assert_called_once_with(sim,402*.70,874*.36,874*.73)
        sim.tap_at.assert_called_once_with(201,411.333)

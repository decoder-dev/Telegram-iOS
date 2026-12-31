"""Offline regressions for actual native header evidence; no simulated QA pass."""
from pathlib import Path
import sys
import unittest
from unittest.mock import Mock, patch

sys.path.insert(0,str(Path(__file__).resolve().parents[2]/"tools"))
import simulator_interactions as qa


def button(ident,x,y,w,h):
    return dict(type="Button",AXUniqueId=ident,AXLabel=ident,frame=dict(x=x,y=y,width=w,height=h))


class SignatureHeader(unittest.TestCase):
    def test_captured_phantom_target_rejected_before_tap(self):
        # Exact f7f1 light/dark geometry: the Search centre (201,122)
        # actually opened the middle Drafts chip, not the real search.
        screen=[button("search.open",16,100,370,44),button("banana.shelf.drafts",134,118,134,44)]
        with self.assertRaisesRegex(AssertionError,"not clear"):
            qa.settled_search_target(screen)

    def test_reveal_pulls_only_if_absent_then_uses_stable_real_target(self):
        search=[button("search.open",16,116,370,44),button("banana.shelf.drafts",134,170,134,44)]
        s=Mock();s.screen.side_effect=[search[1:],search,search]
        with patch.object(qa,"ux_next_viewport",return_value=(0,0,402,874)),patch.object(qa.time,"sleep"),patch.object(qa,"signature_swipe") as swipe:
            qa.open_chat_list_search(s,"folded Search")
        swipe.assert_called_once();s.tap_at.assert_called_once_with(201,138)

    def test_initial_search_must_not_require_pull(self):
        s=Mock();s.screen.return_value=[]
        with patch.object(qa,"ux_next_viewport",return_value=(0,0,402,874)),patch.object(qa,"signature_swipe") as swipe:
            with self.assertRaises(AssertionError):
                qa.reveal_chat_list_search(s,"initial",allow_pull=False)
        swipe.assert_not_called();s.tap_at.assert_not_called()

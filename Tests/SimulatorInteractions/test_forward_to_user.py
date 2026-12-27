import unittest
from unittest.mock import Mock, patch

from tools import simulator_interactions as qa


class ForwardToUser(unittest.TestCase):
    def test_selects_once_and_requires_the_new_chat_and_loaded_preview(self):
        sim = Mock(appearance="dark")
        with patch.object(qa, "message_actions") as select:
            qa.forward_to_user(sim)
        select.assert_called_once_with(sim)
        self.assertIn((qa.forward_to_user, "chats"), qa.SIGNED_IN_TESTS)
        self.assertEqual(len(sim.tap.call_args_list), 4)
        forward, recipient, close, cancel = [call.args[1] for call in sim.tap.call_args_list]
        self.assertTrue(forward({"AXLabel": "Forward"}))
        self.assertTrue(recipient({"AXLabel": "Виктор Кравцов"}))
        self.assertIs(close, qa.ACCESSORY_CLOSE)
        self.assertTrue(cancel({"AXLabel": "Cancel Forwarding"}))
        title, preview, discard, dismissed = sim.wait.call_args_list
        self.assertFalse(title.args[1]({"AXLabel": "Виктор Кравцов"}))
        self.assertFalse(title.args[1]({"AXUniqueId": "chat.title", "AXLabel": "Мария Козлова"}))
        self.assertTrue(title.args[1]({"AXUniqueId": "chat.title", "AXLabel": "Виктор Кравцов"}))
        self.assertTrue(preview.args[1]({"AXLabel": "Forward Message"}))
        self.assertFalse(preview.args[1]({"AXLabel": "Reply"}))
        self.assertIs(discard.args[1], close)
        self.assertTrue(dismissed.kwargs["absent"])

    def test_no_second_tap_if_destination_never_appears(self):
        sim = Mock(appearance="light")
        sim.wait.side_effect = AssertionError("recipient missing")
        with patch.object(qa, "message_actions"), self.assertRaisesRegex(AssertionError, "recipient missing"):
            qa.forward_to_user(sim)
        self.assertEqual(sim.tap.call_count, 2)

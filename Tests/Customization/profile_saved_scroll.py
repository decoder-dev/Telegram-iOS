"""Exercise the real scroll-chain lock state and its production event wiring."""
import pathlib
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
POLICY = ROOT / "submodules/TelegramUI/Components/CoreList/CoreListDemo/ScrollChainLock.swift"
CONTROLLER = ROOT / "submodules/TelegramUI/Sources/ChatControllerNode.swift"
FIXTURE = ROOT / "submodules/TelegramCore/Sources/Utils/TestOfflineFixture.swift"


class ProfileSavedScrollTests(unittest.TestCase):
    def test_policy(self):
        cases = r"""
var state = ScrollChainLockState()
func step(_ locked: Bool, _ chained: Bool, _ held: Bool, _ moving: Bool,
          _ atTop: Bool, _ returnsToTop: Bool, _ blocks: Bool) {
    let decision = state.decide(isLocked: locked, isChained: chained, isHeld: held,
                                isMoving: moving, isAtTop: atTop)
    precondition(decision.returnsToTop == returnsToTop && decision.blocksScroll == blocks)
}
// Before layout attach, legacy pane is locked. Joining a V2 chain releases
// the disabled trailer immediately without waiting for layout or pin.
step(true, false, false, false, true, false, true)
step(true, true, false, false, true, false, false)
// Drag up, pin, move history, drag back down: never halt a moving trailer.
step(false, true, false, true, true, false, false)
step(false, true, false, true, false, false, false)
step(true, true, false, true, false, false, false)
step(true, true, false, false, true, false, false)
// Leaving a chain while expanded locks; legacy pin change unlocks even
// when geometry is identical.
step(true, false, false, false, false, true, true)
step(false, false, false, false, true, false, false)
// Poll composer hold still wins, and a held history isn't reset.
step(true, true, true, false, false, false, true)
step(true, false, true, false, false, false, true)
step(true, true, false, false, false, true, false)
step(true, true, false, false, false, false, false)
print("Profile history scroll-chain lifecycle passed")
"""
        with tempfile.TemporaryDirectory() as directory:
            main = pathlib.Path(directory) / "main.swift"
            main.write_text(cases, encoding="utf-8")
            binary = pathlib.Path(directory) / "scroll-policy"
            subprocess.run(["swiftc", str(POLICY), str(main), "-o", str(binary)],
                           check=True, timeout=120)
            subprocess.run([str(binary)], check=True, timeout=30)

    def test_all_production_events_use_policy(self):
        source = CONTROLLER.read_text(encoding="utf-8")
        self.assertRegex(source, r"var isScrollingLockedAtTop: Bool = false \{\s+didSet \{\s+if self.isScrollingLockedAtTop != oldValue \{[^}]*self.updateHistoryScrollLock\(\)")
        self.assertRegex(source, r"self.currentListViewLayout = [\s\S]+?self.updateHistoryScrollLock\(\)\s+let navigateButtonsSize")
        self.assertRegex(source, r"if historyScrollHoldUpdated \{\s+self.updateHistoryScrollLock\(\)\s+self.controller\?\.historyScrollIsHeldUpdated\?\(\)")
        policy = source.split("private func updateHistoryScrollLock()", 1)[1].split("static func historyForcesCoreListBackend", 1)[0]
        self.assertIn("engine.onChainMembershipChanged", policy)
        self.assertIn("self?.updateHistoryScrollLock()", policy)
        self.assertIn("self.historyNode.scrollEnabled = !decision.blocksScroll", policy)
        self.assertNotIn("self.historyNode.scrollEnabled = !(self.isScrollingLockedAtTop", source)

    def test_fixture_is_opt_in_real_contact_thread(self):
        source = FIXTURE.read_text(encoding="utf-8")
        fixture = source.split('CommandLine.arguments.contains("--ui-test-profile-saved-scroll")', 1)[1].split("let savedIndexBoundary", 1)[0]
        self.assertIn("for index in 1 ... 36", fixture)
        self.assertIn("MessageId(peerId: me.id, namespace: Namespaces.Message.Cloud", fixture)
        self.assertIn("threadId: maria.id.toInt64()", fixture)
        self.assertIn("transaction.addMessages(savedHistory, location: .Random)", fixture)


if __name__ == "__main__":
    unittest.main()

"""Production navigation handoff contract, without claiming native frame timings."""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
COMPONENTS = ROOT / "submodules/TelegramUI/Components"
PROVIDER = COMPONENTS / "NavigationExpansionTransition/Sources/NavigationExpansionProviding.swift"
RENDERER = COMPONENTS / "NavigationExpansionTransition/Sources/NavigationExpansionRendererImpl.swift"
PROFILE = COMPONENTS / "PeerInfo/ProfileScreen/Sources"
COORDINATOR = ROOT / "submodules/Display/Source/NavigationTransitionCoordinator.swift"


class ProfilePopLifecycleTests(unittest.TestCase):
    def test_renderer_propagates_authoritative_outcome(self):
        coordinator = COORDINATOR.read_text()
        self.assertIn("let atTop = (self.transition == .Push) == finished", coordinator)
        self.assertIn("expansion.end(atTop: atTop)", coordinator)
        self.assertIn("self.destination.returnExpansionDestination(atTop: atTop)", RENDERER.read_text())
        # Legacy and bot widget providers retain their existing implementation.
        self.assertRegex(PROVIDER.read_text(),
                         r"public extension NavigationExpansionDestinationProviding \{\s+func returnExpansionDestination\(atTop: Bool\) \{\s+self.returnExpansionDestination\(\)")
        self.assertIn("returnExpansionDestination(atTop: atTop)", (PROFILE / "ProfileExpansionDestination.swift").read_text())

    def test_offscreen_loan_restores_views_but_skips_expensive_work(self):
        source = (PROFILE / "ProfileScreenComponent.swift").read_text()
        body = source.split("func returnExpansionDestination(atTop: Bool)", 1)[1]
        restore, visible = body.split("guard atTop else", 1)
        for operation in ("self.photoView.returnTail()", "home.view.removeFromSuperview()",
                          "superview.insertSubview(home.view", "home.view.frame = home.frame",
                          "self.expansionHomes = []", "self.isLentToExpansion = false",
                          "self.loanStoppedHeldMotion = false", "self.hasOffscreenExpansionReturn = !atTop"):
            self.assertIn(operation, restore)
        self.assertNotIn("self.state?.updated", restore)
        self.assertNotIn("self.core.resumeMotionAfterLoan", restore)
        self.assertNotIn("landOrbitIntro()", restore)
        self.assertIn("self.state?.updated", visible)
        self.assertIn("self.core.resumeMotionAfterLoan", visible)
        self.assertIn("landOrbitIntro()", visible)
        self.assertIn("self.isLentToExpansion || self.hasOffscreenExpansionReturn || self.rowsInMenu", source)
        self.assertRegex(source, r"func restoreOffscreenExpansionReturnIfNeeded\(\) \{\s+guard self.hasOffscreenExpansionReturn")

    def test_decorative_work_pauses_and_resumes_without_playback_change(self):
        source = (PROFILE / "ProfileScreen.swift").read_text()
        disappear = source.split("override public func viewWillDisappear", 1)[1].split("override public func viewWillAppear", 1)[0]
        appear = source.split("override public func viewWillAppear", 1)[1].split("private var orbitIntroOpen", 1)[0]
        self.assertIn("self.pageView?.setGiftOrbitsVisible(false)", disappear)
        self.assertIn("self.pageView?.setGiftOrbitsVisible(true)", appear)
        self.assertIn("self.pageView?.restoreOffscreenExpansionReturnIfNeeded()", appear)
        self.assertRegex(source, r"guard !self.isDisappearing else \{\s+self.needsGiftOrbitsUpdateOnAppearance = true")
        self.assertRegex(source, r"if self.needsGiftOrbitsUpdateOnAppearance \{\s+self.updateGiftOrbits\(\)")


if __name__ == "__main__":
    unittest.main()

"""Source guards for real V2 / legacy settings parity, lifecycle and accessibility.
These tests are portable assertions of production wiring, NOT a native simulator run."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]
V2 = ROOT / "submodules/TelegramUI/Components/ChatList/ChatListV2Screen/Sources"
LEGACY = ROOT / "submodules/ChatListUI/Sources/ChatListControllerNode.swift"

def read(name):
    return (V2 / name).read_text()

def body(source, start, stop):
    return source.split(start, 1)[1].split(stop, 1)[0]

class ChatListHIGLifecycle(unittest.TestCase):
    def test_both_renderers_hide_folder_unread_badge_and_its_ax_value(self):
        legacy = LEGACY.read_text()
        v2 = read("ChatListV2ScreenFolders.swift")
        for source, condition, value in (
            (legacy, "if unread.value != 0 && !self.folderUnreadCountsHidden {", "VoiceOver_Chat_UnreadMessages"),
            (v2, "if unread.value != 0 && !hideFolderUnreadCount {", "VoiceOver_Chat_UnreadMessages"),
        ):
            clause = body(source, condition, "}")
            self.assertIn("badge = HorizontalTabsComponent.Tab.Badge", clause)
            self.assertIn("accessibilityValue =", clause)
            self.assertIn(value, clause)
        self.assertIn("map { ($0.bottomChatFoldersEnabled, $0.hideFolderUnreadCount) }", legacy)
        self.assertIn("self.folderUnreadCountsHidden = hideUnread", legacy)
        self.assertIn("self.lastFolderBadgeHidden = hideFolderUnreadCount", v2)
        appearing = body(read("ChatListV2Screen.swift"), "override public func viewDidAppear", "override public func viewWillDisappear")
        self.assertIn("self.lastFolderBadgeHidden != ForkExtrasHotFlags.hideFolderUnreadCount", appearing)
        self.assertIn("self.headerContentUpdated(transition: .immediate)", appearing)

    def test_unread_exit_panel_exists_even_without_multiple_folders(self):
        source = read("ChatListV2ScreenFolders.swift")
        panels = body(source, "func headerPanels()", "public func navigateToFolder")
        self.assertEqual(panels.count('key: "unreadOnly"'), 1)
        self.assertLess(panels.index('key: "unreadOnly"'), panels.index("guard let folders = self.shared.folders, folders.tabEntries.count > 1"))
        self.assertIn("self?.setIsUnreadOnly(false)", panels)

    def test_story_reveal_respects_reduce_motion_in_both_renderers(self):
        legacy = LEGACY.read_text()
        current = read("ChatListV2ScreenComponent.swift")
        for reveal in (body(legacy, "func scrollToStories(animated: Bool) {", "func containerLayoutUpdated"),
                       body(current, "func scrollToStories(animated: Bool) {", "/// Stories vanished")):
            self.assertIn("let animated = animated && !UIAccessibility.isReduceMotionEnabled", reveal)
            self.assertIn(".immediate", reveal)
        stories = read("ChatListV2ScreenStories.swift")
        self.assertIn("self.didAppearOnce && !UIAccessibility.isReduceMotionEnabled", stories)
        self.assertIn("self.parentIsShown && !UIAccessibility.isReduceMotionEnabled", read("ChatListV2HeaderModel.swift"))

    def test_swipe_camera_option_blocks_both_admission_and_actual_camera_open(self):
        source = read("ChatListV2ScreenComponent.swift")
        for begin,end in (("private func pagerDirections()", "private static func recognizerDirections"),
                          ("let canOpenStoryCamera = chatListV2PagerOpensStoryCamera(", "let hasLiveStream =")):
            clause = body(source, begin, end)
            self.assertIn("storyPostingAvailable:", clause)
            self.assertIn("!component.context.sharedContext.immediateForkExtrasSettings.disableStoryCameraSwipe", clause)
        self.assertIn("screen.storyCameraPanGestureEnded", source)

    def test_hidden_screen_does_not_keep_max_rate_pin_tracking_alive(self):
        source = read("ChatListV2ScreenComponent.swift")
        tracking = body(source, "private func trackPinnedTint(for duration:", "private func stopPinnedTintLink")
        tick = body(source, "private func pinnedTintTick()", "private func pinnedFractionMaybeChanged")
        for clause in (tracking,tick):
            self.assertIn("guard self.isShown, self.window != nil, UIApplication.shared.applicationState == .active", clause)
            self.assertIn("self.stopPinnedTintLink()", clause)
        shown = body(source, "func setIsShown(", "private let rootPreloadItems")
        self.assertIn("if !isShown {", shown)
        self.assertIn("self.stopPinnedTintLink()", shown)
        self.assertIn("self.pinnedTintTracking = ChatListV2LiveTracking()", shown)
        self.assertIn("self.pinnedFractionMaybeChanged(transition: .immediate)", shown)
        deinit = body(source, "deinit {", "private func updateToolbar")
        self.assertIn("self.pinnedTintLink?.invalidate()", deinit)

    def test_pending_search_leaves_no_late_route_and_can_restore_header(self):
        screen = read("ChatListV2Screen.swift")
        disappearance = body(screen, "override public func viewWillDisappear", "override public func viewDidDisappear")
        guard = body(disappearance, "if self.v2SearchDisplayController == nil {", "}")
        self.assertIn("self.searchActivationId &+= 1", guard)
        self.assertIn("self.isActivatingSearch = false", guard)
        search = read("ChatListV2ScreenSearch.swift")
        self.assertIn("let requestedActivationId = self.searchActivationId", search)
        self.assertIn("self.searchActivationId == requestedActivationId", search)
        cleanup = body(search, "defer {", "func isCurrentSearch()")
        self.assertIn("if self.searchActivationId == activation", cleanup)
        self.assertIn("self.v2SearchDisplayController == nil, self.canShowSmartShelf", cleanup)
        self.assertIn("self.headerContentUpdated(transition: .immediate)", cleanup)
        dismiss = body(search, "public func deactivateSearch(animated: Bool)", "self.sideListSelectedTopicIconFileId = nil")
        self.assertIn("if wasActivating, self.canShowSmartShelf", dismiss)
        self.assertIn("self.headerContentUpdated(transition: .immediate)", dismiss)
        self.assertIn("authorizationGeneration(accountId: self.context.account.id.int64, accountPeerId: self.context.account.peerId) == generation", search)

    def test_local_header_options_and_proxy_push_are_not_network_work(self):
        source = read("ChatListV2HeaderModel.swift")
        appearance = body(source, "let headerAppearanceChanges: Signal<Int, NoError>", "let stateAndFilterId")
        self.assertIn("BananaChatListHeader.didChangeNotification", appearance)
        self.assertIn("NotificationCenter.default.removeObserver(observer)", appearance)
        self.assertIn("combineLatest(presentationDataSignal, headerAppearanceChanges)", appearance)
        for clause in ("if isRoot && BananaChatListHeader.current.hidesConnectionStatus",
                       "titleContent.activity = false",
                       "if isRoot && BananaChatListHeader.current.hidesEmojiStatus",
                       "titleContent.peerStatus = nil",
                       "screen.applyStorySubscriptions(raw)",
                       "self.screen?.componentView?.storiesVanished()"):
            self.assertIn(clause, source)
        guard = body(source, 'if let presented = self.presentedProxySettingsController, navigationController.viewControllers.contains(where: { $0 === presented }) {', "}")
        self.assertTrue(source.count("presentedProxySettingsController") >= 3)
        self.assertIn("return", guard)
        self.assertIn("self.presentedProxySettingsController = controller", source)
        self.assertIn("navigationController.pushViewController(controller)", source)

    def test_story_reorder_keeps_first_duplicate_without_repeated_scan(self):
        source = read("ChatListV2ScreenStories.swift")
        ordered = body(source, "func applyStorySubscriptions(", "func allowAutomaticOrder")
        self.assertIn("Dictionary(raw.items.map { ($0.peer.id, $0) }, uniquingKeysWith: { first, _ in first })", ordered)
        self.assertIn("orderedIds.compactMap { firstByPeer[$0] }", ordered)
        self.assertNotIn("raw.items.first(where:", ordered)

if __name__ == "__main__":
    unittest.main()

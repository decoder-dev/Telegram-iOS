"""Donutgram profile / identity switches: settings plumbing, Extras rows and the display hooks."""
import pathlib
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]


def read(path):
    return (ROOT / path).read_text(encoding='utf-8')


SETTINGS = 'submodules/TelegramUIPreferences/Sources/ForkExtrasSettings.swift'
CONTROLLER = 'submodules/SettingsUI/Sources/ForkExtrasController.swift'
PEER_INFO = 'submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/'
FIELDS = ['showChatCreationDate', 'profileIdBotApiFormat', 'showMutualContact', 'hidePremiumStatuses',
          'hideVerification', 'hideGiftButton', 'visualPhoneEnabled']


class DonutProfileFeatures(unittest.TestCase):
    def test_settings_are_declared_defaulted_decoded_and_encoded(self):
        s = read(SETTINGS)
        for field in FIELDS:
            self.assertIn('public var %s: Bool' % field, s)
            self.assertIn('self.%s = false' % field, s)
            self.assertIn('try container.encode(self.%s, forKey: "%s")' % (field, field), s)
        for field in FIELDS:
            if field != 'showMutualContact':
                self.assertIn('self.%s = try container.decodeIfPresent(Bool.self, forKey: "%s") ?? false' % (field, field), s)
        # The mutual-contact row used to ride on Show Profile ID; old blobs keep it.
        self.assertIn('forKey: "showMutualContact") ?? self.showProfileId', s)
        self.assertIn('public var visualPhoneNumber: String', s)
        self.assertIn('try container.decodeIfPresent(String.self, forKey: "visualPhoneNumber") ?? ""', s)

    def test_extras_rows_use_the_assigned_ids_and_are_grouped(self):
        c = read(CONTROLLER)
        for row_id, field in [(1730, 'showChatCreationDate'), (1731, 'profileIdBotApiFormat'), (1732, 'showMutualContact'),
                              (1733, 'hidePremiumStatuses'), (1734, 'hideVerification'), (1735, 'hideGiftButton'),
                              (1736, 'visualPhoneEnabled')]:
            self.assertRegex(c, r'\.appearanceToggle\(%d, .*settings\.%s, \\\.%s\)' % (row_id, field, field))
        self.assertIn('[1739, 1731, 1732, 1730, 1733, 1734, 1980, 1981, 2106]', c)
        self.assertIn('[1740, 1736, 1737, 1738]', c)
        self.assertIn('[1508, 1509, 1735, 54,', c)
        self.assertIn('case .visualPhoneNumber: return 1737', c)
        self.assertIn('.visualPhoneNumber(settings.visualPhoneNumber)', c)
        self.assertIn('updated.visualPhoneNumber = value', c)
        ids = [int(x) for x in re.findall(r'\b(17[3-4]\d)\b', c)]
        self.assertTrue(all(1730 <= i <= 1749 for i in ids))

    def test_profile_rows(self):
        items = read(PEER_INFO + 'PeerInfoProfileItems.swift')
        self.assertIn('forkProfileIdText(peerId: $0.id, botApiFormat: forkExtras.profileIdBotApiFormat)', items)
        self.assertIn('if forkExtras.showMutualContact && !hideDiagnostics, case let .user(user)? = data.peer', items)
        self.assertIn('if forkExtras.showChatCreationDate {', items)
        self.assertIn('creationTimestamp = channel.creationDate', items)
        self.assertIn('creationTimestamp = group.creationDate', items)
        self.assertIn('AnyHashable("fork_creation_date")', items)
        s = read(SETTINGS)
        self.assertIn('return "\\(-1_000_000_000_000 - rawId)"', s)
        self.assertIn('if peerId.namespace == Namespaces.Peer.CloudGroup {', s)

    def test_visual_phone_is_display_only_and_own_only(self):
        s = read(SETTINGS)
        self.assertIn('if accountPeerId == peerId && settings.visualPhoneEnabled {', s)
        for name in ['PeerInfoProfileItems.swift', 'PeerInfoHeaderNode.swift', 'PeerInfoSettingsItems.swift']:
            self.assertIn('forkDisplayedPhone(accountPeerId:', read(PEER_INFO + name), name)
        # The phone action still opens the real number.
        self.assertIn('interaction.openPhone(phone, node, nil, progress)', read(PEER_INFO + 'PeerInfoProfileItems.swift'))

    def test_badge_hiding_is_projected_and_hooked(self):
        holder = read('submodules/TelegramCore/Sources/Arena/BananaIdentityBadges.swift')
        self.assertIn('return peerId != accountPeerId && state.with { $0.hidesPremiumStatuses }', holder)
        self.assertIn('BananaIdentityBadges.update(hidesPremiumStatuses: settings.hidePremiumStatuses, hidesVerification: settings.hideVerification)',
                      read('submodules/TelegramUI/Sources/SharedAccountContext.swift'))
        sites = {
            PEER_INFO + 'PeerInfoHeaderNode.swift': 1,
            'submodules/TelegramUI/Components/ChatTitleView/Sources/ChatTitleView.swift': 1,
            'submodules/TelegramUI/Components/ChatTitleView/Sources/ChatTitleComponent.swift': 1,
            'submodules/ChatListUI/Sources/Node/ChatListItem.swift': 2,
            'submodules/TelegramUI/Components/Chat/ChatMessageBubbleItemNode/Sources/ChatMessageBubbleItemNode.swift': 1,
        }
        for path, count in sites.items():
            source = read(path)
            self.assertEqual(source.count('BananaIdentityBadges.hidesPremiumStatus(peerId:'), count, path)
            self.assertGreaterEqual(source.count('BananaIdentityBadges.hidesVerification'), count, path)
            self.assertNotRegex(source, r'if peer\.isVerified \{', path)

    def test_gift_button(self):
        source = read('submodules/TelegramUI/Sources/ChatInterfaceInputContexts.swift')
        hook = source.index('if context.sharedContext.immediateForkExtrasSettings.hideGiftButton {')
        self.assertLess(hook, source.index('accessoryItems.append(.gift)'))
        self.assertIn('import TelegramUIPreferences', source)




class ProfileMusicDecorationLifecycle(unittest.TestCase):
    SOURCES = "submodules/TelegramUI/Components/PeerInfo/ProfileScreen/Sources/"
    ISLAND = SOURCES + "ProfileMusicIslandView.swift"
    CORE = SOURCES + "PageCore/ProfilePageCore+Music.swift"
    SCREEN = SOURCES + "ProfileScreen.swift"

    @staticmethod
    def body(source, start, end):
        return source.split(start, 1)[1].split(end, 1)[0]

    def assert_visibility(self, island, core, screen):
        visibility = self.body(island, "func setPageVisible(", "func updateStatus(")
        status = self.body(island, "func updateStatus(", "private func applyAccessibility(")
        fill = self.body(island, "private func layoutFill(", "// MARK: - The bars")
        update = self.body(core, "func updateMusicIsland(", "func setGiftOrbitsVisible(")
        core_visibility = core.split("func setGiftOrbitsVisible(", 1)[1]
        self.assertIn("guard self.isPageVisible != visible", visibility)
        self.assertIn("self.isPageVisible = visible", visibility)
        self.assertLess(visibility.index("self.isPageVisible = visible"), visibility.index("self.updateBarsLink()"))
        self.assertIn("self.layoutFill(animated: visible)", visibility)
        self.assertIn("if visible {", visibility)
        self.assertIn("guard self.isPageVisible else", status)
        for store in ("self.session = session", "self.status = status"):
            self.assertIn(store, status)
            self.assertLess(status.index(store), status.index("guard self.isPageVisible else"))
        self.assertLess(status.index("guard self.isPageVisible else"), status.index("self.layoutFill(animated: true)"))
        self.assertIn("guard animated, self.isPageVisible, !self.isHidden, self.window != nil", fill)
        self.assertIn('self.fillLayer.removeAnimation(forKey: "progress")', fill)
        for needle in ("island.setPageVisible(false)", "island.setPageVisible(self.giftOrbitsVisible)", "session: handler.session, status: handler.status"):
            self.assertIn(needle, update)
        self.assertLess(update.index("island.setPageVisible(false)"), update.index("self.departingMusicIslandView = island"))
        self.assertLess(update.index("island.setPageVisible(self.giftOrbitsVisible)"), update.index("self.insertIntoPageContent(island)"))
        self.assertLess(update.index("session: handler.session, status: handler.status"), update.rindex("island.setPageVisible(self.giftOrbitsVisible)"))
        self.assertIn("self.musicIslandView?.setPageVisible(visible)", core_visibility)
        self.assertIn("self.departingMusicIslandView?.setPageVisible(false)", core_visibility)
        self.assertIn("self.musicPulse?.setActive(visible)", core_visibility)
        for method, visible in (("viewWillDisappear", "false"), ("viewWillAppear", "true"), ("viewDidDisappear", "false")):
            lifecycle = self.body(screen, "override public func " + method + "(", "\n    }")
            self.assertIn("self.pageView?.setGiftOrbitsVisible(" + visible + ")", lifecycle)
        for text in (visibility, core_visibility):
            self.assertNotIn("handler?.pause", text)
            self.assertNotIn("stopPlayback", text)

    def assert_clock_and_ax(self, island):
        link = self.body(island, "private func updateBarsLink()", "private func stepBars(")
        step = self.body(island, "private func stepBars(", "override var isHidden")
        ax = self.body(island, "private func applyAccessibility(", "override var accessibilityValue")
        self.assertIn("guard self.isPageVisible, !self.isHidden, self.window != nil else", link)
        self.assertIn("self.barsLink?.invalidate()", link)
        self.assertIn("self.barsLink = nil", link)
        self.assertIn("if UIAccessibility.isReduceMotionEnabled || ProcessInfo.processInfo.isLowPowerModeEnabled", link)
        self.assertLess(link.index("guard self.isPageVisible"), link.index("SharedDisplayLinkDriver.shared.add"))
        self.assertLess(link.index("isLowPowerModeEnabled"), link.index("SharedDisplayLinkDriver.shared.add"))
        self.assertIn("Notification.Name.NSProcessInfoPowerStateDidChange", island)
        self.assertIn("addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in", island)
        self.assertIn("self.decorationObservers.append(token)", island)
        self.assertIn("for observer in self.decorationObservers {", island)
        self.assertIn("NotificationCenter.default.removeObserver(observer)", island)
        self.assertIn("guard self.barsLink != nil, self.isPageVisible, !self.isHidden, self.window != nil else", step)
        self.assertLess(step.index("guard self.barsLink != nil"), step.index("self.barsTime += dt"))
        for needle in ("if self.accessibilityLabel != label", "if self.accessibilityHint != hint", "if self.accessibilityTraits != traits", "self.accessibilityCustomActions?.first?.name != self.showPlaylistLabel"):
            self.assertIn(needle, ax)

    def test_page_visibility_stops_actual_decoration_not_shared_player(self):
        island, core, screen = read(self.ISLAND), read(self.CORE), read(self.SCREEN)
        self.assert_visibility(island, core, screen)
        for old, new in (
            ("guard self.isPageVisible != visible", "guard true"),
            ("guard self.isPageVisible else", "guard true else"),
            ("guard animated, self.isPageVisible, !self.isHidden, self.window != nil", "guard animated"),
        ):
            mutated = island.replace(old, new, 1)
            self.assertNotEqual(mutated, island)
            with self.assertRaises(AssertionError):
                self.assert_visibility(mutated, core, screen)
        for old, new in (
            ("island.setPageVisible(false)", "island.setPageVisible(true)"),
            ("self.musicIslandView?.setPageVisible(visible)", "self.musicIslandView?.setPageVisible(true)"),
            ("self.departingMusicIslandView?.setPageVisible(false)", "self.departingMusicIslandView?.setPageVisible(visible)"),
        ):
            mutated = core.replace(old, new, 1)
            self.assertNotEqual(mutated, core)
            with self.assertRaises(AssertionError):
                self.assert_visibility(island, mutated, screen)

    def test_static_bars_low_power_and_no_repeated_ax_updates(self):
        island = read(self.ISLAND)
        self.assert_clock_and_ax(island)
        for old, new in (
            ("guard self.isPageVisible, !self.isHidden, self.window != nil else", "guard self.window != nil else"),
            ("UIAccessibility.isReduceMotionEnabled || ProcessInfo.processInfo.isLowPowerModeEnabled", "UIAccessibility.isReduceMotionEnabled"),
            ("Notification.Name.NSProcessInfoPowerStateDidChange", "Notification.Name.example"),
            ("object: nil, queue: .main", "object: nil, queue: nil"),
            ("self.decorationObservers.append(token)", "_ = token"),
            ("NotificationCenter.default.removeObserver(observer)", "_ = observer"),
            ("guard self.barsLink != nil, self.isPageVisible", "guard self.isPageVisible"),
            ("if self.accessibilityLabel != label", "if true"),
            ("if self.accessibilityHint != hint", "if true"),
            ("if self.accessibilityTraits != traits", "if true"),
        ):
            mutated = island.replace(old, new, 1)
            self.assertNotEqual(mutated, island)
            with self.assertRaises(AssertionError):
                self.assert_clock_and_ax(mutated)


if __name__ == '__main__':
    unittest.main()

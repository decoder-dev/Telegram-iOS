"""Source wiring contracts only; native Postbox tests exercise the shared policy.

No simulated widget screenshot is accepted as evidence of a real WidgetKit cache
discard. A real already-configured widget lock/refresh recording is still needed.
"""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]
WIDGET = "Telegram/WidgetKitWidget/TodayViewController.swift"
INTENTS = "Telegram/SiriIntents/IntentHandler.swift"
RELOAD = "submodules/TelegramUI/Sources/WidgetDataContext.swift"
POLICY = "submodules/TelegramUIPreferences/Sources/ChatArchiveSettings.swift"
SHARED_CONTEXT = "submodules/TelegramUI/Sources/SharedAccountContext.swift"


class WidgetPrivacyWiring(unittest.TestCase):
    def read(self, file):
        return (ROOT / file).read_text(encoding="utf-8")

    def check_timeline(self, text):
        timeline = text.split("private func getCommonTimeline(", 1)[1].split("/// What the chat widgets show", 1)[0]
        peer_loop = timeline.split("for (peerId, _) in items {", 1)[1]
        guard = "guard !widgetArchiveShouldRedact(transaction: transaction, peerId: id)"
        self.assertIn(guard, peer_loop)
        self.assertLess(peer_loop.index(guard), peer_loop.index("transaction.getPeer(id)"))
        for token in ("getCombinedPeerReadState", "getTopPeerMessageIndex", "makeWidgetDataPeer"):
            self.assertLess(peer_loop.index(guard), peer_loop.index(token))
        self.assertIn("widgetVisibleAccountIds(accountManager: accountManager", timeline)
        self.assertIn("friendsByAccount.filter { visibleAccounts.contains($0.0) }", timeline)
        self.assertIn("peers.filter { currentVisible.contains($0.accountId) }", timeline)
        self.assertGreater(timeline.rindex("if widgetAppIsLocked(rootPath: rootPath)"), timeline.index("currentVisible.contains"))
        self.assertIn("self.privacySensitive()", text)
        self.assertEqual(text.count(".widgetPrivacy(data: data)"), 2)
        privacy = text.split("func widgetPrivacy(data:", 1)[1].split("func widgetBackground(", 1)[0]
        sensitive, safe = privacy.split("case .empty, .preview, .locked:", 1)
        self.assertIn("case .peers:", sensitive)
        self.assertNotIn("unredacted()", sensitive)
        self.assertIn("self.unredacted()", safe)

    def test_configured_widget_rechecks_policy_before_metadata(self):
        self.check_timeline(self.read(WIDGET))

    def check_chooser(self, text):
        first = text.split("func provideFriendsOptionsCollection(for intent: SelectFriendsIntent", 1)[1].split("private final class WidgetIntentHandler", 1)[0]
        second = text.split("private final class WidgetIntentHandler", 1)[1].split("class FriendsIntentHandler", 1)[0]
        for section in (first, second):
            self.assertGreaterEqual(section.count("widgetVisibleAccountIds(accountManager: accountManager"), 2)
            returned = section.split("return combineLatest(accountResults)", 1)[1].split("}).start(next:", 1)[0]
            self.assertIn("widgetVisibleAccountIds(accountManager: accountManager", returned)
            self.assertIn("zip(accounts, accountResults)", returned)
            self.assertIn("currentVisible.contains(account.0.int64)", returned)
            self.assertIn("!widgetArchiveShouldRedact(transaction: transaction, peerId: peer.id)", section)
            root = section.split("transaction.getTopChatListEntries(groupId: .root", 1)[1].split("mapPeersToFriends", 1)[0]
            self.assertIn("!widgetArchiveShouldRedact(transaction: transaction, peerId: peer.id)", root)
        default = second.split("func defaultFriends()", 1)[1]
        self.assertEqual(default.count("widgetVisibleAccountIds(accountManager: accountManager"), 2)
        returned = default.split("return combineLatest(accountResults)", 1)[1].split("}).start(next:", 1)[0]
        self.assertIn("zip(activeAccounts, accountResults)", returned)
        self.assertIn("currentVisible.contains(account.0.int64)", returned)
        recent = default.split("for id in _internal_getRecentPeers(transaction: transaction)", 1)[1].split("mapPeersToFriends", 1)[0]
        self.assertIn("!widgetArchiveShouldRedact(transaction: transaction, peerId: id)", recent)
        self.assertLess(recent.index("!widgetArchiveShouldRedact"), recent.index("transaction.getPeer(id)"))

    def test_widget_picker_uses_same_policy_for_search_root_and_recent(self):
        self.check_chooser(self.read(INTENTS))

    def check_reload(self, text):
        self.assertIn("let accountId: AccountRecordId", text)
        self.assertIn("let peerId: EnginePeer.Id", text)
        self.assertIn("peerIds.map(TelegramEngine.EngineData.Item.Messages.ChatListGroup.init)", text)
        self.assertNotIn("messages.chatList(group: .archive, count: 100)", text)
        self.assertIn("let locked = Set(peerIds.filter { widgetArchiveShouldRedact", text)
        self.assertIn("unavailablePeers.formUnion(peerIds.map", text)
        self.assertIn("projection.restricted.subtracting(self.previousRestrictedPeers)", text)
        self.assertIn("self.previousRestrictedPeers = projection.restricted", text)
        reload = text.split("func requestPrivacyReload()", 1)[1].split("private func performReloadIfNeeded()", 1)[0]
        self.assertIn("self.performReloadIfNeeded()", reload)
        self.assertNotIn("25.0", reload)
        self.assertNotIn("Timer(", reload)
        self.assertIn("if locked {\n                self?.reloadManager.requestPrivacyReload()", text)

    def test_reload_uses_scoped_membership_even_without_top_message(self):
        self.check_reload(self.read(RELOAD))

    def check_app_context(self, text):
        start = text.split("let widgetAccounts = combineLatest(", 1)[1].split("let enableSpotlight", 1)[0]
        self.assertIn("accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.hiddenAccountsSettings])", start)
        self.assertIn("storedVisibleAccountIdsForExtension(entry: sharedData.entries", start)
        self.assertIn("activeAccounts: widgetAccounts", start)
        self.assertIn("accounts.filter { visible.contains($0.id.int64) }", start)
        self.assertNotIn("take(1)", start)
        self.assertNotIn("hiddenAccountsSettings(accountManager:", start)
        # Keep existing Spotlight behavior out of this targeted WidgetKit change.
        self.assertIn("combineLatest(enableSpotlight, visibleAccountContexts", text)

    def test_malformed_hidden_settings_invalidate_cached_widget_projection(self):
        self.check_app_context(self.read(SHARED_CONTEXT))

    def test_policy_fails_closed_and_never_borrows_session_unlock(self):
        text = self.read(POLICY).split("/// Widget timelines and system widget configuration", 1)[1]
        self.assertIn("guard transaction.getState() is AuthorizedAccountState", text)
        self.assertIn("entry.get(ChatArchiveSettings.self) == nil", text)
        self.assertIn("archiveNotificationShouldRedact(transaction: transaction, peerId: peerId)", text)
        self.assertNotIn("ArchiveLockSession", text)
        self.assertIn('entry.strictInt64ArrayFields(named: ["hidden", "owners"], maximumCount: 4096)', text)
        self.assertIn("hiddenIds.count == owners.count", text)
        self.assertIn("hidden.count == hiddenIds.count", text)
        self.assertIn("hidden.isDisjoint(with: owners)", text)
        self.assertIn("return candidates.subtracting(hidden)", text)
        self.assertIn("transaction.getSharedData(ApplicationSpecificSharedDataKeys.hiddenAccountsSettings)", text)
        self.assertNotIn("entry.get(HiddenAccountsSettings.self)", text)

    def test_restricted_array_reader_never_uses_generic_container_coercions(self):
        source = self.read("submodules/Postbox/Sources/PreferencesEntry.swift")
        reader = source.split("func strictInt64ArrayFields(", 1)[1].split("var relatedResources", 1)[0]
        guards = [
            "guard size <= bytes.count - offset else",
            'guard readKey() == "_", read(Int8.self) == ValueType.Object.rawValue',
            "Int(length) == bytes.count - offset",
            "keys.contains(key), fields[key] == nil",
            "count >= 0, Int(count) <= maximumCount",
            "tag == ValueType.Int32Array.rawValue && count == 0",
            "Int(count) <= (bytes.count - offset) / 8",
            "return fields.count == keys.count ? fields : nil",
        ]
        def check(text):
            for expected in guards:
                self.assertIn(expected, text)
            self.assertNotIn("entry.get(", text)
        check(reader)
        for expected in guards:
            with self.assertRaises(AssertionError):
                check(reader.replace(expected, "false"))
        fixtures = self.read("Telegram/SiriIntentsTests/WidgetPrivacyPolicyTests.swift")
        self.assertNotIn('PreferencesEntry("', fixtures)
        self.assertIn("WrongSchema(marker: 1)", fixtures)

    def test_negative_mutations_cannot_silently_remove_protection(self):
        widget = self.read(WIDGET)
        chooser = self.read(INTENTS)
        reload = self.read(RELOAD)
        with self.assertRaises(AssertionError):
            self.check_timeline(widget.replace("guard !widgetArchiveShouldRedact(transaction: transaction, peerId: id),", "guard true,"))
        with self.assertRaises(AssertionError):
            self.check_chooser(chooser.replace("!widgetArchiveShouldRedact(transaction: transaction, peerId: id), ", ""))
        with self.assertRaises(AssertionError):
            self.check_chooser(chooser.replace("currentVisible.contains(account.0.int64)", "true"))
        with self.assertRaises(AssertionError):
            self.check_reload(reload.replace("projection.restricted.subtracting(self.previousRestrictedPeers)", "projection.restricted"))
        with self.assertRaises(AssertionError):
            self.check_app_context(self.read(SHARED_CONTEXT).replace("activeAccounts: widgetAccounts", "activeAccounts: visibleAccountContexts"))


if __name__ == "__main__":
    unittest.main()

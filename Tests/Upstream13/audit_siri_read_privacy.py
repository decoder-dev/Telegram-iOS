"""Source contracts only: actual native disposable-Postbox XCTests remain required."""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[2]
MESSAGES = ROOT / "Telegram/SiriIntents/IntentMessages.swift"
HANDLER = ROOT / "Telegram/SiriIntents/IntentHandler.swift"
TESTS = ROOT / "Telegram/SiriIntentsTests/UnreadMessagesScanTests.swift"


class SiriReadPrivacyWiring(unittest.TestCase):
    def check_peer_gate(self, text):
        gate = text.split("private func siriReadPeerPermitted(", 1)[1].split("/// Do not construct", 1)[0]
        for required in (
            "state.peerId == accountPeerId",
            "unreadMessagesIncludePeer(peerId)",
            "entry.get(ChatArchiveSettings.self) == nil",
            "!archiveNotificationShouldRedact(transaction: transaction, peerId: peerId)",
        ):
            self.assertIn(required, gate)
        self.assertNotIn("ArchiveLockSession", gate)

    def check_scan(self, text):
        scan = text.split("func unreadMessages(views:", 1)[1].split("struct CallRecord", 1)[0]
        self.assertLess(scan.index("siriUnreadAllowedPeerIds("), scan.index("views.history("))
        self.assertIn("for (peerId, readState) in candidates where allowed.contains(peerId)", scan)
        self.assertIn("guard unreadMessagesIncludePeer(peerId), !entryData.isRemovedFromTotalUnreadCount", scan)
        self.assertIn("Signal<[MessageId], NoError>", scan)
        self.assertIn("return entry.message.id", scan)
        self.assertNotIn("messageWithTelegramMessage", scan)
        self.assertIn("siriMessagesForPublication(postbox: views.postbox", scan)
        self.assertIn("ids: results.flatMap { $0 }, requireUnread: true", scan)
        self.assertNotIn(r"\(peerId)", scan)
        self.assertNotIn(r"\(readState", scan)
        self.assertNotIn(r"\(entry.message", scan)

    def check_publication(self, text):
        fn = text.split("func siriMessagesForPublication(", 1)[1].split("func getMessages(", 1)[0]
        self.assertIn("postbox.transaction { transaction", fn)
        self.assertLess(fn.index("siriReadPeerPermitted(transaction: transaction"), fn.index("transaction.getMessage(id)"))
        self.assertLess(fn.index("transaction.getMessage(id)"), fn.index("messageWithTelegramMessage"))
        self.assertIn("intentMessageIsReadable(telegramMessage", fn)
        self.assertIn("if requireUnread", fn)
        self.assertIn("transaction.getCombinedPeerReadState(id.peerId)", fn)
        self.assertIn("state.states.contains(where: { $0.0 == id.namespace })", fn)
        self.assertIn("!state.isIncomingMessageIndexRead(telegramMessage.index)", fn)
        self.assertIn("transaction.getPeerChatListIndex(id.peerId)?.0 == .root", fn)
        self.assertIn("peer.notificationSettingsPeerId ?? peer.id", fn)
        self.assertIn("!resolvedIsRemovedFromTotalUnreadCount(globalSettings: transaction.getGlobalNotificationSettings()", fn)
        self.assertIn("transaction.getPeerNotificationSettings(id: notificationsPeerId)", fn)
        explicit = text.split("func getMessages(", 1)[1].split("/// Which chats", 1)[0]
        self.assertIn("siriMessagesForPublication", explicit)
        self.assertIn("requireUnread: false", explicit)

    def check_handler(self, text):
        gate = text.split("private func siriReadAccountIsCurrent(", 1)[1].split("/// The first value", 1)[0]
        for required in (
            "isAppLockedFailClosed(rootPath: rootPath)",
            "getCurrentRecords(basePath:",
            "snapshot.currentId == accountId",
            "usableAccountRecordId(snapshot.records.first",
            "transaction.getCurrent(), currentId == accountId",
            "if case .loggedOut = attribute",
            "storedVisibleAccountIdsForExtension(entry: transaction.getSharedData",
        ):
            self.assertIn(required, gate)
        handler = text.split("public func handle(intent: INSearchForMessagesIntent,", 1)[1].split("// MARK: - INSetMessageAttributeIntentHandling", 1)[0]
        checks = [m.start() for m in re.finditer("siriReadAccountPermitted", handler)]
        self.assertEqual(len(checks), 4)
        self.assertLess(checks[0], handler.index("standalonePollDifference"))
        self.assertLess(checks[1], handler.index("let scope = messageSearchScope"))
        self.assertLess(checks[2], handler.index("siriMessagesForPublication"))
        self.assertGreater(checks[3], handler.index("siriMessagesForPublication"))
        self.assertLess(handler.rindex("|> deliverOnMainQueue"), checks[3])
        self.assertIn("}).start(next: { accountId, messages in", handler)
        self.assertLess(handler.index("guard siriReadAccountIsCurrent"), handler.index("response.messages = messages"))
        self.assertIn("guard scanPermitted else { return .fail(.generic) }", handler)
        self.assertIn("guard stillPermitted else { return .fail(.generic) }", handler)
        self.assertIn("messages.filter { !excludedIdentifiers.contains($0.identifier) }", handler)
        self.assertIn("return _internal_getNotificationRequestMessageId(transaction: transaction, requestIdentifier: requestIdentifier)", handler)
        self.assertIn("let ids = candidates.compactMap { MessageId(string: $0.identifier) }", handler)
        self.assertIn("requireUnread: requireUnread", handler)
        self.assertNotIn(r"\(ids)", handler)
        self.assertNotIn(r"\(intent.notificationIdentifiers", handler)

    def test_peer_gate_does_not_borrow_session_or_malformed_default(self):
        self.check_peer_gate(MESSAGES.read_text())

    def test_history_scan_is_pre_authorized_and_returns_ids_only(self):
        self.check_scan(MESSAGES.read_text())

    def test_fresh_publication_rechecks_peer_and_read_state(self):
        self.check_publication(MESSAGES.read_text())

    def test_account_permission_brackets_poll_scan_and_publication(self):
        self.check_handler(HANDLER.read_text())

    def test_actual_fixture_observes_requested_history_and_stale_authority(self):
        suite = TESTS.read_text()
        for required in (
            "func testProtectedRootAndSavedAreExcludedBeforeHistoryAndReadAloud()",
            "XCTAssertEqual(requested.with { $0 }, [self.bob.id])",
            "func testFinalPublicationReauthorizesAfterPeerLockedDuringScan()",
            "func testMalformedProtectionAndWrongAccountFailClosed()",
            "PreferencesEntry(WrongSchema())",
            "func testExternalProtectionWriteInvalidatesCachedExtensionPreferences()",
            "sharedBasePath: self.store.basePath, isMainProcess: false",
            "widgetArchiveShouldRedact(transaction: $0, peerId: self.alice.id)",
            "assertVisible(true) // caches the absent policy",
            "assertVisible(true) // invalidates the cached protected hit too",
            "withUpdatedMuteState(.muted(until: Int32.max))",
        ):
            self.assertIn(required, suite)

    def test_external_transaction_invalidation_drops_cached_entries_and_misses(self):
        table = (ROOT / "submodules/Postbox/Sources/PreferencesTable.swift").read_text()
        clear = table.split("override func clearMemoryCache()", 1)[1].split("override func beforeCommit()", 1)[0]
        self.assertIn("self.updatedEntryKeys.isEmpty", clear)
        self.assertIn("self.cachedEntries.removeAll()", clear)
        self.assertIn("self.cachedEntries.filter { self.updatedEntryKeys.contains($0.key) }", clear)
        fixture = (ROOT / "Telegram/SiriIntentsTests/TestPostbox.swift").read_text()
        self.assertIn("self.basePath = sharedBasePath ??", fixture)
        self.assertIn("isMainProcess: isMainProcess", fixture)
        self.assertIn("useCopy: false", fixture)
        self.assertIn("useCaches: false", fixture)
        self.assertIn("if self.ownsPath", fixture)

    def test_mutation_rejects_removed_gates(self):
        messages = MESSAGES.read_text()
        handler = HANDLER.read_text()
        with self.assertRaises(AssertionError):
            self.check_peer_gate(messages.replace("state.peerId == accountPeerId", "true"))
        with self.assertRaises(AssertionError):
            self.check_scan(messages.replace("where allowed.contains(peerId)", ""))
        with self.assertRaises(AssertionError):
            self.check_publication(messages.replace("!state.isIncomingMessageIndexRead(telegramMessage.index)", "true"))
        with self.assertRaises(AssertionError):
            self.check_handler(handler.replace("guard stillPermitted else { return .fail(.generic) }", ""))


if __name__ == "__main__":
    unittest.main()

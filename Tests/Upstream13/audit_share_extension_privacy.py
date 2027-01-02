"""Source wiring only. Real native Share extension presentation, challenge and send remain required."""
from pathlib import Path
import unittest

ROOT = Path(__file__).resolve().parents[2]
EXT = ROOT / "submodules/TelegramUI/Components/ShareExtensionContext/Sources/ShareExtensionContext.swift"
SCREEN = ROOT / "submodules/TelegramUI/Components/ShareScreen/Sources/ShareScreen.swift"
PREF = ROOT / "submodules/TelegramUIPreferences/Sources/ChatArchiveSettings.swift"
LOCK = ROOT / "submodules/AppLockState/Sources/AppLockState.swift"
ITEMS = ROOT / "submodules/ShareItems/Sources/ShareItems.swift"
COORDINATOR = ROOT / "submodules/TelegramUI/Components/ShareScreen/Sources/ShareScreenSendCoordinator.swift"

class SharePrivacyWiring(unittest.TestCase):
    def check_accounts(self, src, prefs):
        gate = src.split("private func shareVisibleAccounts", 1)[1].split("private final class ShareExtensionAuthorization", 1)[0]
        self.assertIn("transaction.getCurrent(), current == expectedPrimary", gate)
        self.assertIn("sharePresentationSnapshot(basePath:", gate)
        self.assertIn("transaction.getAccessChallengeData() == snapshot.challenge", gate)
        self.assertIn("transaction.getFreshSharedData(ApplicationSpecificSharedDataKeys.hiddenAccountsSettings)", gate)
        self.assertIn("records: snapshot.records", gate)
        policy = prefs.split("public func shareExtensionVisibleAccountIds", 1)[1]
        self.assertIn("currentId == expectedPrimary", policy)
        self.assertIn("if case .loggedOut = attribute", policy)
        self.assertIn("storedVisibleAccountIdsForExtension", policy)
        self.assertIn("visible.contains(expectedPrimary.int64) ? visible : []", policy)
        data = src.split("let accountData: Signal", 1)[1].split("let applicationInterface:", 1)[0]
        self.assertLess(data.index("guard visible.contains(expectedPrimary.int64)"), data.index("makeTempContext"))
        self.assertIn("primary.account.id == expectedPrimary", data)
        self.assertIn("currentVisible.contains(expectedPrimary.int64)", data)
        self.assertNotIn("accountContext.account.id != primary.account.id", data)
        self.assertIn("candidates.union([self.primary.int64]).intersection(self.admittedAccounts)", src)

    def check_targets(self, src):
        auth = src.split("func candidateIds(account:", 1)[1].split("private final class ShareControllerExtensionEnvironment", 1)[0]
        self.assertIn("shareArchiveCandidatePolicy(transaction: transaction, accountPeerId: account.accountPeerId)", auth)
        self.assertIn("requested.isSubset(of: $0)", auth)
        self.assertIn("shareArchiveCandidateIds(transaction: transaction", auth)
        self.assertGreaterEqual(auth.count("self.visibleAccounts(candidates: [id])"), 2)
        self.assertIn("state.peerId == accountPeerId", PREF.read_text().split("public func shareArchiveCandidatePolicy", 1)[1])
        self.assertIn("getPeerChatListInclusion(id, fresh: true)", PREF.read_text())
        send = src.split("let sentItems:", 1)[1].split("let extensionItems", 1)[0]
        self.assertLess(send.index("authorization.permits"), send.index("sentShareItems("))
        self.assertIn("guard !peerIds.isEmpty, !contents.isEmpty", send)
        self.assertIn("donateAfterAuthorizedSend", send)
        self.assertLess(send.index("|> then(.single(.done))"), send.index("donateAfterAuthorizedSend"))
        prepare = src.split("let shareController = ShareScreen", 1)[1].split("shareController.presentationArguments", 1)[0]
        self.assertLess(prepare.index("authorization.permits"), prepare.index("preparedShareItems("))
        self.assertIn("authorizePeers:", prepare)
        self.assertIn("requireExplicitShareDone(authorization.permits", prepare)
        self.assertIn("guard !preparationFinished.with({ $0 }) else { return false }", prepare)
        self.assertIn("return !preparationFinished.swap(true)", prepare)
        self.assertIn("authorizePeer: { peerId in", send)
        self.assertIn("authorization.permits(account: account, peerIds: [peerId], threadIds: threadIds)", send)

    def check_sequential_and_coordinator(self, src, coordinator):
        gate = src.split("func authorizedShareRecipient<T>", 1)[1].split("public func sentShareItems", 1)[0]
        self.assertLess(gate.index("return Signal { subscriber in"), gate.index("authorizePeer(peerId)"))
        self.assertLess(gate.index("guard permitted else"), gate.index("return start()"))
        self.assertIn("|> then(.single(nil))", gate)
        self.assertIn("|> map { $0 == true }", gate)
        send = src.split("public func sentShareItems", 1)[1]
        self.assertIn("peerSignals |> then(confirmedShareRecipient(peerId: peerId, authorizedShareRecipient(peerId: peerId", send)
        self.assertIn("return standaloneSendEnqueueMessages(", send)
        self.assertIn("authorizeOperation: { authorizePeer(peerId) }", send)
        self.assertLess(send.index("authorizedShareRecipient(peerId:"), send.index("return standaloneSendEnqueueMessages("))
        self.assertIn("self.disposable.set((authorize(())", coordinator)
        self.assertIn("|> mapToSignal { values in authorize(values) }", coordinator)
        self.assertIn("externalAuthorizationRejected?()", coordinator)
        self.assertIn("self.externalAuthorization == nil ? peer.compactDisplayTitle : nil", coordinator)

    def check_lock(self, src, lock):
        self.assertIn("matchesVerifiedChallenge(original: receipt.0", src)
        self.assertIn("receipt.1 == challenge", src)
        self.assertIn("guard accessChallengeData.isLockable", src)
        self.assertIn("if value {\n                            authorization.recordVerifiedChallenge", src)
        self.assertIn("return !hasPasscode", lock)
        self.assertIn("guard hasPasscode, self == original else", lock)
        self.assertIn("case .unreadable: return false", lock)
        self.assertNotIn("appLockContext.unlock()", src)

    def check_chooser(self, screen):
        menu = screen.split("fileprivate func presentAccountMenu", 1)[1].split("private var showsSenderNameOptions", 1)[0]
        self.assertEqual(menu.count("configuration.authorizeAccounts()"), 2)
        self.assertIn("configuration.accounts.filter { visible.contains", menu)
        self.assertIn("currentVisible.contains(original.account.id.int64), currentVisible.contains(account.context.account.id.int64)", menu)
        select = screen.split("fileprivate func select(_ peer:", 1)[1].split("private func selectAuthorized", 1)[0]
        self.assertIn("configuration.authorizePeers(original, Array(ShareScreenState.displayIdentity(peer)))", select)
        self.assertIn("guard permitted else", select)
        self.assertIn("let permitted = externalConfiguration?.authorizePeers(context, [peerId])", screen)
        self.assertIn("guard self.context.account.id == configuration.primaryAccountId", screen)

    def check_import_story(self, src):
        self.assertIn("newContext.account.id == expectedPrimary", src)
        self.assertEqual(src.count("let beginWithPeer: (EnginePeer.Id) -> Void"), 3)
        self.assertEqual(src.count("authorization.permits(account: ShareControllerAppAccountContext(context: context), peerIds: [peerId])"), 3)
        self.assertIn("func checkedImportPeer(_ peerId:", src)
        self.assertEqual(src.count("checkedImportPeer(peer.id)"), 3)
        self.assertIn("authorization.permits(account: importAccount, peerIds: [])", src)
        self.assertIn("guard permitted else { return .single(nil) }", src)
        story = src.split("shareController.shareStory = ", 1)[1].split("cancelImpl =", 1)[0]
        self.assertEqual(story.count("authorization.permits(account: context, peerIds: [])"), 2)
        self.assertIn("if stillPermitted", story)
        self.assertIn("removeItem(atPath: storiesPath)", story)

    def test_current_primary_visible_scope(self):
        self.check_accounts(EXT.read_text(), PREF.read_text())
    def test_peer_gate_before_prepare_send_and_donation(self):
        self.check_targets(EXT.read_text())
    def test_sequential_recipient_gate_and_protected_error_ui(self):
        self.check_sequential_and_coordinator(ITEMS.read_text(), COORDINATOR.read_text())
    def test_unlock_receipt_is_local_and_matches_exact_snapshot(self):
        self.check_lock(EXT.read_text(), LOCK.read_text())
    def test_cached_account_menu_and_immediate_target_are_revalidated(self):
        self.check_chooser(SCREEN.read_text())
    def test_import_and_story_paths_have_independent_final_gates(self):
        self.check_import_story(EXT.read_text())
    def test_live_presentation_subroutes_and_actual_rpcs(self):
        root = Path(__file__).resolve().parents[2]
        def load(name): return (root / name).read_text()
        ext = EXT.read_text()
        screen = SCREEN.read_text()
        state = load("submodules/TelegramUI/Components/ShareScreen/Sources/ShareScreenState.swift")
        picker = load("submodules/TelegramUI/Components/ShareScreen/Sources/ShareFilteredPeerPicker.swift")
        core = load("submodules/TelegramCore/Sources/PendingMessages/StandaloneSendMessage.swift")
        story = load("submodules/TelegramUI/Sources/OpenResolvedUrl.swift").split("case let .shareStory(sessionId):",1)[1].split("case let .startAttach(",1)[0]
        self.assertIn("self.presentable(",state)
        self.assertIn("func sharePresentationProjection",state)
        self.assertIn("view?.accessibilityElementsHidden = true",ext)
        self.assertIn("transaction.getFreshPeer(id)",ext)
        self.assertIn("transaction.getFreshPreferencesEntry",PREF.read_text())
        self.assertEqual(ext.count("let controller = importPicker("), 3)
        for token in ("self.epoch == epoch", "ids.isSubset(of: allowed)", "Set(targets).isSubset(of: allowed)", "prefix(150)", "self.table.reloadData()"):
            self.assertIn(token,picker)
        self.assertEqual(ext.count("authorizeImportPeer: { actualId in"), 3)
        imported = load("submodules/TelegramCore/Sources/TelegramEngine/HistoryImport/TelegramEngineHistoryImport.swift")
        self.assertGreaterEqual(imported.count("guard presentationIsCurrent?() ?? true"),6)
        self.assertIn("factory.makeExternalShareGroupController", screen)
        self.assertIn("presentationIsCurrent: { authorization.presentationIsCurrent }", ext)
        self.assertEqual(core.count("standaloneCurrentEffect(isCurrent: presentationIsCurrent"),2)
        self.assertGreaterEqual(core.count("guard presentationIsCurrent?() ?? true"),4)
        self.assertIn("standaloneCurrentEffect(isCurrent: presentationIsCurrent",load("submodules/TelegramCore/Sources/ForumChannels.swift"))
        self.assertIn("ShareStoryHandoff.claim(",story)
        self.assertIn("let epoch = SharePresentationBoundary.storyGeneration",story)
        self.assertIn('storyGeneration(metadataPath: rootPath + "/accounts-metadata") == epoch',story)
        self.assertIn('storyGeneration(metadataPath: rootPath + "/accounts-metadata") == epoch',ext)
        revoke = load("submodules/Postbox/Sources/SharePresentationBoundary.swift").split("public static func invalidate() {",1)[1].split("public final class Observation",1)[0]
        self.assertEqual(revoke.count("PBShareNotifyPost(notification)"),2)
        self.assertLess(revoke.index("PBShareNotifyPost(notification)"),revoke.index("removeItem"))
        self.assertLess(revoke.index("removeItem"),revoke.rindex("PBShareNotifyPost(notification)"))
        self.assertIn("root.proceedWithExternalShareStory(owner: context",story)
        self.assertIn("shareArchiveCandidateIds(transaction: tx",story)
        receiver = load("submodules/TelegramUI/Sources/TelegramRootController.swift")
        self.assertIn("self.context.account === owner.account",receiver)
        self.assertIn("guard presentationIsCurrent?() ?? true else { return }",receiver)

    def test_removing_any_gate_fails_contract(self):
        src = EXT.read_text(); screen = SCREEN.read_text()
        with self.assertRaises(AssertionError):
            self.check_accounts(src, PREF.read_text().replace("visible.contains(expectedPrimary.int64) ? visible : []", "visible"))
        with self.assertRaises(AssertionError):
            self.check_targets(src.replace("requested.isSubset(of: $0)", "true"))
        with self.assertRaises(AssertionError):
            self.check_chooser(screen.replace("configuration.authorizeAccounts()", ".single([])"))
        with self.assertRaises(AssertionError):
            self.check_import_story(src.replace("if stillPermitted", "if true"))

if __name__ == "__main__":
    unittest.main()

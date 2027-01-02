"""Structural checks for the Archive lock entry points. A merge once dropped these silently."""
import pathlib
import re

root = pathlib.Path(__file__).resolve().parents[2]


def read(path):
    return (root / path).read_text(encoding="utf-8")


chat_list = read("submodules/ChatListUI/Sources/ChatListController.swift")
group_selected = chat_list[chat_list.index("mainContainerNode.groupSelected = {"):chat_list.index("mainContainerNode.updatePeerGrouping = {")]
assert "ensureArchiveUnlocked(" in group_selected, "Tapping the Archive row must ask for the password"
preview = chat_list[chat_list.index("case let .groupReference(groupReference):"):]
preview = preview[:preview.index("case let .peer(peerData):")]
assert "ensureArchiveUnlocked(" in preview, "The Archive long-press preview must ask for the password"
assert "ArchiveLockSession.shared.relockedSignal" in chat_list, "An open Archive list must close on relock"
assert "relockArchiveSessionAfterPreview(" in preview, "Closing the Archive preview must lock it again"
leave = chat_list[chat_list.index("private var relocksArchiveOnLeave: Bool {"):]
leave = leave[:leave.index("override public func viewWillLeaveNavigation()") + 400]
assert "case .chatList(groupId: .archive) = self.location" in leave and "relockArchiveSessionIfLeavingArchivedSurface(" in leave, "Leaving the Archive folder must lock it again"
assert chat_list.count("relockArchiveSessionIfLeavingArchivedSurface(leavingController: self") == 2, "Both the leave and the disappear paths must relock the Archive"
settings_items = read("submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoSettingsItems.swift")
assert "archiveProtection" not in settings_items and "Protected Archive" not in settings_items, "The protected Archive is set up only from the Archive's own settings"
assert chat_list.count("markArchiveLockProtected(") >= 1, "Archive settings opened from the Archive must close on relock"

helpers = read("submodules/ChatListUI/Sources/ArchiveLockHelpers.swift")
assert "presentLostArchivePasswordRecovery(" in helpers, "A password no copy can verify must be recoverable"
assert "biometricsDomainState" in helpers, "Face ID unlock must reject a changed biometric enrollment"

keychain = read("submodules/TelegramUIPreferences/Sources/ArchivePasswordKeychain.swift")
assert re.search(r"elapsed = max\(0,", keychain), "A clock moved backwards must not extend the cooldown"
assert "CLOCK_MONOTONIC" in keychain and "lastFailureMonotonic" in keychain, "The cooldown must not be clearable by moving the clock forward"

service = read("Telegram/NotificationService/Sources/NotificationService.swift")
assert "stagedContent.redactLockedArchive(" in service, "Unredacted text must never be staged before the Archive check"


# Hidden accounts (HiddenAccountsSettings): an account with an Archive password hides other signed-in accounts. Every
# way an account is listed, opened or announced goes through the hidden check.
keys = read("submodules/TelegramUIPreferences/Sources/PostboxKeys.swift")
assert "case hiddenAccountsSettings = 24" in keys, "The hidden accounts live in the account manager's shared data"

account_utils = read("submodules/AccountUtils/Sources/AccountUtils.swift")
assert "HiddenAccountsSession.shared.stateSignal" in account_utils and "hiddenState.listing(accountId: accountId)" in account_utils, "The account list must leave hidden accounts out"
assert "hiddenSettings.isHidden(accountId)" in account_utils, "Before the session resolves, the stored settings decide"
assert "accountRecords.append((account, peer, 0))" in account_utils, "A revealed but locked account must not show its unread count"

shared = read("submodules/TelegramUI/Sources/SharedAccountContext.swift")
switch = shared[shared.index("public func switchToAccount(id: AccountRecordId"):shared.index("private func performSwitchToAccount(")]
assert "ensureHiddenAccountUnlocked(context: primary, owner: owner" in switch, "A hidden account opens with its owner's password"
assert "state.revealedOwnerId == ownerId" in switch, "Only the owner's Settings × 10 lets it be opened"
assert "HiddenAccountsSession.shared.unlock(accountId: id.int64, ownerAccountId: ownerId)" in switch
assert "HiddenAccountsSession.shared.updateOwners(" in shared and "policy.isPasswordConfigured || policy.pendingCredentialRevision != nil" in shared and "guard let policy = preference.get(ChatArchiveSettings.self) else { return id.int64 }" in shared, "Unknown/pending owner policy must not expose a hidden account"
assert "HiddenAccountsSession.shared.unlockAccounts(ownerAccountId:" in shared, "Opening the owner's Archive opens what it hides"
assert "state.isLocked(accountId: primary.account.id.int64)" in shared, "A locked hidden account on screen must be left"
assert "$0.0.int64 == ownerId" in shared, "Leaving a hidden account goes back to its owner"
widget_accounts = shared[shared.index("let widgetAccounts ="):shared.index("let enableSpotlight =")]
assert "accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.hiddenAccountsSettings])" in widget_accounts, "Widgets must observe the live persisted hidden-account policy"
assert "storedVisibleAccountIdsForExtension(entry: sharedData.entries[ApplicationSpecificSharedDataKeys.hiddenAccountsSettings], candidates: candidates)" in widget_accounts, "Widgets must use the strict extension policy, not a lenient decoded default"
assert "return accounts.filter { visible.contains($0.id.int64) }" in widget_accounts and "activeAccounts: widgetAccounts" in widget_accounts, "Widgets must receive only accounts allowed by current strict policy"
assert "accounts: combineLatest(enableSpotlight, visibleAccountContexts" in shared, "Spotlight must not index hidden accounts"
assert "updateHiddenAccountsSettings(accountManager: accountManager, { $0 })" in shared, "Entries of signed-out accounts are dropped"

session_source = read("submodules/TelegramUIPreferences/Sources/ChatArchiveSettings.swift")
relock = session_source[session_source.index("public func bindBackgroundRelock("):session_source.index("public func updateChatArchiveSettings(")]
assert "if !inForeground {\n                    HiddenAccountsSession.shared.relock()" in relock, "Hidden accounts close when the app goes to the background"
assert "keepingAccounts(liveAccountIds)" in session_source

assert "hiddenAccounts.isHidden(recordId.int64)" in service and "Account is hidden, showing nothing" in service, "A hidden account's push must show nothing"
assert "ApplicationSpecificSharedDataKeys.hiddenAccountsSettings" in service
app_delegate = read("submodules/TelegramUI/Sources/AppDelegate.swift")
assert "hiddenAccountIsLocked(accountManager: sharedContext.accountManager" in app_delegate, "CallKit must not name the caller of a hidden account"
call_manager = read("submodules/TelegramCallsUI/Sources/PresentationCallManager.swift")
assert "hiddenAccountIsLocked(accountManager: context.sharedContext.accountManager" in call_manager
share = read("submodules/TelegramUI/Components/ShareExtensionContext/Sources/ShareExtensionContext.swift")
share_account_gate = share[share.index("private func shareVisibleAccounts"):share.index("private final class ShareExtensionAuthorization")]
assert "transaction.getFreshSharedData(ApplicationSpecificSharedDataKeys.hiddenAccountsSettings)" in share_account_gate, "The share extension must read the current persisted hidden policy"
assert "shareExtensionVisibleAccountIds(" in share_account_gate and "current == expectedPrimary" in share_account_gate, "Hidden/current account admission must be bound to the expected primary"
share_account_policy = session_source[session_source.index("public func shareExtensionVisibleAccountIds"):]
assert "storedVisibleAccountIdsForExtension" in share_account_policy and "visible.contains(expectedPrimary.int64) ? visible : []" in share_account_policy, "A hidden or unadmitted primary must not yield any account"
share_account_data = share[share.index("let accountData: Signal"):share.index("let applicationInterface:")]
assert share_account_data.index("guard visible.contains(expectedPrimary.int64)") < share_account_data.index("makeTempContext"), "Hidden primary must be refused before temporary account context creation"
assert "currentVisible.contains(expectedPrimary.int64)" in share_account_data, "Current account visibility must be checked after async context creation"

assert "if HiddenAccountsSession.shared.state.hiddenAccountIds.contains(context.account.id.int64)" in helpers, "The app switcher snapshot must not show a hidden account"
assert "passwordPeerId: peerId" in helpers
hide_toggle = helpers[helpers.index("public func setAccountHidden("):helpers.index("public func removeArchivePassword(")]
assert "verifyPassword: true" in hide_toggle, "Showing a hidden account again needs the owner's password"
assert "current.removingOwner(ownerId)" in helpers, "Removing the Archive password shows what it hid"

archive_settings = read("submodules/SettingsUI/Sources/ArchiveSettingsController.swift")
assert "setAccountHidden(context: context, hiddenAccount: hiddenAccount" in archive_settings, "The owner's Archive settings list the other accounts to hide"
assert "if hiddenSettings.isHidden(ownerId) {" in archive_settings, "A hidden account hides nobody"

root_controller = read("submodules/TelegramUI/Sources/TelegramRootController.swift")
assert "HiddenAccountsSession.shared.reveal(ownerAccountId: accountId)" in root_controller, "Settings × 10 reveals the accounts this one hides"

tab_actions = read("submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoSettingsTabActions.swift")
preview = tab_actions[tab_actions.index("func accountContextMenu("):tab_actions.index("var selectedAccount: Account?")]
assert "HiddenAccountsSession.shared.state.isLocked(accountId: id.int64)" in preview, "Long-pressing a locked hidden account must not preview its chats"
switch_row = tab_actions[tab_actions.index("func switchToAccount(id: AccountRecordId)"):tab_actions.index("self.accountsAndPeers.set(.never())")]
assert "HiddenAccountsSession.shared.state.isLocked(accountId: id.int64)" in switch_row, "A cancelled password must not leave the account list frozen"
logout = tab_actions[tab_actions.index("func logoutAccount(id: AccountRecordId)"):tab_actions.index("let presentationData = self.presentationData", tab_actions.index("func logoutAccount(id: AccountRecordId)"))]
assert "ensureHiddenAccountUnlocked(context: self.context, owner: owner" in logout, "Logging out a locked hidden account needs its owner's password"
intents = read("submodules/TelegramIntents/Sources/TelegramIntents.swift")
assert "hiddenAccounts.isHidden(account.id.int64)" in intents, "A hidden account must not donate chats to the share sheet and Siri suggestions"
assert "clearHiddenAccountTraces(context: hiddenAccount)" in hide_toggle, "Hiding an account removes its delivered notifications and donated chats"

# Search, mentions and the share sheet follow the open Archive; notifications, calls and Siri stay strict.
for path in [
    "submodules/ChatListUI/Sources/ChatListSearchListPaneNode.swift",
    "submodules/ChatListSearchRecentPeersNode/Sources/ChatListSearchRecentPeersNode.swift",
    "submodules/TelegramUI/Components/MessageInputPanelComponent/Sources/InputContextQueries.swift",
]:
    text = read(path)
    assert "archiveSearchShouldHide(transaction: transaction," in text, path
    assert "archiveNotificationShouldRedact(transaction: transaction," not in text, path + " must not hide chats of an open Archive"
share = read("submodules/TelegramUI/Components/ShareScreen/Sources/ShareScreenState.swift")
# Search may see archived candidates only on paths that enforce per-account lock state.
search_pane = read("submodules/ChatListUI/Sources/ChatListSearchListPaneNode.swift")
for method in ("searchLocalPeers", "searchRemotePeers", "recentlySearchedPeers", "recentPeers"):
    assert re.search(r"\." + method + r"\([^;]{0,150}?includeArchived: true\s*\)", search_pane), method
assert 'local.filter { !archiveSearchShouldHide' in search_pane
assert 'global.filter { !archiveSearchShouldHide' in search_pane
assert 'groupId: groupId == .root ? nil : groupId._asGroup()' in search_pane
for path in ("Peers/SearchPeers", "Peers/RecentlySearchedPeerIds", "Peers/RecentPeers", "Contacts/TelegramEngineContacts"):
    assert "includeArchived: Bool = false" in read("submodules/TelegramCore/Sources/TelegramEngine/" + path + ".swift")
assert "if !includeArchived {" in read("submodules/Postbox/Sources/Postbox.swift")

share_projection = share[share.index("private func presentable("):share.index("var updated:")]
assert "archiveSearchFilteredPeers(context: self.context, peers: peers)" in share_projection, "In-app Share must obey the open-Archive policy"
assert "externalConfiguration.visiblePeerIds(self.context, ids)" in share_projection and "sharePresentationProjection(peers, identities: identities, visible: visible)" in share_projection, "External Share must project only positively authorized peer aliases"
share_search = share[share.index("private func peersSignal("):share.index("private func filteredPeers(")]
assert "searchLocalPeers(" in share_search and "searchRemotePeers(" in share_search and "return self.presentable(peers)" in share_search, "Both Share search paths and the initial chat list must use the single gated projection"
assert "peers.filter { !archiveSearchShouldHide(transaction: transaction, peerId: $0.id, accountId: context.account.id.int64) }" in helpers, "The shared filter must use the open-archive policy"
assert "archiveNotificationShouldRedact(transaction: transaction, peerId: peerId)" in service, "Notifications keep the strict check"
# These lists use the mounted account's current render receipt, not the old password-only
# boolean plus a sample of the top 100 archived messages.
for path in ["submodules/ContactListUI/Sources/ContactListNode.swift",
             "submodules/ContactListUI/Sources/ContactsSearchContainerNode.swift",
             "submodules/CallListUI/Sources/CallListControllerNode.swift"]:
    surface = read(path)
    assert "ArchiveCandidateListGate(engine: context.engine)" in surface and "archiveGate.decisions(for: ids" in surface, path
    assert "archiveGate.didPaint(transition.receipt)" in surface and "retireArchiveCandidateArtifacts()" in surface, path
    assert "archiveLockedPeerIdsSignal" not in surface and "chatList(group: .archive, count: 100)" not in surface, path
assert "card.permits(hidden: hidden, protectedPolicy: receipt.protectedPolicy)" in read("submodules/ContactListUI/Sources/ContactListNode.swift")
assert "card.permits(hidden: hidden, protectedPolicy: receipt.protectedPolicy)" in read("submodules/ContactListUI/Sources/ContactsSearchContainerNode.swift")
calls = read("submodules/CallListUI/Sources/CallListNodeEntries.swift")
assert "!archiveCallRowPeers(top: topMessage, messages: messages).isDisjoint(with: lockedPeerIds)" in calls
call_controller = read("submodules/CallListUI/Sources/CallListControllerNode.swift")
assert "ids.formUnion(archiveCallRowPeers(top: message, messages: messages))" in call_controller and "row.isAllowed(in: self.archivePaintedRows" in call_controller
assert "callDataEpoch.advance()" in call_controller and "decisions(for: ids, contentStamp: stamp)" in call_controller
call_item = read("submodules/CallListUI/Sources/CallListCallItem.swift")
assert call_item.count(".interaction.delete(item.topMessage, item.messages)") == 2 and ".interaction.openInfo(item.topMessage, item.messages)" in call_item
assert ".interaction.call(item.topMessage, item.messages)" in call_item and ".interaction.call(self.topMessage, self.messages)" in call_item
card_source = read("submodules/TelegramUI/Sources/DeviceContactDataManager.swift").split("func refresh(_ fetch: Bool) {", 1)[1]
assert card_source.index("let stamp = version.advance()") < card_source.index("Queue.mainQueue().async") < card_source.index("subscriber.putNext(ArchiveCandidateCardEvidence(cards: nil, stamp: stamp))")
assert "_ = disposed.swap(true)\n                version.advance()" in card_source
assert "decoded.pendingCredentialRevision == nil" in session_source and "guard settings.pendingCredentialRevision == nil" in session_source
for path in ("submodules/ContactListUI/Sources/ContactListNode.swift","submodules/ContactListUI/Sources/ContactsSearchContainerNode.swift"):
    raw = read(path)
    assert "deliverOn(candidateQueue)\n                |> map { input in" not in raw and "deliverOn(candidateQueue)\n                    |> map { input in" not in raw
    assert raw.index("phoneTracker.snapshot(rawPhones)") < raw.index("let hidden = receipt.hidden")
    assert "rawPhones.add(peer" in raw and "phone.0.merging(nativeEvidence" in raw and "contentStamp: stamp" in raw
phone_view = read("submodules/Postbox/Sources/DeviceContactImportInfoTable.swift").split("final class MutableDeviceContactImportInfoView",1)[1]
assert "intersection(transaction.changedDeviceContactImportIdentifiers)" in phone_view and ".getIdentifiers(" not in phone_view and ".scan(" not in phone_view
assert "self.setIndexedDeviceContactImportInfo(identifier, value: nil)" in read("submodules/Postbox/Sources/Postbox.swift")
assert "self.postbox?.setIndexedDeviceContactImportInfo(identifier, value: value)" in read("submodules/Postbox/Sources/Postbox.swift")
assert "TelegramDeviceContactImportIdentifier.phoneNumber(DeviceContactNormalizedPhoneNumber(rawValue: number)).key" in read("submodules/TelegramCore/Sources/TelegramEngine/Data/ContactsData.swift")
acct = read("submodules/TelegramUI/Sources/AccountContext.swift")
scoped = acct[acct.index("public func joinGroupCall(peerId:"):acct.index("private func presentHistoryCallAlert(")]
assert scoped.count("historyAdmission: historyAdmission?.isCurrent") >= 15
assert scoped.count("deferCallUntilProxyPolicyLoads(context: self, historyAdmission: historyAdmission?.isCurrent") == 3
assert scoped.count("historyAdmission: historyAdmission?.isCurrent,\n") >= 4
call_ui = read("submodules/CallListUI/Sources/CallListController.swift")
assert "joinGroupCall(peerId: peerId, invite: nil, activeCall: activeCall, historyAdmission: self.historyAdmission(stillAllowed))" in call_ui
assert "unmuteByDefault: value.isMicrophoneEnabledByDefault, historyAdmission: self.historyAdmission(stillAllowed)" in call_ui
assert "visibleJoinIdentities(context: context, ids: Set(peers.map" in read("submodules/TelegramBaseController/Sources/TelegramBaseController.swift")
assert 'UInt64(id) < (UInt64(1) << 56)' in read("submodules/AccountContext/Sources/DeviceContactData.swift")
invite = read("submodules/TelegramUI/Components/SendInviteLinkScreen/Sources/SendInviteLinkScreen.swift")
assert "ready.claimConferenceCreation(context: component.context, stillConsented: origin, historyAdmission: admission.isCurrent)" in invite
assert "let scoped = admission.requiring(claim)" in invite and "scoped.mountInvite(controller)" in invite
assert "accountPeerId: context.account.peerId, isPasswordConfigured:" in helpers, "The session must know its account to answer per-account unlock checks"

# What the password locks (ChatArchiveSettings.locksArchive / locksSavedMessages).
assert "return settings.isSavedMessagesLocked" in session_source and "return settings.isArchiveLocked" in session_source, "Notifications follow what the password locks"
assert "if settings.isArchiveLocked {" in session_source and "settings.isSavedMessagesLocked, let peerId" in session_source, "The locked peers follow what the password locks"
assert "isPasswordConfigured: archiveFolderLockSignal(context: context)" in helpers, "The folder's Settings × 10 presentation follows the Archive lock"
assert "bindSavedMessagesLock(accountId:" in helpers
assert "guard isIndividualLock || (forSavedMessages ? settings.locksSavedMessages : settings.locksArchive) else {" in helpers, "An unlocked target opens without the password"
assert "settings.individuallyLockedPeers.contains(peerId) || (isSavedMessages ? settings.locksSavedMessages : (group == .archive && settings.locksArchive))" in helpers
assert "if settings.locksPeer(peerId)" in session_source, "Individually locked chats redact notifications"
assert "var peerIds = settings.effectivePresentationLockedPeers" in session_source, "An individual lock participates in relocking and search"
lock_targets = helpers[helpers.index("public func setArchiveLockTargets("):helpers.index("public func removeArchivePassword(")]
assert "verifyPassword: true" in lock_targets and "if plan.weakens && !ArchiveLockSession.shared.isUnlocked(accountId: accountId, accountPeerId: peerId)" in lock_targets and "expectedGeneration: generation" in lock_targets, "Locking less needs scoped current authentication"
assert "beginArchiveProtectionCommitCover(context: context)" in lock_targets and "ArchiveProtectionPresentationFence.begin" in lock_targets and "closeArchiveProtectedPresentationAfterCommit(context: context" in lock_targets, "Expanded scope needs real covered locked receipt"
scope_writer = helpers[helpers.index("private func writeArchiveTargetScope("):helpers.index("public func setArchiveLockTargets(")]
assert "AuthorizedAccountState" in scope_writer and "archiveProtectionIdentityMatches(current, confirmed)" in scope_writer and "gate.claim()" in scope_writer and "authorizationGeneration" in scope_writer
chat_list_node = read("submodules/ChatListUI/Sources/Node/ChatListNode.swift")
assert chat_list_node.count("archiveFolderLockSignal(context: context)") == 1, "Legacy folder presentation keeps its Archive-specific signal"
legacy_projection = chat_list_node[chat_list_node.index("let archiveFolderContentsHidden = combineLatest("):chat_list_node.index("let displayArchiveIntro:", chat_list_node.index("let archiveFolderContentsHidden = combineLatest("))]
assert "ArchiveProtectionPresentationFence.state(accountId: context.account.id.int64, accountPeerId: context.account.peerId)" in legacy_projection
assert "let authorized = !pending && unlocked && ArchiveLockSession.shared.isUnlocked(accountId: context.account.id.int64, accountPeerId: context.account.peerId)" in legacy_projection
assert "let protected = pending || settings.isPasswordConfigured || passwordProtected" in legacy_projection
assert "archive: protected && (pending || settings.locksArchive) && !authorized, savedMessages: protected && (pending || settings.locksSavedMessages) && !authorized, individual: protected && !authorized ? settings.effectivePresentationLockedPeers : []" in legacy_projection
assert "presentationFence.presentedRevision(stored: settings.protectionPresentationRevision)" in legacy_projection
assert "omitArchiveFolder: omitArchiveFolder" in chat_list_node and "redactArchiveFolderContents: archiveFolderContentsHidden.archive, hideSavedMessages: archiveFolderContentsHidden.savedMessages, individuallyLockedPeers: archiveFolderContentsHidden.individual" in chat_list_node
settings_items = read("submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoSettingsItems.swift")
assert "ArchiveLockSession.shared.isSavedMessagesListed" in settings_items, "Saved Messages in Settings follows its own lock"
assert "openSettings(.support)" not in settings_items and "openSettings(.faq)" not in settings_items and "openSettings(.tips)" not in settings_items, "Ask a Question, FAQ and Features are removed from Settings"
searchable = read("submodules/SettingsUI/Sources/Search/SettingsSearchableItems.swift")
assert 'id: "ask-question"' not in searchable and 'id: "faq"' not in searchable and 'id: "features"' not in searchable, "and from Settings search"
assert "forSavedMessages: true" in searchable
assert "setArchiveLockTargets(context: context" in archive_settings, "Archive settings choose what the password locks"

# Scenes 27, 53: every unlock that opens something asks on the full-screen lock, not an alert.
unlock = helpers[helpers.index("public func ensureArchiveUnlocked("):helpers.index("public func ensureArchivedPeerAccessible(")]
assert "isIndividualLock ? .individualChat : (forSavedMessages ? .savedMessages : .archive)" in unlock and "fullScreenSubject: subject" in unlock, "Every chat target unlocks on the full screen"
hidden_unlock = helpers[helpers.index("public func ensureHiddenAccountUnlocked("):helpers.index("public func setAccountHidden(")]
assert "fullScreenSubject: .hiddenAccount" in hidden_unlock, "A hidden account unlocks on the full screen"
prompt = helpers[helpers.index("private var activePasswordPrompts:"):helpers.index("private var archiveAlertThemeSubscriptionKey")]
assert "if verifyPassword, let fullScreenSubject {" in prompt
screen = read("submodules/ChatListUI/Sources/ArchiveUnlockScreen.swift")
assert "isSecureTextEntry = true" in screen and "modalPresentationStyle = .fullScreen" in screen
assert "self.reportCancelIfNeeded()" in screen, "Leaving the lock screen reports a cancellation"
reset_button = screen.split("if let resetTitle = self.resetTitle {", 1)[1].split("} else {", 1)[0]
assert 'self.resetButton.accessibilityIdentifier = "archive.unlock.reset"' in reset_button
assert "self.resetButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 44.0)" in reset_button
assert "self.resetButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44.0)" in reset_button
assert "self.resetButton.titleLabel?.adjustsFontForContentSizeCategory = true" in reset_button
assert "self.resetButton.addTarget(self, action: #selector(self.resetPressed), for: .touchUpInside)" in reset_button
assert "self.resetButton.isHidden = true" in screen, "The reset target must remain optional"


print("Archive lock entry points, recovery, biometrics, cooldown clamp, notification staging and hidden accounts: passed")

# 2026-11-06 lock audit: each of these was a way the lock failed on a real device.
helpers = read("submodules/ChatListUI/Sources/ArchiveLockHelpers.swift")
assert "session.unlockAfterLegacyPrompt(accountId: accountId, accountPeerId: accountPeerId, generation: legacyGeneration)" in helpers, "Legacy foreground prompt must retain the exact login/epoch"
assert "session.legacyPromptGeneration(accountId: accountId, accountPeerId: accountPeerId) == legacyGeneration" in helpers
assert helpers.count("bindArchiveLockSession(context: context)") == 0, "Retained helpers must never rebind the active login"
assert "let domainState, !domainState.isEmpty else" in helpers and "guard domainState == trusted else" in helpers, "Biometric success without trusted enrolment is not proof"
assert "unlock(accountId: accountId, accountPeerId: accountPeerId, generation: expectedGeneration)" in helpers, "Strict V2 prompt must atomically bind the real login and generation"
assert "archiveBiometricsInFlight" in helpers, "Face ID must run once at a time per account"
remove = helpers[helpers.index("public func removeArchivePassword("):]
remove = remove[:remove.index("\npublic func ")]
assert "startStandalone(completed:" in remove, "Removing the password must report back only after the settings write"
change = helpers[helpers.index("public func changeArchivePassword("):]
change = change[:change.index("\npublic func ")]
assert "setArchivePassword(context: context, expectedGeneration: generation, unlockSession: false, requiresUnconfigured: false, closeProtectedScreensOnSuccess: true" in change, "Change must use the authenticated durable verifier replacement path without opening the session"
assert "noteBackupVerifier(preparedVerifier" in helpers[helpers.index("public func setArchivePassword("):helpers.index("private func resetArchivePasswordAfterDeviceOwnerAuth(")], "The shared replacement path must replace the cached backup verifier"
assert "didPresent" in helpers, "A password alert that UIKit did not show must release its prompt"
assert "isUnlocked(accountId: context.account.id.int64, accountPeerId: context.account.peerId) ? LocalAuth.currentBiometricsDomainState()" in helpers, "Face ID trusts an enrolment only after the password"
session = read("submodules/TelegramUIPreferences/Sources/ChatArchiveSettings.swift")
assert "return self.savedMessagesLocked" in session, "Saved Messages under its own lock is a locked peer"
assert 'preconditionFailure("debug tap")' not in chat_list, "Ten taps on Chats must not crash the app"
peer_preview = chat_list[chat_list.index("case let .peer(peerData):"):]
assert "isLockedArchivedPeer(peer.peerId, accountId: strongSelf.context.account.id.int64, accountPeerId: strongSelf.context.account.peerId)" in peer_preview[:800], "A locked chat gets no long-press preview"
hashtag = read("submodules/HashtagSearchUI/Sources/HashtagSearchGlobalChatContents.swift")
assert hashtag.count("archiveLockHidesSearchResult(") == 2, "Hashtag search must not list chats behind the lock"
peer_info = read("submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoScreen.swift")
assert "archiveLockHidesSearchResult(context: strongSelf.context, peerId: peer.id)" in peer_info, "Groups in common must not preview a locked chat"
archive_settings = read("submodules/SettingsUI/Sources/ArchiveSettingsController.swift")
assert "markArchiveLockProtected(controller)" in archive_settings, "Every Archive settings page closes when the Archive locks again"
assert "entries.append(.openArchive)" not in archive_settings, "Archive settings open from inside the Archive: no second Archive row"
hidden_page = archive_settings[archive_settings.index("openPage: { page in"):]
hidden_page = hidden_page[:hidden_page.index("openArchive: {")]
assert "ensureArchiveUnlocked(context: context, forSavedMessages: !settings.locksArchive" in hidden_page, "The hidden accounts list asks for the password when the Archive is open without it"
preview_relock = helpers[helpers.index("public func relockArchiveSessionAfterPreview("):]
preview_relock = preview_relock[:preview_relock.index("\npublic func ")]
assert "HiddenAccountsSession.shared.relock()" in preview_relock, "Hidden accounts close with the Archive preview"
assert "isExplicitlyRevealed(accountId:" in preview_relock, "Stock Archive's effective visibility must not relock individual-only management"

print("Lock audit fixes: relock on leave, stale generation, Face ID single-flight, password removal, Saved Messages, previews and hashtag search: passed")

# Modern chat-list routes must not lose the legacy lock lifecycle.
v2 = read("submodules/TelegramUI/Components/ChatList/ChatListV2Screen/Sources/ChatListV2ScreenRowActions.swift")
v2_group = v2[v2.index("host.groupSelected ="):v2.index("host.deletePeerChat =")]
assert "ensureArchiveUnlocked(" in v2_group and "expectedGeneration: action.generation" in v2_group and "ChatListControllerImpl(" in v2_group
v2_preview = v2[v2.index("host.activateChatPreview ="):v2.index("host.openStories =")]
# Each physical/accessible entry point passes the row's source child; checking that
# child as if it were the row used to unconditionally cancel the ordinary menu.
row_source = read("submodules/ChatListUI/Sources/Node/ChatListItem.swift")
assert "self.addSubnode(self.contextContainer)" in row_source
for dispatch in (
    "activateChatPreview?(item, threadId, strongSelf.contextContainer, gesture, nil)",
    "activateChatPreview?(item, nil, self.contextContainer, nil, point)",
    "activateChatPreview(item, nil, strongSelf.contextContainer, nil, nil)",
):
    assert dispatch in row_source
forwarding = read("submodules/TelegramUI/Components/ChatList/ChatListV2Screen/Sources/ChatListV2PageInteractionHost.swift")
assert "activateChatPreview(item, threadId, node, gesture, location)" in forwarding
assert "(node as? ChatListItemNode)" not in v2_preview
assert v2_preview.count("ChatListItemNode.currentPreviewItem(for: node, context: strongSelf.context) === item") == 3
assert "return group.groupId == groupReference.groupId" in v2_preview
assert v2_preview.count("isCurrentGroupSource(node)") == 2
assert "sourceNode: node" in v2_preview
assert "ensureArchiveUnlocked(" in v2_preview and "relockArchiveSessionAfterPreview(" in v2_preview
assert "archivePeerLockStatusSignal(" in v2_preview and "previewLockDisposable.set(" in v2_preview
assert "source: .reference(ChatListV2LockedRowReferenceContentSource" in v2_preview
assert "dismissNow()" in v2 and "accessibilityElementsHidden = true" in v2
v2_rows = read("submodules/TelegramUI/Components/ChatList/ChatListV2Screen/Sources/ChatListV2PageData.swift")
for parameter in ("omitArchiveFolder:", "redactArchiveFolderContents:", "hideSavedMessages:", "individuallyLockedPeers:"):
    assert parameter in v2_rows
assert "isExplicitlyRevealed(accountId:" in v2_rows and "candidates.count > 512" in v2_rows
assert "scopeBlocked || !membershipResolved" in v2_rows
v2_screen = read("submodules/TelegramUI/Components/ChatList/ChatListV2Screen/Sources/ChatListV2Screen.swift")
assert "authorizationGenerationSignal" in v2_screen and "componentView.accessibilityElementsHidden = self.scopeContentBlocked" in v2_screen
assert "markArchiveLockProtected(self, isProtected: protected)" in v2_screen
assert "unlockSession: false" in read("submodules/ChatListUI/Sources/ChatContextMenus.swift")
archive_menu = read("submodules/ChatListUI/Sources/ChatContextMenus.swift")
handoff = archive_menu[archive_menu.index("let isPasswordProtected"):archive_menu.index("public enum ChatContextMenuSource")]
assert "ArchiveLockSession.shared.relock()" in handoff and "expectedGeneration: managementGeneration" in handoff, "Management prompt must use generation after preview relock"
legacy_archive_preview = chat_list[chat_list.index("case let .groupReference(groupReference):"):]
legacy_archive_preview = legacy_archive_preview[:legacy_archive_preview.index("case let .peer(peerData):")]
assert legacy_archive_preview.count("expectedGeneration: generation") >= 2, "Legacy protected preview gate and cleanup must keep original authorization generation"

print("V2 protected rows, strict authorization, reference-only menus and scoped relock wiring: passed")

# Initial protection cannot wait for a database observer while old pixels/AX
# remain on screen. Both renderers need the exact durable presentation receipt.
setup = helpers[helpers.index("public func setArchivePassword("):helpers.index("private func resetArchivePasswordAfterDeviceOwnerAuth(")]
assert setup.index("ArchiveProtectionPresentationFence.begin(") < setup.index("readArchiveProtectionSettingsForConfirmation(")
assert setup.index("writeArchiveCredentialMirror(context: context, confirmed: confirmedSettings)") < setup.index("ArchivePasswordKeychain.installPreparedCredentialVerifier(")
assert setup.index("guard written else { fail(); return }") < setup.index("ArchivePasswordKeychain.installPreparedCredentialVerifier(")
assert "current.pendingCredential = plan" in setup
assert "expectedPending.pendingCredential = plan" in setup
credential_writer = helpers[helpers.index("private func writeArchiveCredentialMirror("):helpers.index("/// The credentials remain process-local")]
assert credential_writer.index("SharePresentationBoundary.invalidate()") < credential_writer.index("transaction.updatePreferencesEntry(")
assert credential_writer.index("transaction.updatePreferencesEntry(") < credential_writer.index("|> map { written in") < credential_writer.rindex("SharePresentationBoundary.invalidate()")
assert scope_writer.index("SharePresentationBoundary.invalidate()") < scope_writer.index("transaction.updatePreferencesEntry(") < scope_writer.index("|> map { written in") < scope_writer.rindex("SharePresentationBoundary.invalidate()")
assert "confirmedSettings.passwordVerifier == nil" in setup and "confirmedSettings.legacyLockPasswordHash == nil" in setup
assert "requiresUnconfigured: Bool = true" in setup
assert "ArchiveProtectionPresentationFence.markDurablyCommitted(ticket)" in setup
keychain_setup = read("submodules/TelegramUIPreferences/Sources/ArchivePasswordKeychain.swift")
new_password = keychain_setup[keychain_setup.index("public static func installPreparedCredentialVerifier("):keychain_setup.index("public static func store(password:")]
assert "errSecItemNotFound" in new_password and "SecItemAdd" in new_password and "SecItemUpdate" not in new_password
receipt_match = helpers[helpers.index("private func lockedArchivePresentationRevisionMatches("):helpers.index("/// Create a new opaque *presentation only* receipt")]
assert "settings.pendingCredentialRevision == nil && settings.protectionPresentationRevision == expectedRevision" in receipt_match
receipt_writer = helpers[helpers.index("private func persistLockedArchivePresentationRevision("):helpers.index("/// Main-root privacy gate")]
assert receipt_writer.index("lockedArchivePresentationRevisionMatches(settings, expectedRevision: expectedRevision)") < receipt_writer.index("transaction.updatePreferencesEntry(")
assert "ArchiveProtectionPresentationFence.rollbackFailedWrite(ticket)" in setup
finalize = helpers[helpers.index("private func completedArchiveCredentialSettings("):helpers.index("private func invalidateCommittedArchiveCredentialPolicy(")]
assert "updated.protectionPresentationRevision = plan.revision" in finalize
assert "updated.pendingCredential = nil" in finalize
assert setup.index("keychainWritten = true") < setup.index("writeArchiveCredentialMirror(context: context, confirmed: expectedPending)", setup.index("keychainWritten = true")) < setup.index("if written { settleDurableMirror() }")
assert "readConfirmedArchiveClosePolicy(context: context, expectedRevision: ticket.revision, allowRemoved: false)" in setup
assert "guard keychainWritten, !mirrorSettled" in setup and "mirrorSettled = true" in setup
assert "cover.watchPendingRetirement" in setup and "finishOnce(true)" in setup
assert "setArchivePassword(context: context, expectedGeneration: setupGeneration, unlockSession: false, requiresUnconfigured: true, closeProtectedScreensOnSuccess: true, present:" in archive_menu
assert "setArchivePassword(context: context, unlockSession: false, requiresUnconfigured: true, closeProtectedScreensOnSuccess: true, present:" in archive_settings, "Settings enrollment must not automatically unlock"
assert "sessionUnlockedPromise.set(true)" not in archive_settings
assert "lockArchiveAndCloseProtectedScreens(context: context)" in archive_settings and "lockArchiveAndCloseProtectedScreens(context: context)" in archive_menu
assert "closeArchiveProtectedPresentationAfterCommit(context: context, expectedRevision: ticket.revision" in setup
assert "} else if plan.initialEnrollment {" in finalize and "updated.withUpdatedLockTargets(archive: updated.locksArchive, savedMessages: updated.locksSavedMessages)" in finalize
assert "presentationFence.presentedRevision(stored: settings.protectionPresentationRevision)" in v2_rows
page_view = read("submodules/TelegramUI/Components/ChatList/ChatListV2Screen/Sources/ChatListV2PageView.swift")
assert "ArchiveProtectionPresentationFence.requiredRevision" in page_view
assert "self.listView.accessibilityElementsHidden = true" in page_view
assert "self.listView.isHidden = true" in page_view
assert "replaceForPrivacy: replace" in page_view
assert "self.requiredProtectionRevision != self.appliedProtectionRevision" in page_view
list_host = read("submodules/TelegramUI/Components/ChatList/ChatListV2ListHost/Sources/ChatListV2ListView.swift")
assert "coreList.replaceItemsForPrivacy(" in list_host
core = read("submodules/TelegramUI/Components/CoreList/CoreListDemo/CoreVirtualListView.swift")
privacy = core[core.index("public func replaceItemsForPrivacy("):core.index("private func rebuildFromScratch()")]
assert "guard !self.isApplyingChanges else { return false }" in privacy
assert "self.rebuildFromScratch()" in privacy and "self.deferredChangesGeneration &+= 1" in privacy
legacy_node = read("submodules/ChatListUI/Sources/Node/ChatListNode.swift")
assert "ArchiveProtectionPresentationFence.requiredRevision" in legacy_node
assert "strongSelf.appliedProtectionRevision = revision" in legacy_node and "strongSelf.purgePrivacyCrossfadeSnapshots()" in legacy_node
legacy_diff = read("submodules/ChatListUI/Sources/Node/ChatListViewTransition.swift")
assert "privacyReplacement" in legacy_diff and "options.remove(.AnimateAlpha)" in legacy_diff and "options.insert(.Synchronous)" in legacy_diff
listview = read("submodules/Display/Source/ListView.swift")
assert "privacyCrossfadeSnapshots.add(snapshotView)" in listview and "purgePrivacyCrossfadeSnapshots()" in listview
# Protected roster callers use the ListView existential, not ListViewImpl.
# Require the real privacy method in the protocol, not a cast or a no-op default.
list_protocol = read("submodules/Display/Source/ListViewProtocol.swift")
requirement, defaults = list_protocol.split("public extension ListView {", 1)
assert re.search(r"(?m)^    func retireArchiveCandidateArtifacts\(\)\s*$", requirement)
assert "func retireArchiveCandidateArtifacts" not in defaults
retire_body = listview.split("public func retireArchiveCandidateArtifacts() {", 1)[1].split("private final var itemHeaderNodes:", 1)[0]
assert "self.purgePrivacyCrossfadeSnapshots()" in retire_body
for marker in ("row.isHidden = true", "row.accessibilityElementsHidden = true",
               "row.extractedBackgroundNode?.isHidden = true", "row.extractedBackgroundNode?.accessibilityElementsHidden = true",
               "header.isHidden = true", "header.accessibilityElementsHidden = true"):
    assert marker in retire_body, marker
for path in ("submodules/ContactListUI/Sources/ContactListNode.swift",
             "submodules/ContactListUI/Sources/ContactsSearchContainerNode.swift",
             "submodules/CallListUI/Sources/CallListControllerNode.swift"):
    source = read(path)
    retire = source.index("if strongSelf.archiveContent.isHidden { strongSelf.listNode.retireArchiveCandidateArtifacts() }")
    assert retire < source.index("strongSelf.archiveGate.didPaint(transition.receipt)", retire), path
recent = read("submodules/ChatListSearchRecentPeersNode/Sources/ChatListSearchRecentPeersNode.swift")
assert "gate.didPaint(receipt, beforeUncover: {\n            if self.listView.isHidden { self.listView.retireArchiveCandidateArtifacts() }" in recent
print("Protected list protocol and four receipt retirement paths: passed")
print("Initial enrollment presentation fence and exact durable render receipt: passed")

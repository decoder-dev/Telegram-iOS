import Foundation
import UIKit
import ObjectiveC
import UserNotifications
import Display
import SwiftSignalKit
import TelegramCore
import TelegramPresentationData
import TelegramUIPreferences
import TelegramIntents
import AccountContext
import LocalAuth
import GalleryUI
import StoryContainerScreen
import ContextUI

public enum ArchiveUnlockResult {
    case unlocked
    case cancelled
    /// Archive is not password-protected.
    case notProtected
}

private func migrateAndResolvePasswordProtected(context: AccountContext, settings: ChatArchiveSettings) -> Bool {
    if settings.pendingCredentialRevision != nil { return true }
    let peerId = context.account.peerId
    let protected = archiveIsPasswordProtected(peerId: peerId, settings: settings)
    // Only fill a missing backup: a differing one may be the newer password (the Keychain can hold a stale one from another install).
    // The exception is a backup still holding a pre-PBKDF2 SHA-256 hash once the Keychain has been
    // upgraded: that copy sits in the app-group database (included in device backups) and cracks
    // offline almost instantly, so it is replaced by the PBKDF2 verifier.
    let keychainHash = ArchivePasswordKeychain.loadHash(peerId: peerId)
    let backupIsWeak = settings.passwordVerifier.flatMap { !ArchivePasswordKeychain.isStrongVerifier($0) } ?? false
    if let hash = keychainHash, settings.passwordVerifier == nil || (backupIsWeak && ArchivePasswordKeychain.isStrongVerifier(hash)) {
        // Keep a copy of the verifier beside the account's data so a re-signed build can restore the Keychain from it.
        let _ = updateChatArchiveSettings(engine: context.engine) { current in
            current.pendingCredentialRevision == nil ? current.withUpdatedPasswordVerifier(hash) : current
        }.startStandalone()
    }
    if ArchivePasswordKeychain.hasPassword(peerId: peerId), settings.legacyLockPasswordHash != nil || (protected && !settings.isPasswordConfigured) {
        // Also backfills isPasswordConfigured for accounts that set a password before that
        // flag existed, so the notification/CallKit redaction check (which only has Postbox,
        // not Keychain, access in the Notification Service Extension) stays correct.
        let _ = updateChatArchiveSettings(engine: context.engine) { current in
            current.pendingCredentialRevision == nil ? current.clearingLegacyPasswordHash().withUpdatedIsPasswordConfigured(true) : current
        }.startStandalone()
    }
    return protected
}

/// Remove any OS notifications already sitting in Notification Center for peers that just
/// became password-locked-archived — otherwise a banner delivered before the lock was set stays
/// visible (with sender name/text) until manually dismissed, undermining the point of hiding
/// the conversation. Matches on the "peerId" key the Notification Service Extension already
/// stamps into each notification's userInfo (Telegram/NotificationService/Sources/NotificationService.swift).
private func notificationAccountId(_ userInfo: [AnyHashable: Any]) -> Int64? {
    if let value = userInfo["accountId"] as? String {
        return Int64(value)
    }
    return (userInfo["accountId"] as? NSNumber)?.int64Value
}

private func shouldClearLockedNotification(_ userInfo: [AnyHashable: Any], accountId: Int64, peerIds: Set<Int64>) -> Bool {
    // Older deliveries have no account tag. Keep redacting those for privacy.
    if let owner = notificationAccountId(userInfo), owner != accountId {
        return false
    }
    guard let peer = notificationPeerIdValue(userInfo) else { return false }
    return peerIds.contains(peer)
}

private func clearDeliveredNotifications(forPeerIds peerIds: Set<Int64>, accountId: Int64) {
    guard !peerIds.isEmpty else {
        return
    }
    UNUserNotificationCenter.current().getDeliveredNotifications(completionHandler: { notifications in
        let matchingIdentifiers = notifications.compactMap { notification -> String? in
            guard shouldClearLockedNotification(notification.request.content.userInfo, accountId: accountId, peerIds: peerIds) else {
                return nil
            }
            return notification.request.identifier
        }
        guard !matchingIdentifiers.isEmpty else {
            return
        }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: matchingIdentifiers)
    })
}

/// Remove every delivered notification of one account (the "accountId" key the extension stamps into userInfo).
private func clearDeliveredNotifications(forAccountId accountId: Int64) {
    UNUserNotificationCenter.current().getDeliveredNotifications(completionHandler: { notifications in
        let matchingIdentifiers = notifications.compactMap { notification -> String? in
            let userInfo = notification.request.content.userInfo
            let value = notificationAccountId(userInfo)
            return value == accountId ? notification.request.identifier : nil
        }
        guard !matchingIdentifiers.isEmpty else {
            return
        }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: matchingIdentifiers)
    })
}

/// What the account left outside the app before it was hidden: its delivered notifications and the chats it donated to
/// the share sheet and Siri suggestions, and its calls (donations stop while it is hidden, see `donateSendMessageIntent`
/// and `CallKitIntegration.startCall`; call donations made before they were grouped per account cannot be found).
private func clearHiddenAccountTraces(context: AccountContext) {
    clearDeliveredNotifications(forAccountId: context.account.id.int64)
    deleteStartCallIntents(accountId: context.account.id.int64)
    let _ = (context.account.postbox.transaction { transaction -> [EnginePeer.Id] in
        var peerIds = transaction.chatListGetAllPeerIds()
        peerIds.append(context.account.peerId)
        return peerIds
    }
    |> deliverOnMainQueue).startStandalone(next: { peerIds in
        for peerId in Set(peerIds) {
            deleteSendMessageIntents(peerId: peerId)
        }
    })
}

private func notificationPeerIdValue(_ userInfo: [AnyHashable: Any]) -> Int64? {
    if let peerId = userInfo["peerId"] as? Int64 {
        return peerId
    }
    if let number = userInfo["peerId"] as? NSNumber {
        return number.int64Value
    }
    if let peerIdString = userInfo["peerId"] as? String {
        return Int64(peerIdString)
    }
    return nil
}

/// Sweep currently-delivered notifications for peers in a password-protected Archive.
/// Call after password-protection turns on, and after moving chats into Archive while a password is set.
public func clearStaleArchiveNotifications(context: AccountContext, peerIds: [EnginePeer.Id]? = nil) {
    let _ = (context.account.postbox.transaction { transaction -> [EnginePeer.Id] in
        let settings = transaction.getPreferencesEntry(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings)?.get(ChatArchiveSettings.self) ?? .default
        guard settings.isPasswordConfigured else {
            return []
        }
        if let peerIds {
            return peerIds.filter { archiveNotificationShouldRedact(transaction: transaction, peerId: $0) }
        }
        return Array(archiveLockedPeerIds(transaction: transaction))
    }
    |> deliverOnMainQueue).startStandalone(next: { peerIds in
        clearDeliveredNotifications(forPeerIds: Set(peerIds.map { $0.toInt64() }), accountId: context.account.id.int64)
        // Donated "send message" intents feed the iOS share sheet and Siri suggestions with the chat's name and avatar.
        // Swiping a chat into the Archive removed them; archiving from another device, the server's auto-archive and
        // chats archived before the password was set did not.
        for peerId in peerIds {
            deleteSendMessageIntents(peerId: peerId)
        }
    })
}

/// Whether this account's Archive is password-protected, re-evaluated whenever the archive
/// preferences change. `setArchivePassword` / `removeArchivePassword` both write
/// `isPasswordConfigured` alongside the Keychain, so the preference is what makes this reactive.
///
/// Both sources are consulted, and either one alone means protected. The Keychain is the authority
/// but its items are `WhenUnlockedThisDeviceOnly`, so a read that lands while the device is locked
/// — a preference write from a background push, say — answers "no password" for a protected
/// account, and this signal decides whether the Archive folder is listed at all. The Postbox mirror
/// is readable in that state and holds it closed; the Keychain covers the reverse case, an account
/// that set its password before the mirror existed and has not been migrated yet.
public func archivePasswordProtectionSignal(context: AccountContext) -> Signal<Bool, NoError> {
    let peerId = context.account.peerId
    return context.engine.data.subscribe(
        TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings)
    )
    |> map { preference -> Bool in
        let settings: ChatArchiveSettings
        if let preference {
            guard let decoded = preference.get(ChatArchiveSettings.self) else { return true }
            settings = decoded
        } else {
            settings = .default
        }
        if settings.pendingCredentialRevision != nil || settings.isPasswordConfigured {
            return true
        }
        let protected = archiveIsPasswordProtected(peerId: peerId, settings: settings)
        if protected {
            // Accounts that set the password before the Postbox mirror existed: write the mirror now, so search, contacts,
            // notifications and a launch with the device still locked (Keychain unreadable) all see the lock.
            let _ = updateChatArchiveSettings(engine: context.engine) { current in
                current.pendingCredentialRevision == nil ? current.withUpdatedIsPasswordConfigured(true) : current
            }.startStandalone()
        }
        return protected
    }
    |> distinctUntilChanged
}

/// Whether the password covers this account's Archive folder and its chats (`ChatArchiveSettings.locksArchive`). Drives
/// the folder's Settings × 10 presentation and its title-only row; an Archive the password does not cover is a stock one.
public func archiveFolderLockSignal(context: AccountContext) -> Signal<Bool, NoError> {
    return combineLatest(archivePasswordProtectionSignal(context: context), archiveLockTargetsSignal(context: context))
    |> map { isProtected, targets -> Bool in
        return isProtected && targets.archive
    }
    |> distinctUntilChanged
}

/// Whether the password covers this account's Saved Messages (`ChatArchiveSettings.locksSavedMessages`).
public func savedMessagesLockSignal(context: AccountContext) -> Signal<Bool, NoError> {
    return combineLatest(archivePasswordProtectionSignal(context: context), archiveLockTargetsSignal(context: context))
    |> map { isProtected, targets -> Bool in
        return isProtected && targets.savedMessages
    }
    |> distinctUntilChanged
}

private func archiveLockTargetsSignal(context: AccountContext) -> Signal<(archive: Bool, savedMessages: Bool), NoError> {
    return context.engine.data.subscribe(
        TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings)
    )
    |> map { preference -> (archive: Bool, savedMessages: Bool) in
        let settings: ChatArchiveSettings
        if let preference {
            guard let decoded = preference.get(ChatArchiveSettings.self) else { return (archive: true, savedMessages: true) }
            settings = decoded
        } else {
            settings = .default
        }
        if settings.pendingCredentialRevision != nil { return (true, true) }
        return (settings.locksArchive, settings.locksSavedMessages)
    }
    |> distinctUntilChanged(isEqual: { $0.archive == $1.archive && $0.savedMessages == $1.savedMessages })
}

private weak var archiveSwitcherCoveringView: WindowCoveringView?

private struct ArchiveConfirmedScreenPolicy: Equatable {
    let revision: String?
    let archiveFolderProtected: Bool
    let lockedPeerIds: Set<EnginePeer.Id>
}

private func navigationContainsArchiveUI(_ navigationController: NavigationController, archivedPeerIds: Set<EnginePeer.Id>, archiveFolderProtected: Bool? = nil) -> Bool {
    let check: (UIViewController) -> Bool = { controller in
        return archiveLockShouldDismiss(controller, archivedPeerIds: archivedPeerIds, archiveFolderProtected: archiveFolderProtected)
    }
    if navigationController.viewControllers.contains(where: check) {
        return true
    }
    if navigationController.overlayControllers.contains(where: check) {
        return true
    }
    if navigationController.globalOverlayControllers.contains(where: check) {
        return true
    }
    if let tabController = navigationController.viewControllers.first as? TabBarController {
        if tabController.controllers.contains(where: check) {
            return true
        }
    }
    return false
}

/// Whether App Switcher would currently snapshot Archive contents: unlocked session plus either
/// the revealed folder row (names/previews on the main list) or an archive chat/folder/peer-info
/// controller on the navigation stack.
private func archiveLockSwitcherCoverNeeded(context: AccountContext) -> Bool {
    // A hidden account on screen is covered whole: the app leaves it on the way to the background, and the snapshot
    // must not show it in the meantime.
    if HiddenAccountsSession.shared.state.hiddenAccountIds.contains(context.account.id.int64) {
        return true
    }
    // `isLockActive`, not `isPasswordConfigured`: an open Saved Messages is covered too when the password locks it alone.
    guard ArchiveLockSession.shared.isLockActive else {
        return false
    }
    guard ArchiveLockSession.shared.isUnlocked else {
        return false
    }
    if ArchiveLockSession.shared.isRevealed {
        return true
    }
    guard let navigationController = context.sharedContext.mainWindow?.viewController as? NavigationController else {
        return true
    }
    guard let lockedPeerIds = ArchiveLockSession.shared.currentLockedPeerIds(accountId: context.account.id.int64, accountPeerId: context.account.peerId) else {
        // The unlocked context must be covered until its own membership resolves.
        return true
    }
    return navigationContainsArchiveUI(navigationController, archivedPeerIds: lockedPeerIds)
}

/// Solid cover on `mainWindow` so the App Switcher snapshot cannot show Archive contents.
/// Skips if App Lock (or anything else) already owns `coveringView`. Weak-ref stored so
/// foreground cleanup only removes *this* cover.
public func applyArchiveLockSwitcherCover(context: AccountContext) {
    guard archiveLockSwitcherCoverNeeded(context: context) else {
        return
    }
    guard let window = context.sharedContext.mainWindow else {
        return
    }
    if window.coveringView != nil {
        return
    }
    let coveringView = WindowCoveringView()
    coveringView.backgroundColor = context.sharedContext.currentPresentationData.with({ $0 }).theme.chatList.backgroundColor
    window.coveringView = coveringView
    archiveSwitcherCoveringView = coveringView
}

private func archiveControllersRemainOnStack(context: AccountContext) -> Bool {
    guard let navigationController = context.sharedContext.mainWindow?.viewController as? NavigationController else {
        return false
    }
    return navigationContainsArchiveUI(navigationController, archivedPeerIds: ArchiveLockSession.shared.currentLockedPeerIds())
}

private func archiveNavigationController(context: AccountContext) -> UINavigationController? {
    return context.sharedContext.mainWindow?.viewController as? UINavigationController
}

/// Cover Archive UI, then dismiss Archive controllers on the current runloop so the
/// App Switcher snapshot cannot show them after the cover is later removed.
public func prepareArchivePrivacyOnResignActive(context: AccountContext) {
    applyArchiveLockSwitcherCover(context: context)
    guard ArchiveLockSession.shared.isLockActive else {
        return
    }
    dismissOpenArchiveControllers(from: archiveNavigationController(context: context), context: context)
}

/// Drop remaining Archive surfaces, then remove the switcher cover only once they are gone.
public func restoreArchivePrivacyOnBecomeActive(context: AccountContext) {
    // Only sweep when the session is *locked*. `isLockActive` is also true while unlocked
    // (passwordConfigured || unlocked), and Face ID / Touch ID for Archive unlock resigns
    // active then becomes active again — dismissing here would pop the Archive that just
    // opened after a successful biometric unlock.
    if ArchiveLockSession.shared.isLockActive && !ArchiveLockSession.shared.isUnlocked {
        dismissOpenArchiveControllers(from: archiveNavigationController(context: context), context: context)
    }
    removeArchiveLockSwitcherCover(context: context)
}

/// Drop the Archive cover on foreground unless App Lock has replaced it, or Archive
/// controllers are still on the stack (cover must outlive dismiss).
public func removeArchiveLockSwitcherCover(context: AccountContext) {
    guard let coveringView = archiveSwitcherCoveringView else {
        return
    }
    if !ArchiveLockSession.shared.isUnlocked && archiveControllersRemainOnStack(context: context) {
        return
    }
    archiveSwitcherCoveringView = nil
    guard let window = context.sharedContext.mainWindow else {
        return
    }
    if window.coveringView === coveringView {
        window.coveringView = nil
    }
}

private func archiveLockedPeerIdsSignal(context: AccountContext) -> Signal<Set<EnginePeer.Id>?, NoError> {
    let policy = context.engine.data.subscribe(
        TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings)
    )
    |> map { preference -> ChatArchiveSettings? in
        if let preference { return preference.get(ChatArchiveSettings.self) }
        return .default
    }
    |> distinctUntilChanged

    return combineLatest(
        policy,
        context.engine.messages.chatList(group: .archive, count: 100)
    )
    |> mapToSignal { settings, _ -> Signal<Set<EnginePeer.Id>?, NoError> in
        guard let settings, settings.pendingCredentialRevision == nil else { return .single(nil) }
        // Read the exact current policy again in the membership transaction;
        // do not re-publish an earlier empty set during a credential commit.
        return context.account.postbox.transaction { transaction -> Set<EnginePeer.Id>? in
            guard (transaction.getState() as? AuthorizedAccountState)?.peerId == context.account.peerId else { return nil }
            let current: ChatArchiveSettings
            if let raw = transaction.getPreferencesEntry(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings) {
                guard let decoded = raw.get(ChatArchiveSettings.self), decoded.pendingCredentialRevision == nil else { return nil }
                current = decoded
            } else { current = .default }
            guard current == settings else { return nil }
            if !current.isPasswordConfigured {
                guard current.passwordVerifier == nil, current.legacyLockPasswordHash == nil,
                      current.individuallyLockedPeers.isEmpty else { return nil }
            }
            return archiveLockedPeerIds(transaction: transaction)
        }
    }
    |> distinctUntilChanged
}

/// Whether a search result from this chat stays out of global results while its lock is in force: chats in a locked
/// Archive, and Saved Messages under its own lock. For searches outside ChatListUI that list whole messages. Safe off the
/// main queue (the session is lock-protected); the session is bound by the gates the app has already passed.
public func archiveLockHidesSearchResult(context: AccountContext, peerId: EnginePeer.Id) -> Bool {
    return ArchiveLockSession.shared.isLockedArchivedPeer(peerId, accountId: context.account.id.int64, accountPeerId: context.account.peerId)
}

/// Sync Peer Info gate: false when a password is configured, the session is locked, and the
/// peer lives in Archive (or the locked-peer cache has not been read yet — fail closed).
public func archivePeerInfoAllowed(context: AccountContext, peerId: EnginePeer.Id) -> Bool {
    return !ArchiveLockSession.shared.isLockedArchivedPeer(peerId, accountId: context.account.id.int64, accountPeerId: context.account.peerId)
}

/// Unlock if needed, then `makePeerInfoController` + push. Use at ungated `fromChat: false`
/// call sites so the central gate returning nil is not a dead end.
public func presentPeerInfoEnsuringArchiveAccess(
    context: AccountContext,
    peer: EnginePeer,
    updatedPresentationData: (initial: PresentationData, signal: Signal<PresentationData, NoError>)? = nil,
    avatarInitiallyExpanded: Bool = false,
    presentUnlock: @escaping (ViewController) -> Void,
    push: @escaping (ViewController) -> Void
) {
    ensureArchivedPeerAccessible(context: context, peerId: peer.id, present: presentUnlock, completion: { result in
        switch result {
        case .cancelled:
            return
        case .unlocked, .notProtected:
            break
        }
        Task { @MainActor in
            context.sharedContext.pushPeerInfoController(
                context: context,
                updatedPresentationData: updatedPresentationData,
                peer: peer,
                mode: .generic,
                avatarInitiallyExpanded: avatarInitiallyExpanded,
                fromChat: false,
                requestsContext: nil,
                source: nil
            ) { infoController in
                push(infoController)
            }
        }
    })
}

/// Relock when the last Archive folder / archived chat / archived Peer Info leaves the stack.
/// Safe to call from `viewWillLeaveNavigation` (`isLeavingNavigation: true`) and
/// `viewDidDisappear` (`isLeavingNavigation: false`); matches the folder-leave helper.
public func relockArchiveSessionIfLeavingArchivedSurface(
    leavingController: UIViewController,
    isLeavingNavigation: Bool,
    context: AccountContext
) {
    guard let generation = ArchiveLockSession.shared.authorizationGeneration(accountId: context.account.id.int64, accountPeerId: context.account.peerId) else {
        return
    }
    // `isLockActive`: leaving an open Saved Messages relocks it when the password locks it alone.
    guard ArchiveLockSession.shared.isLockActive else {
        return
    }
    guard ArchiveLockSession.shared.isUnlocked(accountId: context.account.id.int64, accountPeerId: context.account.peerId) || ArchiveLockSession.shared.isExplicitlyRevealed(accountId: context.account.id.int64, accountPeerId: context.account.peerId) else {
        return
    }
    if let chatList = leavingController as? ChatListControllerImpl, chatList.previewing {
        return
    }
    
    let apply: (Set<EnginePeer.Id>) -> Void = { archivedPeerIds in
        guard ArchiveLockSession.shared.authorizationGeneration(accountId: context.account.id.int64, accountPeerId: context.account.peerId) == generation else {
            return
        }
        guard ArchiveLockSession.shared.isLockActive else {
            return
        }
        guard ArchiveLockSession.shared.isUnlocked(accountId: context.account.id.int64, accountPeerId: context.account.peerId) || ArchiveLockSession.shared.isExplicitlyRevealed(accountId: context.account.id.int64, accountPeerId: context.account.peerId) else {
            return
        }
        guard archiveLockShouldDismiss(leavingController, archivedPeerIds: archivedPeerIds) else {
            return
        }
        
        if let navigationController = leavingController.navigationController {
            let controllers = navigationController.viewControllers
            if let index = controllers.firstIndex(where: { $0 === leavingController }), index + 1 < controllers.count {
                return
            }
            let otherArchiveRemains = controllers.contains { controller in
                if controller === leavingController {
                    return false
                }
                return archiveLockShouldDismiss(controller, archivedPeerIds: archivedPeerIds)
            }
            if otherArchiveRemains {
                return
            }
            if !isLeavingNavigation, controllers.contains(where: { $0 === leavingController }) {
                return
            }
        } else if !isLeavingNavigation {
            return
        }
        
        ArchiveLockSession.shared.relock()
        // Opening the owner's Archive opens the accounts it hides, so closing it closes them too (as Lock Now does).
        // Not from inside a hidden account: relocking would switch away from the account on screen.
        if !HiddenAccountsSession.shared.state.hiddenAccountIds.contains(context.account.id.int64) {
            HiddenAccountsSession.shared.relock()
        }
    }
    
    if let lockedPeerIds = ArchiveLockSession.shared.currentLockedPeerIds(accountId: context.account.id.int64, accountPeerId: context.account.peerId) {
        apply(lockedPeerIds)
    } else {
        let _ = (context.account.postbox.transaction { transaction -> Set<EnginePeer.Id> in
            return archiveLockedPeerIds(transaction: transaction)
        }
        |> deliverOnMainQueue).startStandalone(next: apply)
    }
}

/// The long-press preview of the Archive row is unlocked like the folder itself, and closing it used to leave the
/// session unlocked. Once the preview is gone (with a moment for an opened preview to land on the stack) the Archive
/// relocks unless an Archive surface is on screen.
public func relockArchiveSessionAfterPreview(context: AccountContext, navigationController: UINavigationController?, expectedGeneration: UInt64? = nil) {
    guard let generation = expectedGeneration ?? ArchiveLockSession.shared.authorizationGeneration(accountId: context.account.id.int64, accountPeerId: context.account.peerId) else {
        return
    }
    Queue.mainQueue().after(0.6) { [weak navigationController] in
        guard ArchiveLockSession.shared.authorizationGeneration(accountId: context.account.id.int64, accountPeerId: context.account.peerId) == generation else {
            return
        }
        guard ArchiveLockSession.shared.isLockActive else {
            return
        }
        guard ArchiveLockSession.shared.isUnlocked(accountId: context.account.id.int64, accountPeerId: context.account.peerId) || ArchiveLockSession.shared.isExplicitlyRevealed(accountId: context.account.id.int64, accountPeerId: context.account.peerId) else {
            return
        }
        let apply: (Set<EnginePeer.Id>) -> Void = { archivedPeerIds in
            guard ArchiveLockSession.shared.authorizationGeneration(accountId: context.account.id.int64, accountPeerId: context.account.peerId) == generation else {
                return
            }
            if let navigationController, navigationController.viewControllers.contains(where: { archiveLockShouldDismiss($0, archivedPeerIds: archivedPeerIds) }) {
                return
            }
            ArchiveLockSession.shared.relock()
            // The preview's unlock opened the accounts this Archive hides as well.
            if !HiddenAccountsSession.shared.state.hiddenAccountIds.contains(context.account.id.int64) {
                HiddenAccountsSession.shared.relock()
            }
        }
        if let lockedPeerIds = ArchiveLockSession.shared.currentLockedPeerIds(accountId: context.account.id.int64, accountPeerId: context.account.peerId) {
            apply(lockedPeerIds)
        } else {
            let _ = (context.account.postbox.transaction { transaction -> Set<EnginePeer.Id> in
                return archiveLockedPeerIds(transaction: transaction)
            } |> deliverOnMainQueue).startStandalone(next: apply)
        }
    }
}

/// Wires the shared `ArchiveLockSession` to this account: re-lock on background, and keep its
/// notion of "this account has an Archive password" current. Without the latter every gate stays
/// fail-closed, which would hide the Archive from accounts that never set a password.
/// Both bindings are idempotent, so call this from anywhere that is about to consult the session.
public func bindArchiveLockSession(context: AccountContext) {
    ArchiveLockSession.shared.bindBackgroundRelock(
        applicationIsActive: context.sharedContext.applicationBindings.applicationIsActive,
        applicationInForeground: context.sharedContext.applicationBindings.applicationInForeground
    )
    // Refresh every bind so account switches do not keep a stale primary's prepare/restore.
    // (bindBackgroundRelock itself is first-wins for the subscription only.)
    ArchiveLockSession.shared.willRelockHandler = { [weak context] in
        guard let context else {
            return
        }
        prepareArchivePrivacyOnResignActive(context: context)
    }
    ArchiveLockSession.shared.didBecomeActiveHandler = { [weak context] in
        guard let context else {
            return
        }
        restoreArchivePrivacyOnBecomeActive(context: context)
    }
    ArchiveLockSession.shared.bindPasswordProtection(accountId: context.account.id.int64, accountPeerId: context.account.peerId, isPasswordConfigured: archiveFolderLockSignal(context: context))
    ArchiveLockSession.shared.bindSavedMessagesLock(accountId: context.account.id.int64, isLocked: savedMessagesLockSignal(context: context))
    ArchiveLockSession.shared.bindLockedPeerPolicy(accountId: context.account.id.int64, lockedPeerIds: archiveLockedPeerIdsSignal(context: context))
}

/// Align server-side keepArchivedUnmuted with local force-mute: unmuted
/// archived chats (if any) should stay in Archive rather than auto-unarchiving.
func alignKeepArchivedUnmutedIfNeeded(context: AccountContext) {
    guard ArchiveLockSession.shared.claimKeepArchivedAlign(accountPeerId: context.account.peerId) else {
        return
    }
    let _ = (context.engine.data.get(TelegramEngine.EngineData.Item.Configuration.GlobalPrivacy())
    |> take(1)
    |> deliverOnMainQueue).startStandalone(next: { settings in
        if !settings.keepArchivedUnmuted {
            let _ = context.engine.privacy.updateAccountKeepArchivedUnmuted(value: true).startStandalone()
        }
    })
}

/// Ensures the Archive folder can be opened. If a password is set and the
/// current session is locked, presents a prompt; otherwise proceeds immediately.
public func ensureArchiveUnlocked(
    context: AccountContext,
    forSavedMessages: Bool = false,
    individuallyLockedPeer: EnginePeer.Id? = nil,
    expectedGeneration: UInt64? = nil,
    unlockSession: Bool = true,
    present: @escaping (ViewController) -> Void,
    completion completionImpl: @escaping (ArchiveUnlockResult) -> Void
) {
    let accountId = context.account.id.int64
    let accountPeerId = context.account.peerId
    // ApplicationContext owns the active binding. A retained or asynchronous
    // controller is never allowed to make itself primary by rebinding it.
    let session = ArchiveLockSession.shared
    guard let authorizationGeneration = session.authorizationGeneration(accountId: accountId, accountPeerId: accountPeerId),
          expectedGeneration == nil || expectedGeneration == authorizationGeneration,
          unlockSession || expectedGeneration != nil else {
        completionImpl(.cancelled)
        return
    }
    let legacyGeneration = session.legacyPromptGeneration(accountId: accountId, accountPeerId: accountPeerId)
    func isCurrent() -> Bool {
        if let expectedGeneration {
            return session.authorizationGeneration(accountId: accountId, accountPeerId: accountPeerId) == expectedGeneration
        }
        guard let legacyGeneration else { return false }
        return session.legacyPromptGeneration(accountId: accountId, accountPeerId: accountPeerId) == legacyGeneration
    }
    let completion: (ArchiveUnlockResult) -> Void = { result in
        completionImpl(isCurrent() ? result : .cancelled)
    }
    func acceptAuthentication() -> Bool {
        if let expectedGeneration {
            if !unlockSession {
                // A lock-management mutation needs proof, not an open session.
                return isCurrent()
            }
            return session.unlock(accountId: accountId, accountPeerId: accountPeerId, generation: expectedGeneration)
        }
        // Legacy password AutoFill may temporarily resign active while still
        // in the foreground. Exact login, real background and Lock Now are
        // nevertheless hard revocation boundaries.
        guard let legacyGeneration else { return false }
        return session.unlockAfterLegacyPrompt(accountId: accountId, accountPeerId: accountPeerId, generation: legacyGeneration)
    }

    let _ = (context.engine.data.get(
        TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings)
    )
    |> deliverOnMainQueue).startStandalone(next: { preference in
        guard isCurrent() else {
            completion(.cancelled)
            return
        }
        let settings: ChatArchiveSettings
        if let preference {
            guard let decoded = preference.get(ChatArchiveSettings.self) else { completion(.cancelled); return }
            settings = decoded
        } else {
            settings = .default
        }
        guard settings.pendingCredentialRevision == nil else { completion(.cancelled); return }
        guard let credentialFence = ArchiveProtectionPresentationFence.currentState(accountId: accountId, accountPeerId: accountPeerId),
              credentialFence.revision == nil || credentialFence.presentedRevision(stored: settings.protectionPresentationRevision) != nil else {
            completion(.cancelled)
            return
        }
        guard migrateAndResolvePasswordProtected(context: context, settings: settings) else {
            completion(.notProtected)
            return
        }
        // The password covers only what the owner chose (Archive settings → what it locks).
        let isIndividualLock = individuallyLockedPeer.map(settings.locksPeer) ?? false
        guard isIndividualLock || (forSavedMessages ? settings.locksSavedMessages : settings.locksArchive) else {
            completion(.notProtected)
            return
        }
        if session.isUnlocked(accountId: accountId, accountPeerId: accountPeerId) {
            completion(.unlocked)
            return
        }
        // Protected, but no copy of the verifier is readable anywhere: no password can ever match. Without this the owner
        // is locked out for good (remove and change both need the old password), so let them reset it as the device owner.
        let peerId = context.account.peerId
        if !ArchivePasswordKeychain.hasPassword(peerId: peerId), (settings.passwordVerifier ?? "").isEmpty, settings.legacyLockPasswordHash == nil {
            Logger.shared.log("ArchiveLock", "password configured but no verifier is readable; offering device-owner reset")
            presentLostArchivePasswordRecovery(context: context, expectedGeneration: expectedGeneration ?? authorizationGeneration, unlockSession: unlockSession, present: present, completion: completion)
            return
        }

        // Reserve no authority across a concurrent credential/target mutation.
        // Compare both the durable snapshot and the synchronous receipt at the
        // actual proof, not just at the earlier tap or start of Face ID.
        func validateProof(verifier: String?, requireBiometrics: Bool, answer: @escaping (Bool) -> Void) {
            func matchesFence() -> Bool {
                return isCurrent() && ArchiveProtectionPresentationFence.currentState(accountId: accountId, accountPeerId: accountPeerId) == credentialFence
            }
            guard matchesFence() else { answer(false); return }
            readArchiveProtectionSettingsForConfirmation(context: context, completion: { fresh in
                guard matchesFence(), let fresh, fresh.pendingCredentialRevision == nil,
                      archiveProtectionIdentityMatches(settings, fresh),
                      ArchivePasswordKeychain.loadHash(peerId: peerId) == verifier else { answer(false); return }
                if requireBiometrics {
                    guard fresh.useBiometrics, fresh.biometricsDomainState == settings.biometricsDomainState,
                          session.authorizationGeneration(accountId: accountId, accountPeerId: accountPeerId) == authorizationGeneration else { answer(false); return }
                }
                answer(true)
            })
        }

        func showPasswordPrompt() {
            guard isCurrent() else {
                completion(.cancelled)
                return
            }
            let subject: ArchiveUnlockScreen.Subject = isIndividualLock ? .individualChat : (forSavedMessages ? .savedMessages : .archive)
            presentArchivePasswordAlert(
                context: context,
                title: isIndividualLock ? ArchiveLockLocalizedString.individualChatTitle : ArchiveLockLocalizedString.enterTitle,
                message: isIndividualLock ? ArchiveLockLocalizedString.individualChatPrompt : ArchiveLockLocalizedString.enterText,
                confirmTitle: ArchiveLockLocalizedString.unlock,
                verifyPassword: true,
                onSuccess: {
                    // The password checker can transparently upgrade a legacy
                    // verifier. Capture the resulting verifier, then re-read
                    // the still-current credential and target policy before
                    // publishing the successful account-scoped grant.
                    let proofVerifier = ArchivePasswordKeychain.loadHash(peerId: peerId)
                    validateProof(verifier: proofVerifier, requireBiometrics: false, answer: { permitted in
                        guard permitted, acceptAuthentication() else { completion(.cancelled); return }
                        if settings.useBiometrics, settings.biometricsDomainState == nil, let domainState = LocalAuth.currentBiometricsDomainState(), !domainState.isEmpty {
                            let _ = updateChatArchiveSettings(engine: context.engine) { current in
                                archiveProtectionIdentityMatches(settings, current) && current.useBiometrics && current.biometricsDomainState == nil ? current.withUpdatedBiometricsDomainState(domainState) : current
                            }.startStandalone()
                        }
                        completion(.unlocked)
                    })
                },
                onCancel: {
                    completion(.cancelled)
                },
                allowOwnerReset: true,
                fullScreenSubject: subject,
                expectedGeneration: expectedGeneration,
                ownerResetUnlockSession: unlockSession,
                isCurrentContext: isCurrent,
                passwordVerificationAdmission: { answer in
                    // Check before matchesPassword can restore a backup verifier.
                    let verifier = ArchivePasswordKeychain.loadHash(peerId: peerId)
                    validateProof(verifier: verifier, requireBiometrics: false, answer: answer)
                },
                onOwnerResetSuccess: { completion(.unlocked) }
            )
        }

        // Face ID/Touch ID is a convenience on top of the password, not a replacement for
        // it: it only ever grants access this way when the account already has a password
        // set (checked above) and the user opted in per-account. A cancel/failure always
        // falls through to the password prompt — never a dead end.
        if settings.useBiometrics, LocalAuth.biometricAuthentication != nil {
            // One Face ID at a time per account: a double tap on the Archive row started two evaluations, the second
            // failed, and its password screen came up over an Archive the first had already opened.
            let biometricPeerId = context.account.peerId
            let biometricVerifier = ArchivePasswordKeychain.loadHash(peerId: biometricPeerId)
            if archiveBiometricsInFlight.contains(biometricPeerId) {
                completion(.cancelled)
                return
            }
            archiveBiometricsInFlight.insert(biometricPeerId)
            var releasedBiometrics = false
            let releaseBiometrics = {
                guard !releasedBiometrics else {
                    return
                }
                releasedBiometrics = true
                archiveBiometricsInFlight.remove(biometricPeerId)
            }
            // Biometric UI resigns active; suppress Archive background-relock for that window
            // so Face ID does not clear reveal / dismiss the folder mid-unlock. Always end
            // suppress on next *or* completion so a cancelled auth cannot stick the counter.
            guard ArchiveLockSession.shared.beginSuppressBackgroundRelock(accountId: accountId, accountPeerId: accountPeerId, generation: authorizationGeneration) else {
                releaseBiometrics()
                completion(.cancelled)
                return
            }
            var endedSuppress = false
            let endSuppress = {
                guard !endedSuppress else {
                    return
                }
                endedSuppress = true
                ArchiveLockSession.shared.endSuppressBackgroundRelock(accountId: accountId, accountPeerId: accountPeerId, generation: authorizationGeneration)
            }
            var receivedBiometricResult = false
            let _ = (LocalAuth.auth(reason: ArchiveLockLocalizedString.biometricReason)
            |> deliverOnMainQueue).start(next: { success, domainState in
                guard !receivedBiometricResult else { return }
                receivedBiometricResult = true
                endSuppress()
                guard isCurrent() else {
                    releaseBiometrics()
                    completion(.cancelled)
                    return
                }
                if success {
                    guard let trusted = settings.biometricsDomainState, !trusted.isEmpty,
                          let domainState, !domainState.isEmpty else {
                        Logger.shared.log("ArchiveLock", "missing biometric enrolment evidence; asking for password")
                        releaseBiometrics()
                        showPasswordPrompt()
                        return
                    }
                    guard domainState == trusted else {
                        // Enrollment changed: only a password can authorize access now.
                        Logger.shared.log("ArchiveLock", "biometric enrollment changed; biometrics disabled for the Archive")
                        let _ = updateChatArchiveSettings(engine: context.engine) { current in
                            archiveProtectionIdentityMatches(settings, current) && current.biometricsDomainState == settings.biometricsDomainState
                                ? current.withUpdatedUseBiometrics(false).withUpdatedBiometricsDomainState(nil) : current
                        }.startStandalone()
                        releaseBiometrics()
                        showPasswordPrompt()
                        return
                    }
                    // Native biometric success is not a grant by itself:
                    // a pending/changed credential, target or enrollment revokes it.
                    validateProof(verifier: biometricVerifier, requireBiometrics: true, answer: { permitted in
                        releaseBiometrics()
                        guard permitted, biometricVerifier != nil, acceptAuthentication() else {
                            completion(.cancelled)
                            return
                        }
                        ArchivePasswordKeychain.clearFailureState(peerId: peerId)
                        completion(.unlocked)
                    })
                } else {
                    releaseBiometrics()
                    showPasswordPrompt()
                }
            }, completed: {
                if !receivedBiometricResult {
                    receivedBiometricResult = true
                    endSuppress()
                    releaseBiometrics()
                    completion(.cancelled)
                }
            })
        } else {
            showPasswordPrompt()
        }
    })
}

/// Exact peer coverage, independent of the current session's unlock. A V2 row
/// preview consults this before constructing a preview, even if its row was
/// just redacted or the legacy locked-peer cache has not caught up.
public enum ArchivePeerLockStatus {
    case notProtected
    case protected
    case individual(ChatArchiveSettings)
}

public func archivePeerLockStatusSignal(context: AccountContext, peerId: EnginePeer.Id) -> Signal<ArchivePeerLockStatus, NoError> {
    return combineLatest(
        context.engine.data.subscribe(TelegramEngine.EngineData.Item.Messages.ChatListGroup(id: peerId)),
        context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings))
    )
    |> map { group, preference -> ArchivePeerLockStatus in
        let settings: ChatArchiveSettings
        if let preference {
            guard let decoded = preference.get(ChatArchiveSettings.self) else { return .protected }
            settings = decoded
        } else {
            settings = .default
        }
        if settings.pendingCredentialRevision != nil { return .protected }
        guard archiveIsPasswordProtected(peerId: context.account.peerId, settings: settings) else {
            return .notProtected
        }
        if settings.individuallyLockedPeers.contains(peerId) {
            return .individual(settings)
        }
        let covered = peerId == context.account.peerId ? settings.locksSavedMessages : (group == .archive && settings.locksArchive)
        return covered ? .protected : .notProtected
    }
}

/// Gate for opening a specific peer that may live in the Archive.
public func ensureArchivedPeerAccessible(
    context: AccountContext,
    peerId: EnginePeer.Id,
    expectedGeneration: UInt64? = nil,
    unlockSession: Bool = true,
    present: @escaping (ViewController) -> Void,
    completion: @escaping (ArchiveUnlockResult) -> Void
) {
    let session = ArchiveLockSession.shared
    let accountId = context.account.id.int64
    let accountPeerId = context.account.peerId
    guard let generation = session.authorizationGeneration(accountId: accountId, accountPeerId: accountPeerId),
          expectedGeneration == nil || expectedGeneration == generation,
          unlockSession || expectedGeneration != nil else {
        completion(.cancelled)
        return
    }
    let legacyGeneration = session.legacyPromptGeneration(accountId: accountId, accountPeerId: accountPeerId)
    func isCurrent() -> Bool {
        if let expectedGeneration {
            return session.authorizationGeneration(accountId: accountId, accountPeerId: accountPeerId) == expectedGeneration
        }
        guard let legacyGeneration else { return false }
        return session.legacyPromptGeneration(accountId: accountId, accountPeerId: accountPeerId) == legacyGeneration
    }
    let _ = (combineLatest(
        context.engine.data.get(TelegramEngine.EngineData.Item.Messages.ChatListGroup(id: peerId)),
        context.engine.data.get(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings))
    )
    |> deliverOnMainQueue).startStandalone(next: { group, preference in
        guard isCurrent() else {
            completion(.cancelled)
            return
        }
        let settings: ChatArchiveSettings
        if let preference {
            guard let decoded = preference.get(ChatArchiveSettings.self) else { completion(.cancelled); return }
            settings = decoded
        } else {
            settings = .default
        }
        guard settings.pendingCredentialRevision == nil else { completion(.cancelled); return }
        guard let fence = ArchiveProtectionPresentationFence.currentState(accountId: accountId, accountPeerId: accountPeerId),
              fence.revision == nil || fence.presentedRevision(stored: settings.protectionPresentationRevision) != nil else {
            completion(.cancelled)
            return
        }
        let protected = migrateAndResolvePasswordProtected(context: context, settings: settings)
        let isSavedMessages = peerId == context.account.peerId
        let covered = settings.individuallyLockedPeers.contains(peerId) || (isSavedMessages ? settings.locksSavedMessages : (group == .archive && settings.locksArchive))
        guard covered, protected else {
            completion(.notProtected)
            return
        }
        if session.isUnlocked(accountId: accountId, accountPeerId: accountPeerId) {
            completion(.unlocked)
            return
        }
        ensureArchiveUnlocked(context: context, forSavedMessages: isSavedMessages, individuallyLockedPeer: peerId, expectedGeneration: expectedGeneration, unlockSession: unlockSession, present: present, completion: { result in
            completion(isCurrent() ? result : .cancelled)
        })
    })
}

private var activePasswordPrompts: Set<EnginePeer.Id> = []
private var archiveBiometricsInFlight: Set<EnginePeer.Id> = []

private func presentArchivePasswordAlert(
    context: AccountContext,
    title: String,
    message: String?,
    confirmTitle: String,
    verifyPassword: Bool,
    onSuccess: @escaping () -> Void,
    onCancel: @escaping () -> Void,
    capturePassword: ((String) -> Bool)? = nil,
    capturePasswordAsync: ((String, @escaping (Bool) -> Void) -> Void)? = nil,
    passwordPeerId: EnginePeer.Id? = nil,
    allowOwnerReset: Bool = false,
    fullScreenSubject: ArchiveUnlockScreen.Subject? = nil,
    expectedGeneration: UInt64? = nil,
    ownerResetUnlockSession: Bool = true,
    isCurrentContext: (() -> Bool)? = nil,
    passwordVerificationAdmission: ((@escaping (Bool) -> Void) -> Void)? = nil,
    onOwnerResetSuccess: (() -> Void)? = nil
) {
    func isCurrent() -> Bool {
        guard isCurrentContext?() ?? true else { return false }
        return expectedGeneration == nil || ArchiveLockSession.shared.authorizationGeneration(accountId: context.account.id.int64, accountPeerId: context.account.peerId) == expectedGeneration
    }
    guard isCurrent() else {
        onCancel()
        return
    }
    // The account whose password is asked for: this one, or a hidden account opened from it.
    let peerId = passwordPeerId ?? context.account.peerId
    
    // R07: Single-flight prompt ownership
    if activePasswordPrompts.contains(peerId) {
        // Every caller must receive a terminal result, including duplicate requests.
        onCancel()
        return
    }
    activePasswordPrompts.insert(peerId)
    
    let wrappedOnSuccess: () -> Void = {
        activePasswordPrompts.remove(peerId)
        if isCurrent() {
            onSuccess()
        } else {
            onCancel()
        }
    }
    let wrappedOnCancel: () -> Void = {
        activePasswordPrompts.remove(peerId)
        onCancel()
    }
    
    func admitPasswordAttempt(_ answer: @escaping (Bool) -> Void) {
        guard isCurrent() else { answer(false); return }
        if let passwordVerificationAdmission {
            passwordVerificationAdmission { permitted in answer(permitted && isCurrent()) }
        } else { answer(true) }
    }

    let strings = context.sharedContext.currentPresentationData.with { $0 }.strings

    func cooldownMessage(_ remaining: Double) -> String {
        return ArchiveLockLocalizedString.tooManyAttempts(seconds: max(1, Int(remaining.rounded(.up))))
    }

    // Owner escape hatch: the password is forgotten or stops matching. Device-owner authentication (device passcode /
    // biometrics) must pass before anything is wiped.
    func runOwnerReset() {
        guard isCurrent(), let generation = ArchiveLockSession.shared.authorizationGeneration(accountId: context.account.id.int64, accountPeerId: context.account.peerId) else {
            wrappedOnCancel()
            return
        }
        guard ArchiveLockSession.shared.beginSuppressBackgroundRelock(accountId: context.account.id.int64, accountPeerId: context.account.peerId, generation: generation) else {
            wrappedOnCancel()
            return
        }
        var didReceiveResult = false
        let endSuppress = {
            ArchiveLockSession.shared.endSuppressBackgroundRelock(accountId: context.account.id.int64, accountPeerId: context.account.peerId, generation: generation)
        }
        let _ = (LocalAuth.authenticateDeviceOwner(reason: ArchiveLockLocalizedString.lostReason)
        |> deliverOnMainQueue).startStandalone(next: { result in
            guard !didReceiveResult else { return }
            didReceiveResult = true
            endSuppress()
            guard result == true, ArchiveLockSession.shared.authorizationGeneration(accountId: context.account.id.int64, accountPeerId: context.account.peerId) == generation else {
                wrappedOnCancel()
                return
            }
            // Transfer prompt ownership to the replacement-password flow. Keeping this
            // entry would make setArchivePassword reject its own prompt as a duplicate.
            activePasswordPrompts.remove(peerId)
            Logger.shared.log("ArchiveLock", "owner-reset requested from the unlock prompt")
            resetArchivePasswordAfterDeviceOwnerAuth(context: context, expectedGeneration: generation, unlockSession: ownerResetUnlockSession, present: { _ in
                // `setArchivePassword` presents its own alerts internally; this hook is
                // currently unused by that path and exists for signature compatibility.
            }, completion: { unlockResult in
                switch unlockResult {
                case .unlocked:
                    if let onOwnerResetSuccess {
                        activePasswordPrompts.remove(peerId)
                        if isCurrent() { onOwnerResetSuccess() } else { onCancel() }
                    } else { wrappedOnSuccess() }
                case .cancelled, .notProtected:
                    wrappedOnCancel()
                }
            })
        }, completed: {
            if !didReceiveResult {
                didReceiveResult = true
                endSuppress()
                wrappedOnCancel()
            }
        })
    }

    // Scenes 27 and 53: the unlock asks on a full screen that stays up across wrong attempts. Same checks as the alert:
    // the Keychain cooldown is consulted before every attempt, failures are recorded, and leaving the screen cancels.
    func showFullScreen(subject: ArchiveUnlockScreen.Subject) {
        var finished = false
        var verifying = false
        let screen = ArchiveUnlockScreen(context: context, subject: subject, message: subject == .hiddenAccount ? message : nil, confirmTitle: confirmTitle, resetTitle: allowOwnerReset ? ArchiveLockLocalizedString.lostReset : nil)
        let initialCooldown = ArchivePasswordKeychain.remainingCooldown(peerId: peerId)
        if initialCooldown > 0 {
            screen.showMessage(cooldownMessage(initialCooldown), isError: true)
        }
        screen.cancel = {
            guard !finished else { return }
            finished = true
            wrappedOnCancel()
        }
        screen.submit = { [weak screen] text in
            guard !finished, !verifying, let screen else { return }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            verifying = true
            admitPasswordAttempt { [weak screen] admitted in
                verifying = false
                guard !finished, let screen else { return }
                guard admitted else {
                    finished = true
                    screen.close()
                    wrappedOnCancel()
                    return
                }
                let cooldown = ArchivePasswordKeychain.remainingCooldown(peerId: peerId)
                if cooldown > 0 {
                    screen.showMessage(cooldownMessage(cooldown), isError: true)
                    return
                }
                let matched = ArchivePasswordKeychain.matchesPassword(trimmed, peerId: peerId)
                if matched {
                    ArchivePasswordKeychain.clearFailureState(peerId: peerId)
                    finished = true
                    screen.close()
                    wrappedOnSuccess()
                } else {
                    ArchivePasswordKeychain.recordFailure(peerId: peerId)
                    let remaining = ArchivePasswordKeychain.remainingCooldown(peerId: peerId)
                    if remaining > 0 {
                        screen.showMessage(cooldownMessage(remaining), isError: true)
                    } else {
                        let attemptsLeft = max(0, 5 - ArchivePasswordKeychain.failureCount(peerId: peerId))
                        screen.showMessage(ArchiveLockLocalizedString.incorrectPassword(attemptsLeft: attemptsLeft), isError: true)
                    }
                }
            }
        }
        if allowOwnerReset {
            screen.resetOwner = { [weak screen] in
                guard !finished, let screen else { return }
                finished = true
                screen.close()
                runOwnerReset()
            }
        }
        presentArchiveUnlockScreen(context: context, screen: screen, onUnavailableHost: {
            guard !finished else { return }
            finished = true
            wrappedOnCancel()
        })
    }

    func show(messageOverride: String?) {
        guard isCurrent() else {
            wrappedOnCancel()
            return
        }
        // The failure/cooldown counter is Keychain-backed (ArchivePasswordKeychain), not a
        // local variable, so cancelling and reopening this prompt can't be used to reset an
        // attempt limit — see ArchivePasswordKeychain's brute-force throttling section.
        if verifyPassword {
            let remaining = ArchivePasswordKeychain.remainingCooldown(peerId: peerId)
            if remaining > 0 {
                let cooldownAlert = UIAlertController(title: title, message: cooldownMessage(remaining), preferredStyle: .alert)
                cooldownAlert.addAction(UIAlertAction(title: strings.Common_OK, style: .cancel, handler: { _ in
                    wrappedOnCancel()
                }))
                presentUIAlert(context: context, alert: cooldownAlert, onUnavailableHost: wrappedOnCancel)
                return
            }
        }

        let alert = UIAlertController(title: title, message: messageOverride ?? message, preferredStyle: .alert)
        alert.addTextField { field in
            field.isSecureTextEntry = true
            field.placeholder = ArchiveLockLocalizedString.passwordPlaceholder
            // A placeholder disappears on typing; keep the actual secure field's
            // localized name available to VoiceOver throughout entry.
            field.accessibilityLabel = ArchiveLockLocalizedString.passwordPlaceholder
            field.accessibilityIdentifier = "archive.password.input"
            field.autocorrectionType = .no
            field.autocapitalizationType = .none
            field.returnKeyType = .done
        }
        alert.addAction(UIAlertAction(title: strings.Common_Cancel, style: .cancel, handler: { _ in
            wrappedOnCancel()
        }))
        alert.addAction(UIAlertAction(title: confirmTitle, style: .default, handler: { [weak alert] _ in
            guard let alert else { return }
            guard isCurrent() else {
                wrappedOnCancel()
                return
            }
            let trimmed = (alert.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if verifyPassword {
                admitPasswordAttempt { admitted in
                    guard admitted else { wrappedOnCancel(); return }
                    let cooldown = ArchivePasswordKeychain.remainingCooldown(peerId: peerId)
                    guard cooldown <= 0 else {
                        show(messageOverride: cooldownMessage(cooldown))
                        return
                    }
                    let matched = ArchivePasswordKeychain.matchesPassword(trimmed, peerId: peerId)
                    if matched {
                        ArchivePasswordKeychain.clearFailureState(peerId: peerId)
                        wrappedOnSuccess()
                    } else {
                        ArchivePasswordKeychain.recordFailure(peerId: peerId)
                        let remaining = ArchivePasswordKeychain.remainingCooldown(peerId: peerId)
                        Queue.mainQueue().after(0.3) {
                            if remaining > 0 {
                                show(messageOverride: cooldownMessage(remaining))
                            } else {
                                let attemptsLeft = max(0, 5 - ArchivePasswordKeychain.failureCount(peerId: peerId))
                                show(messageOverride: ArchiveLockLocalizedString.incorrectPassword(attemptsLeft: attemptsLeft))
                            }
                        }
                    }
                }
            } else if capturePassword != nil || capturePasswordAsync != nil {
                if trimmed.isEmpty {
                    wrappedOnCancel()
                } else {
                    Queue.mainQueue().after(0.2) {
                        guard isCurrent() else {
                            wrappedOnCancel()
                            return
                        }
                        let confirm = UIAlertController(title: ArchiveLockLocalizedString.confirmTitle, message: ArchiveLockLocalizedString.confirmText, preferredStyle: .alert)
                        confirm.addTextField { field in
                            field.isSecureTextEntry = true
                            field.placeholder = ArchiveLockLocalizedString.passwordPlaceholder
                            field.accessibilityLabel = ArchiveLockLocalizedString.passwordPlaceholder
                            field.accessibilityIdentifier = "archive.password.confirm"
                            field.autocorrectionType = .no
                            field.autocapitalizationType = .none
                        }
                        confirm.addAction(UIAlertAction(title: strings.Common_Cancel, style: .cancel, handler: { _ in
                            wrappedOnCancel()
                        }))
                        confirm.addAction(UIAlertAction(title: strings.Common_Done, style: .default, handler: { [weak confirm] _ in
                            guard let confirm else { return }
                            guard isCurrent() else {
                                wrappedOnCancel()
                                return
                            }
                            let confirmValue = (confirm.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                            if confirmValue == trimmed {
                                let finish: (Bool) -> Void = { success in
                                    guard isCurrent() else { wrappedOnCancel(); return }
                                    if success {
                                        wrappedOnSuccess()
                                    } else {
                                        Queue.mainQueue().after(0.3) {
                                            show(messageOverride: ArchiveLockLocalizedString.storageError)
                                        }
                                    }
                                }
                                if let capturePasswordAsync {
                                    capturePasswordAsync(trimmed, finish)
                                } else if let capturePassword {
                                    finish(capturePassword(trimmed))
                                }
                            } else {
                                Queue.mainQueue().after(0.3) {
                                    show(messageOverride: ArchiveLockLocalizedString.passwordsDoNotMatch)
                                }
                            }
                        }))
                        presentUIAlert(context: context, alert: confirm, onUnavailableHost: wrappedOnCancel)
                    }
                }
            } else {
                wrappedOnCancel()
            }
        }))
        if verifyPassword, allowOwnerReset {
            // Owner escape hatch: the password is forgotten or stops matching. Device-owner
            // authentication (device passcode / biometrics) must pass before anything is wiped.
            // Added after the confirm action: the alert keeps Cancel = action 0, Confirm = action 1,
            // which the ArchiveLock regression slice relies on to drive the prompt.
            alert.addAction(UIAlertAction(title: ArchiveLockLocalizedString.lostReset, style: .destructive, handler: { [weak alert] _ in
                guard let alert else { return }
                alert.dismiss(animated: false)
                runOwnerReset()
            }))
        }
        presentUIAlert(context: context, alert: alert, onUnavailableHost: wrappedOnCancel)
    }
    
    if verifyPassword, let fullScreenSubject {
        showFullScreen(subject: fullScreenSubject)
    } else {
        show(messageOverride: nil)
    }
}

private var archiveAlertThemeSubscriptionKey: UInt8 = 0

private final class ArchiveAlertThemeSubscription {
    let disposable = MetaDisposable()

    deinit {
        self.disposable.dispose()
    }
}

private func presentUIAlert(context: AccountContext, alert: UIAlertController, onUnavailableHost: @escaping () -> Void) {
    let subscription = ArchiveAlertThemeSubscription()
    // The alert owns its subscription, which captures the alert only weakly.
    // Releasing a dismissed alert disposes immediately, even if the theme never changes.
    objc_setAssociatedObject(alert, &archiveAlertThemeSubscriptionKey, subscription, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    subscription.disposable.set((context.sharedContext.presentationData |> deliverOnMainQueue).startStrict(next: { [weak alert] presentationData in
        guard let alert = alert else { return }
        let theme = presentationData.theme
        if #available(iOS 13.0, *) {
            alert.overrideUserInterfaceStyle = theme.overallDarkAppearance ? .dark : .light
        }
        alert.view.tintColor = theme.actionSheet.controlAccentColor
        for textField in alert.textFields ?? [] {
            textField.keyboardAppearance = theme.rootController.keyboardColor.keyboardAppearance
        }
    }))
    
    if let host = context.sharedContext.applicationBindings.getTopWindow()?.rootViewController {
        var presenter = host
        while let presented = presenter.presentedViewController, !presented.isBeingDismissed {
            presenter = presented
        }
        // UIKit drops a presentation silently when the presenter is busy (another alert still dismissing). A prompt
        // that never shows never answers, and its single-flight entry then cancelled every later prompt for the
        // account until the app restarted, so a presentation that did not take is treated as an unavailable host.
        // `didPresent` is set only by UIKit's own completion, so an alert already answered and dismissed is never
        // mistaken for one that was not shown.
        let didPresent = Atomic<Bool>(value: false)
        presenter.present(alert, animated: true, completion: {
            let _ = didPresent.swap(true)
        })
        Queue.mainQueue().after(1.0) { [weak alert] in
            if didPresent.with({ $0 }) {
                return
            }
            if let alert, alert.presentingViewController != nil || alert.isBeingPresented {
                return
            }
            Logger.shared.log("ArchiveLock", "password alert was not presented; releasing the prompt")
            onUnavailableHost()
        }
    } else {
        onUnavailableHost()
    }
}

private final class ArchiveCoveredController {
    weak var controller: UIViewController?
    init(_ controller: UIViewController) {
        self.controller = controller
    }
}

/// A composited Window1 lease; independent App Lock, import and another
/// Archive operation can coexist without replacing or releasing this cover.
/// No account data is displayed on its explicit, accessible recovery surface.
final class ArchiveProtectionCommitCover: WindowCoveringView {
    weak var privacyWindow: Window1?
    private weak var originalRoot: NavigationController?
    private var originalControllers: [ArchiveCoveredController] = []
    private var acknowledgedRootRetirement = false
    private var acknowledgedSignedOutRetirement = false
    private var leaseId: UUID?
    private var observer: NSObjectProtocol?
    private var recoveryAction: (() -> Void)?
    // Installed from the start of a pending database operation, independently
    // of its later retry UI. Exact retired-root proof never waits on Postbox.
    private var pendingRetirementAction: (() -> Void)?
    private let recoveryLabel = UILabel()
    private let retryButton = UIButton(type: .system)
    private let recoveryStack = UIStackView()

    init(window: Window1, root: NavigationController, context: AccountContext) {
        self.privacyWindow = window
        self.originalRoot = root
        super.init(frame: .zero)
        let theme = context.sharedContext.currentPresentationData.with({ $0 }).theme
        self.backgroundColor = theme.chatList.backgroundColor.withAlphaComponent(1.0)
        self.accessibilityViewIsModal = true
        self.isUserInteractionEnabled = true
        self.recoveryLabel.text = ArchiveLockLocalizedString.closeRecovery
        self.recoveryLabel.font = UIFont.preferredFont(forTextStyle: .body)
        self.recoveryLabel.adjustsFontForContentSizeCategory = true
        self.recoveryLabel.numberOfLines = 0
        self.recoveryLabel.textAlignment = .center
        self.recoveryLabel.textColor = theme.list.itemPrimaryTextColor
        self.retryButton.setTitle(ArchiveLockLocalizedString.retryClose, for: .normal)
        self.retryButton.titleLabel?.font = UIFont.preferredFont(forTextStyle: .headline)
        self.retryButton.titleLabel?.adjustsFontForContentSizeCategory = true
        self.retryButton.titleLabel?.numberOfLines = 0
        self.retryButton.setTitleColor(theme.list.itemAccentColor, for: .normal)
        self.retryButton.accessibilityIdentifier = "archive.protection.retryClose"
        self.retryButton.addTarget(self, action: #selector(self.retryProtectionClose), for: .touchUpInside)
        self.recoveryStack.axis = .vertical
        self.recoveryStack.alignment = .fill
        self.recoveryStack.spacing = 12.0
        self.recoveryStack.addArrangedSubview(self.recoveryLabel)
        self.recoveryStack.addArrangedSubview(self.retryButton)
        self.recoveryStack.translatesAutoresizingMaskIntoConstraints = false
        self.recoveryStack.isHidden = true
        self.addSubview(self.recoveryStack)
        NSLayoutConstraint.activate([
            self.recoveryStack.centerXAnchor.constraint(equalTo: self.safeAreaLayoutGuide.centerXAnchor),
            self.recoveryStack.centerYAnchor.constraint(equalTo: self.safeAreaLayoutGuide.centerYAnchor),
            self.recoveryStack.leadingAnchor.constraint(greaterThanOrEqualTo: self.safeAreaLayoutGuide.leadingAnchor, constant: 20.0),
            self.recoveryStack.trailingAnchor.constraint(lessThanOrEqualTo: self.safeAreaLayoutGuide.trailingAnchor, constant: -20.0),
            self.recoveryStack.widthAnchor.constraint(lessThanOrEqualToConstant: 440.0),
            self.retryButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44.0)
        ])
        // Track previous content outside the old root too. An account change
        // alone is not proof that its retained overlay has disappeared.
        let capture: (UIViewController) -> Void = { [weak self] controller in
            guard let self else { return }
            if archivePrivacyTracksController(controller) {
                if !self.originalControllers.contains(where: { $0.controller === controller }) {
                    self.originalControllers.append(ArchiveCoveredController(controller))
                }
            }
        }
        root.viewControllers.forEach(capture)
        root.forEachController { contained in
            if let controller = contained as? UIViewController { capture(controller) }
            return true
        }
        root.overlayControllers.forEach(capture)
        root.globalOverlayControllers.forEach(capture)
        window.forEachViewController { controller in
            if let controller = controller as? UIViewController { capture(controller) }
            return true
        }
        self.leaseId = window.acquirePrivacyCover(self)
        self.observer = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            self?.retryProtectionClose()
        }
    }

    required init?(coder: NSCoder) {
        return nil
    }

    var isHeld: Bool { self.leaseId != nil && self.privacyWindow != nil }

    func release() {
        guard let id = self.leaseId else { return }
        self.leaseId = nil
        self.recoveryAction = nil
        self.pendingRetirementAction = nil
        if let observer = self.observer {
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }
        self.privacyWindow?.releasePrivacyCover(id)
    }

    deinit {
        if let observer = self.observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    func waitForRecovery(_ action: @escaping () -> Void) {
        guard self.isHeld else { return }
        self.recoveryAction = action
        self.recoveryStack.isHidden = false
        UIAccessibility.post(notification: .screenChanged, argument: self.recoveryLabel)
    }

    func watchPendingRetirement(_ action: (() -> Void)?) {
        guard self.isHeld else { return }
        self.pendingRetirementAction = action
    }

    func clearRecoveryAction() {
        self.recoveryAction = nil
        self.recoveryStack.isHidden = true
    }

    @objc private func retryProtectionClose() {
        guard self.isHeld, let action = self.recoveryAction else { return }
        // One attempt per explicit tap or real lifecycle event; no idle retry loop.
        self.recoveryAction = nil
        self.recoveryStack.isHidden = true
        action()
    }

    override func windowRootDidChange() {
        self.pendingRetirementAction?()
        self.retryProtectionClose()
    }

    override func windowRootDidRetire(_ root: UIViewController, signedOut: Bool) {
        guard root === self.originalRoot else { return }
        self.acknowledgedRootRetirement = true
        self.acknowledgedSignedOutRetirement = signedOut
        self.pendingRetirementAction?()
        self.retryProtectionClose()
    }

    // A stale operation may release its own lease only after a different
    // account's authoritative root is present and the old visual/AX surfaces
    // are actually gone. Never close another account's navigation from here.
    func currentRootContext(accountId: Int64, accountPeerId: EnginePeer.Id) -> AccountContext? {
        guard let root = self.privacyWindow?.viewController as? NavigationController else { return nil }
        var controllers = root.viewControllers
        if let tab = root.viewControllers.first as? TabBarController { controllers.append(contentsOf: tab.controllers) }
        for controller in controllers {
            if let list = controller as? ChatListController, case .chatList(groupId: .root) = list.location,
               list.context.account.id.int64 == accountId, list.context.account.peerId == accountPeerId {
                return list.context
            }
        }
        return nil
    }

    func originalAccountRetired(accountId: Int64, accountPeerId: EnginePeer.Id) -> Bool {
        guard self.acknowledgedRootRetirement, let window = self.privacyWindow,
              self.originalRoot?.viewIfLoaded?.window == nil,
              self.originalRoot?.viewControllers.isEmpty != false else { return false }
        guard self.originalControllers.allSatisfy({ item in
            guard let view = item.controller?.viewIfLoaded else { return true }
            return view.window == nil || (view.isHidden && view.accessibilityElementsHidden)
        }) else { return false }
        // An explicit completed logout has no authorized chat-list root.
        // The AppDelegate acknowledgement is bound to THIS outgoing root;
        // neither a transient nil root nor a stale session flag can prove it.
        if self.acknowledgedSignedOutRetirement, window.viewController == nil, window.topLevelOverlayControllers.isEmpty {
            var oldPresentationRemains = false
            window.forEachViewController { contained in
                if let controller = contained as? UIViewController, archivePrivacyTracksController(controller),
                   let view = controller.viewIfLoaded, view.window != nil, !view.isHidden || !view.accessibilityElementsHidden {
                    oldPresentationRemains = true
                }
                return true
            }
            return !oldPresentationRemains
        }
        guard let root = window.viewController as? NavigationController, root !== self.originalRoot else { return false }
        var controllers = root.viewControllers
        if let tab = root.viewControllers.first as? TabBarController { controllers.append(contentsOf: tab.controllers) }
        return controllers.contains { controller in
            guard let list = controller as? ChatListController, case .chatList(groupId: .root) = list.location,
                  (list.context.account.id.int64 != accountId || list.context.account.peerId != accountPeerId),
                  ArchiveLockSession.shared.authorizationGeneration(accountId: list.context.account.id.int64, accountPeerId: list.context.account.peerId) != nil else { return false }
            return true
        }
    }
}

func beginArchiveProtectionCommitCover(context: AccountContext) -> ArchiveProtectionCommitCover? {
    guard let window = context.sharedContext.mainWindow, let root = window.viewController as? NavigationController,
          !rootChatLists(navigationController: root, context: context).isEmpty else { return nil }
    return ArchiveProtectionCommitCover(window: window, root: root, context: context)
}

/// Read an authoritative scope from the account's own Postbox. Recovery may
/// accept a verified, already removed password, but not an unreadable mirror.
private func confirmedArchiveClosePolicy(context: AccountContext, expectedRevision: String?, allowRemoved: Bool) -> Signal<ArchiveConfirmedScreenPolicy?, NoError> {
    return context.account.postbox.transaction { transaction -> ArchiveConfirmedScreenPolicy? in
        guard let state = transaction.getState() as? AuthorizedAccountState, state.peerId == context.account.peerId else { return nil }
        let entry = transaction.getPreferencesEntry(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings)
        guard let settings = (entry == nil ? ChatArchiveSettings.default : entry?.get(ChatArchiveSettings.self)),
              settings.pendingCredentialRevision == nil,
              expectedRevision == nil || settings.protectionPresentationRevision == expectedRevision else { return nil }
        if !settings.isPasswordConfigured {
            guard allowRemoved, !archiveIsPasswordProtected(peerId: context.account.peerId, settings: settings),
                  ArchivePasswordKeychain.definitelyAbsentForVisibleExport(peerId: context.account.peerId) else { return nil }
            return ArchiveConfirmedScreenPolicy(revision: settings.protectionPresentationRevision, archiveFolderProtected: false, lockedPeerIds: [])
        }
        var lockedPeerIds = archiveLockedPeerIds(transaction: transaction)
        if settings.isSavedMessagesLocked { lockedPeerIds.insert(context.account.peerId) }
        return ArchiveConfirmedScreenPolicy(revision: settings.protectionPresentationRevision, archiveFolderProtected: settings.isArchiveLocked, lockedPeerIds: lockedPeerIds)
    }
    |> deliverOnMainQueue
    |> timeout(5.0, queue: Queue.mainQueue(), alternate: .single(nil))
}

private func readConfirmedArchiveClosePolicy(context: AccountContext, expectedRevision: String?, allowRemoved: Bool, completion: @escaping (ArchiveConfirmedScreenPolicy?) -> Void) {
    var answered = false
    func answer(_ policy: ArchiveConfirmedScreenPolicy?) {
        guard !answered else { return }
        answered = true
        completion(policy)
    }
    let _ = confirmedArchiveClosePolicy(context: context, expectedRevision: expectedRevision, allowRemoved: allowRemoved).startStandalone(next: answer, completed: { answer(nil) })
}

private func lockedArchivePresentationRevisionMatches(_ settings: ChatArchiveSettings, expectedRevision: String?) -> Bool {
    // The credential writer owns its pending revision until exact durable
    // completion. A concurrent presentation-only refresh must not alter the
    // old receipt under that CAS and strand its new Keychain verifier.
    return settings.pendingCredentialRevision == nil && settings.protectionPresentationRevision == expectedRevision
}

/// Create a new opaque *presentation only* receipt after the session is
/// locked. All decoded policy and credential fields are preserved except
/// for this UUID; no password/target changes, no default on corruption.
private func persistLockedArchivePresentationRevision(context: AccountContext, generation: UInt64, expectedRevision: String?, allowRemoved: Bool, completion: @escaping (String?) -> Void) {
    let accountId = context.account.id.int64
    let peerId = context.account.peerId
    guard ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: peerId) == generation,
          !ArchiveLockSession.shared.isUnlocked(accountId: accountId, accountPeerId: peerId),
          !ArchiveLockSession.shared.isExplicitlyRevealed(accountId: accountId, accountPeerId: peerId),
          let ticket = ArchiveProtectionPresentationFence.begin(accountId: accountId, accountPeerId: peerId, generation: generation, requiresLocked: true) else { completion(nil); return }
    var answered = false
    func answer(_ value: String?) {
        guard !answered else { return }
        answered = true
        completion(value)
    }
    // A timeout can only reveal the retry UI, never rollback an uncertain
    // transaction or remove the opaque presentation mask.
    Queue.mainQueue().after(5.0) { answer(nil) }
    let _ = (context.account.postbox.transaction { transaction -> Bool in
        guard let state = transaction.getState() as? AuthorizedAccountState, state.peerId == peerId,
              let entry = transaction.getPreferencesEntry(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings),
              var settings = entry.get(ChatArchiveSettings.self),
              lockedArchivePresentationRevisionMatches(settings, expectedRevision: expectedRevision) else { return false }
        if !settings.isPasswordConfigured {
            guard allowRemoved, settings.passwordVerifier == nil, settings.legacyLockPasswordHash == nil,
                  ArchivePasswordKeychain.definitelyAbsentForVisibleExport(peerId: peerId) else { return false }
        }
        settings.protectionPresentationRevision = ticket.revision
        transaction.updatePreferencesEntry(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings, { _ in EnginePreferencesEntry(settings) })
        return true
    }
    |> deliverOnMainQueue).startStandalone(next: { written in
        if written {
            let rendered = ArchiveProtectionPresentationFence.markDurablyCommitted(ticket)
            answer(rendered ? ticket.revision : nil)
        } else {
            ArchiveProtectionPresentationFence.rollbackFailedWrite(ticket)
            answer(nil)
        }
    }, completed: { answer(nil) })
}

/// Main-root privacy gate for an unreadable *present* protection record or
/// an interrupted durable reservation. The current root is covered before it
/// can first render, and a warm corrupt record cannot silently become stock
/// Archive. Only a new authoritative read can release or hand off the lease.
private func observeArchiveStorePresentationGate(context: AccountContext, isCurrentRoot: @escaping () -> Bool) -> Disposable {
    let accountId = context.account.id.int64
    let peerId = context.account.peerId
    var gate: ArchiveProtectionCommitCover?
    var recoveryRequired = false
    var reading = false
    var storeEpoch: UInt64 = 0

    func acquire() {
        guard gate == nil, isCurrentRoot(),
              let window = context.sharedContext.mainWindow, let root = window.viewController as? NavigationController else { return }
        let cover = ArchiveProtectionCommitCover(window: window, root: root, context: context)
        gate = cover
        cover.watchPendingRetirement { [weak cover] in
            guard let cover, cover.originalAccountRetired(accountId: accountId, accountPeerId: peerId) else { return }
            if gate === cover { gate = nil }
            cover.release()
        }
    }
    func verify() {
        guard let cover = gate, cover.isHeld, isCurrentRoot(), !reading else { return }
        reading = true
        let requestedStoreEpoch = storeEpoch
        readArchiveProtectionSettingsForConfirmation(context: context) { settings in
            reading = false
            guard gate === cover, cover.isHeld, isCurrentRoot() else { return }
            guard requestedStoreEpoch == storeEpoch else { verify(); return }
            func pause() {
                recoveryRequired = true
                cover.waitForRecovery { [weak cover] in
                    guard let cover, gate === cover, cover.isHeld else { return }
                    verify()
                }
            }
            guard let settings else { pause(); return }
            if settings.pendingCredentialRevision != nil {
                pause()
                if let generation = ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: peerId) {
                    reconcileDurableArchiveCredential(context: context, settings: settings, generation: generation, isCurrentRoot: isCurrentRoot)
                }
                return
            }
            // A valid old "unconfigured" record is not proof of an absent
            // Keychain item. Hold the initial gate through migration or an
            // unavailable device-protected Keychain instead of showing stock.
            if !settings.isPasswordConfigured &&
                (settings.passwordVerifier != nil || settings.legacyLockPasswordHash != nil ||
                 !settings.individuallyLockedPeers.isEmpty || !ArchivePasswordKeychain.definitelyAbsentForVisibleExport(peerId: peerId)) {
                pause()
                return
            }
            if recoveryRequired {
                guard let generation = ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: peerId) else { pause(); return }
                if settings.isPasswordConfigured {
                    // A repaired protected store still needs a new locked
                    // render receipt and retirement of previously attached UI.
                    gate = nil
                    recoveryRequired = false
                    cover.watchPendingRetirement(nil)
                    closeArchiveProtectedPresentationAfterCommit(context: context, expectedRevision: settings.protectionPresentationRevision, expectedGeneration: generation, cover: cover)
                    return
                }
                // Definitive repaired/unconfigured state only. A conflicting
                // credential or inaccessible Keychain is never inferable absence.
                guard settings.passwordVerifier == nil, settings.legacyLockPasswordHash == nil,
                      settings.individuallyLockedPeers.isEmpty,
                      ArchivePasswordKeychain.definitelyAbsentForVisibleExport(peerId: peerId) else { pause(); return }
            }
            gate = nil
            recoveryRequired = false
            cover.watchPendingRetirement(nil)
            cover.release()
        }
    }

    // The actual authorized root mounts and calls this synchronously on main.
    // No reliance on the first asynchronous Postbox observer to hide its first frame.
    acquire()
    let observation = (context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings))
    |> deliverOnMainQueue).startStrict(next: { entry in
        guard isCurrentRoot() else { return }
        storeEpoch &+= 1
        if let entry {
            if let settings = entry.get(ChatArchiveSettings.self) {
                if settings.pendingCredentialRevision != nil && (gate != nil || archiveCredentialReservationsInFlight[accountId] == nil) {
                    recoveryRequired = true
                    acquire()
                }
            } else {
                recoveryRequired = true
                acquire()
            }
        }
        if gate != nil { verify() }
    })
    if gate != nil { verify() }
    return ActionDisposable { observation.dispose() }
}

/// Retired windows may leave a durable-but-not-renderable receipt. Only the
/// actual current authorized root, in a fresh locked epoch, may revalidate it.
public func observePendingArchivePresentationReceipts(context: AccountContext, isCurrentRoot: @escaping () -> Bool) -> Disposable {
    let accountId = context.account.id.int64
    let peerId = context.account.peerId
    let storageGate = observeArchiveStorePresentationGate(context: context, isCurrentRoot: isCurrentRoot)
    let pending = (combineLatest(
        context.engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings)),
        ArchiveLockSession.shared.authorizationGenerationSignal
    ) |> deliverOnMainQueue).startStrict(next: { entry, generation in
        if let settings = entry?.get(ChatArchiveSettings.self) {
            reconcileDurableArchiveCredential(context: context, settings: settings, generation: generation, isCurrentRoot: isCurrentRoot)
        }
    })
    let receipts = (combineLatest(ArchiveProtectionPresentationFence.state(accountId: accountId, accountPeerId: peerId), ArchiveLockSession.shared.authorizationGenerationSignal)
    |> deliverOnMainQueue
    |> mapToSignal { fence, generation -> Signal<(String, UInt64), NoError> in
        guard isCurrentRoot(), fence.durable, !fence.committed, let revision = fence.revision,
              ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: peerId) == generation,
              !ArchiveLockSession.shared.isUnlocked(accountId: accountId, accountPeerId: peerId),
              !ArchiveLockSession.shared.isExplicitlyRevealed(accountId: accountId, accountPeerId: peerId) else { return .complete() }
        return confirmedArchiveClosePolicy(context: context, expectedRevision: revision, allowRemoved: true)
        |> filter { $0?.revision == revision }
        |> map { _ in (revision, generation) }
    }
    |> deliverOnMainQueue).startStrict(next: { revision, generation in
        guard isCurrentRoot() else { return }
        ArchiveProtectionPresentationFence.revalidateDurableLockedReceipt(accountId: accountId, accountPeerId: peerId, generation: generation, storedRevision: revision)
    })
    return ActionDisposable {
        storageGate.dispose()
        pending.dispose()
        receipts.dispose()
    }
}

/// Keep the operation-owned cover through exact account epoch, fresh durable
/// policy and a verified closed navigation. A recovery action starts a NEW
/// verification with current policy/generation; it never resumes a stale
/// credential operation or grants authentication.
func closeArchiveProtectedPresentationAfterCommit(context: AccountContext, expectedRevision: String?, expectedGeneration: UInt64, cover: ArchiveProtectionCommitCover) {
    let accountId = context.account.id.int64
    let peerId = context.account.peerId
    func awaitRecovery(_ cover: ArchiveProtectionCommitCover) {
        guard cover.isHeld else { return }
        if cover.originalAccountRetired(accountId: accountId, accountPeerId: peerId) {
            cover.release()
            return
        }
        cover.waitForRecovery { [weak cover] in
            guard let cover, cover.isHeld else { return }
            // Read the current root instead of retaining the discarded account
            // context or adopting an earlier account's authorization.
            if let current = cover.currentRootContext(accountId: accountId, accountPeerId: peerId) {
                attempt(nil, nil, true, cover: cover, context: current)
            } else {
                awaitRecovery(cover)
            }
        }
    }
    func attempt(_ requiredGeneration: UInt64?, _ requiredRevision: String?, _ recovery: Bool, cover: ArchiveProtectionCommitCover, context: AccountContext) {
        guard cover.isHeld else { return }
        func recover() { awaitRecovery(cover) }
        guard var generation = ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: peerId),
              requiredGeneration == nil || requiredGeneration == generation else {
            recover()
            return
        }
        func isCurrent() -> Bool {
            return cover.isHeld && context.sharedContext.mainWindow === cover.privacyWindow
                && ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: peerId) == generation
        }
        func withPolicy(_ value: ArchiveConfirmedScreenPolicy?) {
            guard isCurrent(), let previousPolicy = value else { recover(); return }
            if ArchiveLockSession.shared.isUnlocked(accountId: accountId, accountPeerId: peerId) || ArchiveLockSession.shared.isExplicitlyRevealed(accountId: accountId, accountPeerId: peerId) {
                ArchiveLockSession.shared.relock()
                let ownNext = generation &+ 1
                guard ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: peerId) == ownNext else { recover(); return }
                generation = ownNext
            }
            if !HiddenAccountsSession.shared.state.hiddenAccountIds.contains(accountId) {
                HiddenAccountsSession.shared.relock()
            }
            // Never use an earlier render receipt from an unlocked session.
            // Existing Legacy/V2 and shelf masks synchronously subscribe to
            // this NEW required revision and stay hidden until replacement.
            persistLockedArchivePresentationRevision(context: context, generation: generation, expectedRevision: previousPolicy.revision, allowRemoved: recovery) { revision in
                guard isCurrent(), let revision else { recover(); return }
                func currentLockedReceipt() -> Bool {
                    return isCurrent() && ArchiveProtectionPresentationFence.isRenderableLockedReceipt(accountId: accountId, accountPeerId: peerId, generation: generation, revision: revision)
                }
                readConfirmedArchiveClosePolicy(context: context, expectedRevision: revision, allowRemoved: recovery) { confirmed in
                    guard currentLockedReceipt(), let policy = confirmed else { recover(); return }
                    func closeAndVerify(_ remaining: Int) {
                        guard currentLockedReceipt(),
                              let navigation = cover.privacyWindow?.viewController as? NavigationController,
                              !rootChatLists(navigationController: navigation, context: context).isEmpty else { recover(); return }
                        closeProtectedRootChatListContent(navigationController: navigation, context: context, policy: policy)
                        dismissOpenArchiveControllers(from: navigation, context: context, confirmedPolicy: policy)
                        Queue.mainQueue().async {
                            guard currentLockedReceipt() else { recover(); return }
                            if cover.privacyWindow?.viewController === navigation,
                               !archiveConfirmedPresentationRemains(navigationController: navigation, context: context, policy: policy) {
                                readConfirmedArchiveClosePolicy(context: context, expectedRevision: revision, allowRemoved: recovery) { latest in
                                    guard currentLockedReceipt(), latest == policy,
                                          cover.privacyWindow?.viewController === navigation,
                                          !rootChatLists(navigationController: navigation, context: context).isEmpty,
                                          !archiveConfirmedPresentationRemains(navigationController: navigation, context: context, policy: policy) else { recover(); return }
                                    // Root list renderers retain their own
                                    // exact revision mask until replacement.
                                    cover.release()
                                }
                            } else if remaining > 0 {
                                Queue.mainQueue().after(0.05) { closeAndVerify(remaining - 1) }
                            } else {
                                recover()
                            }
                        }
                    }
                    closeAndVerify(4)
                }
            }
        }
        readConfirmedArchiveClosePolicy(context: context, expectedRevision: requiredRevision, allowRemoved: recovery, completion: withPolicy)
    }

    attempt(expectedGeneration, expectedRevision, false, cover: cover, context: context)
}

/// Keep a real cover before revoking the current authorization and verify the
/// new (exactly one increment) epoch, including an already-locked session.
public func lockArchiveAndCloseProtectedScreens(context: AccountContext) {
    let accountId = context.account.id.int64
    let peerId = context.account.peerId
    guard let generation = ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: peerId),
          let cover = beginArchiveProtectionCommitCover(context: context) else { return }
    ArchiveLockSession.shared.relock()
    closeArchiveProtectedPresentationAfterCommit(context: context, expectedRevision: nil, expectedGeneration: generation &+ 1, cover: cover)
}

/// Read the current authoritative account preference *after* final user
/// confirmation, before changing Keychain. An unreadable stored preference is
/// not evidence that an old lock is absent.
private func readArchiveProtectionSettingsForConfirmation(context: AccountContext, completion: @escaping (ChatArchiveSettings?) -> Void) {
    var answered = false
    func answer(_ value: ChatArchiveSettings?) {
        guard !answered else { return }
        answered = true
        completion(value)
    }
    let _ = (context.account.postbox.transaction { transaction -> ChatArchiveSettings? in
        guard let state = transaction.getState() as? AuthorizedAccountState, state.peerId == context.account.peerId else { return nil }
        if let entry = transaction.getPreferencesEntry(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings) {
            return entry.get(ChatArchiveSettings.self)
        }
        return .default // exact absence only, not timeout or failed decode
    }
    |> deliverOnMainQueue
    |> timeout(5.0, queue: Queue.mainQueue(), alternate: .single(nil))).startStandalone(next: answer, completed: { answer(nil) })
}

/// Compare the protection policy/credential identity, preserving unrelated
/// freshly changed settings. Never substitute a malformed mirror with defaults.
private func archiveProtectionIdentityMatches(_ lhs: ChatArchiveSettings, _ rhs: ChatArchiveSettings) -> Bool {
    return lhs.isPasswordConfigured == rhs.isPasswordConfigured
        && lhs.passwordVerifier == rhs.passwordVerifier
        && lhs.legacyLockPasswordHash == rhs.legacyLockPasswordHash
        && lhs.locksArchive == rhs.locksArchive
        && lhs.locksSavedMessages == rhs.locksSavedMessages
        && lhs.individuallyLockedPeers == rhs.individuallyLockedPeers
        && lhs.protectionPresentationRevision == rhs.protectionPresentationRevision
        && lhs.pendingCredential == rhs.pendingCredential
}

private func writeArchiveCredentialMirror(context: AccountContext, confirmed: ChatArchiveSettings, update: @escaping (ChatArchiveSettings) -> ChatArchiveSettings) -> Signal<Bool, NoError> {
    return context.account.postbox.transaction { transaction -> Bool in
        guard let state = transaction.getState() as? AuthorizedAccountState, state.peerId == context.account.peerId else { return false }
        let current: ChatArchiveSettings
        if let entry = transaction.getPreferencesEntry(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings) {
            guard let decoded = entry.get(ChatArchiveSettings.self) else { return false }
            current = decoded
        } else {
            current = .default
        }
        guard archiveProtectionIdentityMatches(current, confirmed) else { return false }
        // Invalidate an already-open Share presentation on the Postbox
        // queue before changing its authoritative scope. The corresponding
        // post-commit edge also runs here, not behind a blocked main queue.
        SharePresentationBoundary.invalidate()
        transaction.updatePreferencesEntry(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings, { _ in EnginePreferencesEntry(update(current)) })
        return true
    }
    |> map { written in
        // Postbox publishes transaction results only after the SQLite commit.
        if written { SharePresentationBoundary.invalidate() }
        return written
    }
}

/// The credentials remain process-local; this set merely prevents startup
/// reconciliation racing a live reservation for the same account record.
private var archiveCredentialReservationsInFlight: [Int64: String] = [:]

private func completedArchiveCredentialSettings(_ current: ChatArchiveSettings, plan: ArchivePendingCredential, verifier: String) -> ChatArchiveSettings {
    var updated = current.clearingLegacyPasswordHash().withUpdatedIsPasswordConfigured(true)
        .withUpdatedPasswordVerifier(verifier).withUpdatedBiometricsDomainState(current.useBiometrics ? plan.biometricsDomainState : nil)
    if let id = plan.firstLockedPeerId {
        updated = updated.withUpdatedIndividualLock(EnginePeer.Id(id), locked: true)
        if plan.initialEnrollment { updated = updated.withUpdatedLockTargets(archive: false, savedMessages: false) }
    } else if plan.initialEnrollment {
        updated = updated.withUpdatedLockTargets(archive: updated.locksArchive, savedMessages: updated.locksSavedMessages)
    }
    updated.protectionPresentationRevision = plan.revision
    updated.pendingCredential = nil
    return updated
}

private func invalidateCommittedArchiveCredentialPolicy() {
    // Wake existing Share sheets; no sensitive data goes through notification.
    SharePresentationBoundary.invalidate()
}

private func reconcileDurableArchiveCredential(context: AccountContext, settings: ChatArchiveSettings, generation: UInt64, isCurrentRoot: @escaping () -> Bool) {
    let accountId = context.account.id.int64
    let peerId = context.account.peerId
    guard isCurrentRoot(), archiveCredentialReservationsInFlight[accountId] == nil,
          let pending = settings.pendingCredential,
          ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: peerId) == generation,
          !ArchiveLockSession.shared.isUnlocked(accountId: accountId, accountPeerId: peerId),
          !ArchiveLockSession.shared.isExplicitlyRevealed(accountId: accountId, accountPeerId: peerId) else { return }
    let actual = ArchivePasswordKeychain.loadHash(peerId: peerId)
    let actualFingerprint = actual.map(archivePasswordHash)
    let update: (ChatArchiveSettings) -> ChatArchiveSettings
    if let actual, actualFingerprint == pending.verifierFingerprint {
        // Exact prepared verifier was installed before interruption.
        update = { completedArchiveCredentialSettings($0, plan: pending, verifier: actual) }
    } else if (pending.previousKeychainAbsent && ArchivePasswordKeychain.definitelyAbsentForVisibleExport(peerId: peerId)) ||
              (pending.previousVerifierFingerprint != nil && actualFingerprint == pending.previousVerifierFingerprint) {
        // Definitive old state; no credential write was committed.
        update = { current in
            var current = current
            current.pendingCredential = nil
            return current
        }
    } else {
        return // Keychain unavailable or conflicting: keep durable deny marker.
    }
    archiveCredentialReservationsInFlight[accountId] = pending.revision
    let _ = (writeArchiveCredentialMirror(context: context, confirmed: settings, update: update)
    |> deliverOnMainQueue).startStandalone(next: { written in
        if archiveCredentialReservationsInFlight[accountId] == pending.revision {
            archiveCredentialReservationsInFlight.removeValue(forKey: accountId)
        }
        if written {
            invalidateCommittedArchiveCredentialPolicy()
            if actualFingerprint == pending.verifierFingerprint {
                // If the original process still owns this exact list ticket,
                // the recovered CAS supplies its actual locked durable receipt.
                if isCurrentRoot(),
                   ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: peerId) == generation,
                   ArchivePasswordKeychain.loadHash(peerId: peerId).map(archivePasswordHash) == pending.verifierFingerprint {
                    ArchivePasswordKeychain.noteBackupVerifier(actual, peerId: peerId)
                    ArchiveProtectionPresentationFence.recordRecoveredDurableLockedReceipt(accountId: accountId, accountPeerId: peerId, generation: generation, storedRevision: pending.revision)
                }
                clearStaleArchiveNotifications(context: context)
            }
        }
    }, completed: {
        if archiveCredentialReservationsInFlight[accountId] == pending.revision {
            archiveCredentialReservationsInFlight.removeValue(forKey: accountId)
        }
    })
}

public func setArchivePassword(context: AccountContext, firstLockedPeer: EnginePeer.Id? = nil, expectedGeneration: UInt64? = nil, unlockSession: Bool = false, requiresUnconfigured: Bool = true, closeProtectedScreensOnSuccess: Bool = false, present: @escaping (ViewController) -> Void, completion: @escaping (Bool) -> Void) {
    let accountId = context.account.id.int64
    let peerId = context.account.peerId
    let initialEnrollment = requiresUnconfigured || firstLockedPeer != nil
    let closeProtectedScreensOnSuccess = closeProtectedScreensOnSuccess || initialEnrollment
    // Only separately authenticated recovery may explicitly authorize opening.
    // A newly created password can never be treated as an unlock request.
    guard !closeProtectedScreensOnSuccess || !unlockSession,
          let generation = ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: peerId),
          expectedGeneration == nil || expectedGeneration == generation else {
        completion(false)
        return
    }
    presentArchivePasswordAlert(
        context: context,
        title: firstLockedPeer == nil ? ArchiveLockLocalizedString.setTitle : ArchiveLockLocalizedString.individualChatSetupTitle,
        message: firstLockedPeer == nil ? ArchiveLockLocalizedString.setText : ArchiveLockLocalizedString.individualChatSetupPrompt,
        confirmTitle: ArchiveLockLocalizedString.continueAction,
        verifyPassword: false,
        onSuccess: {
            guard ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: peerId) == generation else {
                completion(false)
                return
            }
            if unlockSession, !ArchiveLockSession.shared.unlock(accountId: accountId, accountPeerId: peerId, generation: generation) {
                completion(false)
                return
            }
            alignKeepArchivedUnmutedIfNeeded(context: context)
            completion(true)
        },
        onCancel: {
            completion(false)
        },
        capturePasswordAsync: { password, finish in
            // Hold each account list behind a synchronous visual + AX fence
            // before UIKit's Done action dismisses the confirmation. A database
            // completion alone cannot protect the currently rendered row.
            guard let ticket = ArchiveProtectionPresentationFence.begin(accountId: accountId, accountPeerId: peerId, generation: generation, requiresLocked: closeProtectedScreensOnSuccess && !unlockSession) else {
                finish(false)
                return
            }
            guard let cover = beginArchiveProtectionCommitCover(context: context) else {
                ArchiveProtectionPresentationFence.rollbackFailedWrite(ticket)
                finish(false)
                return
            }
            var abortedBeforeWrite = false
            var reserved: ChatArchiveSettings?
            var keychainWritten = false
            var uncertainInstall = false
            var mirrorSettled = false
            var promptFinished = false
            func finishOnce(_ success: Bool) {
                guard !promptFinished else { return }
                promptFinished = true
                finish(success)
            }
            func fail() {
                guard !keychainWritten, !abortedBeforeWrite else { return }
                abortedBeforeWrite = true
                if let reserved {
                    // Exact reservation cleanup only; no other writer's UUID
                    // may be cleared. The closure never writes Keychain.
                    let _ = (writeArchiveCredentialMirror(context: context, confirmed: reserved) { current in
                        var current = current
                        current.pendingCredential = nil
                        return current
                    } |> deliverOnMainQueue).startStandalone(next: { cleared in
                        if cleared { invalidateCommittedArchiveCredentialPolicy() }
                        if archiveCredentialReservationsInFlight[accountId] == ticket.revision {
                            archiveCredentialReservationsInFlight.removeValue(forKey: accountId)
                        }
                    })
                } else if archiveCredentialReservationsInFlight[accountId] == ticket.revision {
                    archiveCredentialReservationsInFlight.removeValue(forKey: accountId)
                }
                ArchiveProtectionPresentationFence.rollbackFailedWrite(ticket)
                cover.release()
                finishOnce(false)
            }
            func settleDurableMirror() {
                guard keychainWritten, !mirrorSettled else { return }
                mirrorSettled = true
                if archiveCredentialReservationsInFlight[accountId] == ticket.revision {
                    archiveCredentialReservationsInFlight.removeValue(forKey: accountId)
                }
                invalidateCommittedArchiveCredentialPolicy()
                cover.watchPendingRetirement(nil)
                cover.clearRecoveryAction()
                clearStaleArchiveNotifications(context: context)
                if closeProtectedScreensOnSuccess {
                    finishOnce(true)
                    ArchiveProtectionPresentationFence.markDurablyCommitted(ticket)
                    closeArchiveProtectedPresentationAfterCommit(context: context, expectedRevision: ticket.revision, expectedGeneration: generation, cover: cover)
                } else if ArchiveProtectionPresentationFence.markDurablyCommitted(ticket) {
                    cover.release()
                    finishOnce(true)
                } else {
                    finishOnce(true)
                    closeArchiveProtectedPresentationAfterCommit(context: context, expectedRevision: ticket.revision, expectedGeneration: generation, cover: cover)
                }
            }
            func offerPendingMirrorRecovery() {
                guard keychainWritten, !mirrorSettled, cover.isHeld else { return }
                cover.waitForRecovery { [weak cover] in
                    guard let cover, cover.isHeld, !mirrorSettled else { return }
                    // Never repeat the Keychain write or submit a second
                    // mirror. An exact committed UUID from Postbox is the
                    // only alternative proof of the original transaction.
                    readConfirmedArchiveClosePolicy(context: context, expectedRevision: ticket.revision, allowRemoved: false) { policy in
                        guard !mirrorSettled else { return }
                        if policy != nil {
                            settleDurableMirror()
                        } else {
                            offerPendingMirrorRecovery()
                        }
                    }
                }
            }
            cover.watchPendingRetirement { [weak cover] in
                guard let cover, cover.originalAccountRetired(accountId: accountId, accountPeerId: peerId) else { return }
                if !keychainWritten && !uncertainInstall {
                    // No credential changed; this exact failed pending write
                    // can roll back and no late read may start a mutation.
                    fail()
                } else if !mirrorSettled {
                    // A successful OR indeterminate Keychain outcome must
                    // preserve the durable reservation of the detached account.
                    // Retire only the detached account's visual cover. The
                    // durable write continues exactly once and its row fence
                    // remains pending for the returning authorized account.
                    // It may reconcile the exact committed marker itself;
                    // the original mirror CAS cannot clear/replace a winner.
                    if archiveCredentialReservationsInFlight[accountId] == ticket.revision {
                        archiveCredentialReservationsInFlight.removeValue(forKey: accountId)
                    }
                    finishOnce(false)
                    cover.release()
                }
            }
            readArchiveProtectionSettingsForConfirmation(context: context) { confirmedSettings in
                guard !abortedBeforeWrite, cover.isHeld,
                      ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: peerId) == generation,
                      let confirmedSettings, confirmedSettings.pendingCredentialRevision == nil,
                      archiveCredentialReservationsInFlight[accountId] == nil,
                      let preparedVerifier = ArchivePasswordKeychain.prepareCredentialVerifier(password: password) else { fail(); return }
                let previousVerifier = ArchivePasswordKeychain.loadHash(peerId: peerId)
                let previousAbsent = ArchivePasswordKeychain.definitelyAbsentForVisibleExport(peerId: peerId)
                if initialEnrollment {
                    guard !confirmedSettings.isPasswordConfigured, confirmedSettings.passwordVerifier == nil,
                          confirmedSettings.legacyLockPasswordHash == nil, previousAbsent else { fail(); return }
                }
                let plan = ArchivePendingCredential(revision: ticket.revision, verifierFingerprint: archivePasswordHash(preparedVerifier),
                    previousVerifierFingerprint: previousVerifier.map(archivePasswordHash), previousKeychainAbsent: previousAbsent,
                    initialEnrollment: initialEnrollment, firstLockedPeerId: firstLockedPeer?.toInt64(),
                    biometricsDomainState: LocalAuth.currentBiometricsDomainState())
                var expectedPending = confirmedSettings
                expectedPending.pendingCredential = plan
                archiveCredentialReservationsInFlight[accountId] = ticket.revision
                // Strict CAS before any credential mutation. A freshly
                // started independent extension will now deny this account.
                let _ = (writeArchiveCredentialMirror(context: context, confirmed: confirmedSettings) { current in
                    var current = current
                    current.pendingCredential = plan
                    return current
                } |> deliverOnMainQueue).startStandalone(next: { written in
                    guard written else { fail(); return }
                    invalidateCommittedArchiveCredentialPolicy()
                    reserved = expectedPending
                    // Account retirement / timeout before marker callback is
                    // terminal for this prompt, never a late Keychain write.
                    if abortedBeforeWrite {
                        let _ = (writeArchiveCredentialMirror(context: context, confirmed: expectedPending) { current in
                            var current = current
                            current.pendingCredential = nil
                            return current
                        } |> deliverOnMainQueue).startStandalone(next: { cleared in
                            if cleared { invalidateCommittedArchiveCredentialPolicy() }
                        })
                        return
                    }
                    guard cover.isHeld, ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: peerId) == generation else { fail(); return }
                    func commitPreparedMirror() {
                        guard !keychainWritten, !abortedBeforeWrite else { return }
                        uncertainInstall = false
                        keychainWritten = true
                        Queue.mainQueue().after(5.0) { offerPendingMirrorRecovery() }
                        ArchivePasswordKeychain.clearFailureState(peerId: peerId)
                        ArchivePasswordKeychain.noteBackupVerifier(preparedVerifier, peerId: peerId)
                        let _ = (writeArchiveCredentialMirror(context: context, confirmed: expectedPending) { current in
                            completedArchiveCredentialSettings(current, plan: plan, verifier: preparedVerifier)
                        } |> deliverOnMainQueue).startStandalone(next: { written in
                            if written { settleDurableMirror() } else { offerPendingMirrorRecovery() }
                        }, completed: {
                            if !mirrorSettled { offerPendingMirrorRecovery() }
                        })
                    }
                    func resolveFailedInstallation() {
                        guard !keychainWritten, !abortedBeforeWrite, cover.isHeld else { return }
                        let actual = ArchivePasswordKeychain.loadHash(peerId: peerId).map(archivePasswordHash)
                        if actual == plan.verifierFingerprint {
                            // Even if the API returned an ambiguous failure,
                            // the actual installed prepared verifier proves
                            // the exact intended result.
                            commitPreparedMirror()
                        } else if (plan.previousKeychainAbsent && ArchivePasswordKeychain.definitelyAbsentForVisibleExport(peerId: peerId))
                                  || (plan.previousVerifierFingerprint != nil && actual == plan.previousVerifierFingerprint) {
                            uncertainInstall = false
                            fail() // Definitive unchanged Keychain only.
                        } else {
                            // Unreadable/conflicting Keychain: never clear the
                            // durable marker because an API reported failure.
                            uncertainInstall = true
                            cover.waitForRecovery { [weak cover] in
                                guard let cover, cover.isHeld else { return }
                                resolveFailedInstallation()
                            }
                        }
                    }
                    if ArchivePasswordKeychain.installPreparedCredentialVerifier(preparedVerifier, peerId: peerId, initialEnrollment: initialEnrollment) {
                        commitPreparedMirror()
                    } else {
                        resolveFailedInstallation()
                    }
                })
                Queue.mainQueue().after(5.0) {
                    if !keychainWritten && reserved == nil { fail() }
                }
            }
        },
        expectedGeneration: generation
    )
}

/// Replace the Archive password after successful device-owner authentication (passcode or biometrics).
/// Keep the old protection until the replacement is confirmed and stored: cancellation or a Keychain failure must
/// never expose the Archive or the owner's hidden accounts. Shared by the no-verifier recovery flow and the explicit
/// "Forgot password?" reset in the unlock prompt.
private func resetArchivePasswordAfterDeviceOwnerAuth(context: AccountContext, expectedGeneration: UInt64, unlockSession: Bool, present: @escaping (ViewController) -> Void, completion: @escaping (ArchiveUnlockResult) -> Void) {
    setArchivePassword(context: context, expectedGeneration: expectedGeneration, unlockSession: unlockSession, requiresUnconfigured: false, present: present, completion: { didSet in
        if didSet {
            Logger.shared.log("ArchiveLock", "password replaced by device owner")
        }
        completion(didSet ? .unlocked : .cancelled)
    })
}

/// Recovery for a password whose verifier no copy can provide any more (typically a sideload re-signed with another identity
/// before the backup verifier existed). Requires device-owner authentication (passcode or biometrics), then asks for a new password.
private func presentLostArchivePasswordRecovery(context: AccountContext, expectedGeneration: UInt64, unlockSession: Bool, present: @escaping (ViewController) -> Void, completion: @escaping (ArchiveUnlockResult) -> Void) {
    func isCurrent() -> Bool {
        return ArchiveLockSession.shared.authorizationGeneration(accountId: context.account.id.int64, accountPeerId: context.account.peerId) == expectedGeneration
    }
    guard isCurrent() else {
        completion(.cancelled)
        return
    }
    let strings = context.sharedContext.currentPresentationData.with { $0 }.strings
    let alert = UIAlertController(title: ArchiveLockLocalizedString.lostTitle, message: ArchiveLockLocalizedString.lostText, preferredStyle: .alert)
    alert.addAction(UIAlertAction(title: strings.Common_Cancel, style: .cancel, handler: { _ in
        completion(.cancelled)
    }))
    alert.addAction(UIAlertAction(title: ArchiveLockLocalizedString.lostReset, style: .destructive, handler: { _ in
        guard isCurrent() else {
            completion(.cancelled)
            return
        }
        guard ArchiveLockSession.shared.beginSuppressBackgroundRelock(accountId: context.account.id.int64, accountPeerId: context.account.peerId, generation: expectedGeneration) else {
            completion(.cancelled)
            return
        }
        var didReceiveResult = false
        let endSuppress = {
            ArchiveLockSession.shared.endSuppressBackgroundRelock(accountId: context.account.id.int64, accountPeerId: context.account.peerId, generation: expectedGeneration)
        }
        let _ = (LocalAuth.authenticateDeviceOwner(reason: ArchiveLockLocalizedString.lostReason)
        |> deliverOnMainQueue).startStandalone(next: { result in
            guard !didReceiveResult else { return }
            didReceiveResult = true
            endSuppress()
            // Only a successful device-owner check may wipe the password. A device without a
            // passcode (`nil`) offers no proof of ownership at all, and resetting there would let
            // anyone holding the phone open the archive.
            guard result == true, isCurrent() else {
                completion(.cancelled)
                return
            }
            resetArchivePasswordAfterDeviceOwnerAuth(context: context, expectedGeneration: expectedGeneration, unlockSession: unlockSession, present: present, completion: completion)
        }, completed: {
            if !didReceiveResult {
                didReceiveResult = true
                endSuppress()
                completion(.cancelled)
            }
        })
    }))
    presentUIAlert(context: context, alert: alert, onUnavailableHost: {
        completion(.cancelled)
    })
}

/// Rotate the Archive password: verify the current one, then capture and store a new one.
/// Reuses the same verify → confirm-new-password flow as initial setup.
public func changeArchivePassword(context: AccountContext, present: @escaping (ViewController) -> Void, completion: @escaping (Bool) -> Void) {
    let accountId = context.account.id.int64
    let peerId = context.account.peerId
    guard let generation = ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: peerId) else {
        completion(false)
        return
    }
    presentArchivePasswordAlert(
        context: context,
        title: ArchiveLockLocalizedString.enterTitle,
        message: ArchiveLockLocalizedString.changeCurrentText,
        confirmTitle: ArchiveLockLocalizedString.continueAction,
        verifyPassword: true,
        onSuccess: {
            // UIKit must finish dismissing the verified-current-password
            // alert before presenting the replacement prompt. Revalidate the
            // exact account/generation; do not carry proof across a relock.
            Queue.mainQueue().after(0.3) {
                guard ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: peerId) == generation else {
                    completion(false)
                    return
                }
                setArchivePassword(context: context, expectedGeneration: generation, unlockSession: false, requiresUnconfigured: false, closeProtectedScreensOnSuccess: true, present: present, completion: completion)
            }
        },
        onCancel: {
            completion(false)
        },
        expectedGeneration: generation
    )
}

/// Toggle per-account Face ID/Touch ID as a convenience unlock. Only meaningful while a
/// password is set; the settings UI hides this row otherwise.
public func setArchiveUseBiometrics(context: AccountContext, enabled: Bool) {
    // Remember which enrollment was trusted; a face or finger added later must not open the Archive. The enrolment is
    // trusted only while this account's Archive is open, i.e. after its password: otherwise someone who knows the
    // device passcode could enrol their own face and then switch Face ID on. Without a snapshot the next Face ID
    // success asks for the password once, which records it.
    guard ArchiveLockSession.shared.authorizationGeneration(accountId: context.account.id.int64, accountPeerId: context.account.peerId) != nil else { return }
    let domainState = enabled && ArchiveLockSession.shared.isUnlocked(accountId: context.account.id.int64, accountPeerId: context.account.peerId) ? LocalAuth.currentBiometricsDomainState() : nil
    let _ = updateChatArchiveSettings(engine: context.engine) { current in
        current.withUpdatedUseBiometrics(enabled).withUpdatedBiometricsDomainState(domainState)
    }.startStandalone()
}

/// Asks for the owner's Archive password before the app opens one of the accounts it hides (or signs it out), presenting
/// over `context`, the account on screen. Password only: Face ID would let anyone holding the unlocked phone open an
/// account they cannot see. No prompt while the owner's Archive is already open: that password was just entered.
/// `completion(true)` once it matched; the caller unlocks `HiddenAccountsSession` and goes on.
public func ensureHiddenAccountUnlocked(context: AccountContext, owner: AccountContext, completion: @escaping (Bool) -> Void) {
    let accountId = context.account.id.int64
    let accountPeerId = context.account.peerId
    guard let generation = ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: accountPeerId) else {
        completion(false)
        return
    }
    func isCurrent() -> Bool {
        return ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: accountPeerId) == generation
    }
    if ArchiveLockSession.shared.isUnlocked(accountId: owner.account.id.int64, accountPeerId: owner.account.peerId) {
        completion(true)
        return
    }
    let _ = (owner.engine.data.get(
        TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings)
    )
    |> deliverOnMainQueue).startStandalone(next: { preference in
        guard isCurrent(), let settings = preference?.get(ChatArchiveSettings.self), settings.pendingCredentialRevision == nil else {
            completion(false)
            return
        }
        let peerId = owner.account.peerId
        guard archiveIsPasswordProtected(peerId: peerId, settings: settings) else {
            // Do not turn a missing or unresolved verifier into an unlock
            // while the persisted hidden-account mapping is still active.
            completion(false)
            return
        }
        if !ArchivePasswordKeychain.hasPassword(peerId: peerId), (settings.passwordVerifier ?? "").isEmpty, settings.legacyLockPasswordHash == nil {
            // No copy of the verifier is readable, so no password can match. The owner resets it from its own Archive.
            Logger.shared.log("ArchiveLock", "hidden account owner has no readable verifier")
            completion(false)
            return
        }
        presentArchivePasswordAlert(
            context: context,
            title: ArchiveLockLocalizedString.enterTitle,
            message: ArchiveLockLocalizedString.hiddenAccountEnterText,
            confirmTitle: ArchiveLockLocalizedString.unlock,
            verifyPassword: true,
            onSuccess: {
                completion(isCurrent())
            },
            onCancel: {
                completion(false)
            },
            passwordPeerId: peerId,
            fullScreenSubject: .hiddenAccount,
            expectedGeneration: generation
        )
    })
}

/// Hide `hiddenAccount` behind the Archive password of `context` (the account on screen, which must have one), or show it
/// again. Hiding takes effect at once and asks nothing; showing it again asks for the password unless the Archive is open.
public func setAccountHidden(context: AccountContext, hiddenAccount: AccountContext, hidden: Bool, present: @escaping (ViewController) -> Void, completion: @escaping (Bool) -> Void) {
    let ownerId = context.account.id.int64
    let hiddenId = hiddenAccount.account.id.int64
    let peerId = context.account.peerId
    guard let generation = ArchiveLockSession.shared.authorizationGeneration(accountId: ownerId, accountPeerId: peerId) else {
        completion(false)
        return
    }
    let apply: () -> Void = {
        guard ArchiveLockSession.shared.authorizationGeneration(accountId: ownerId, accountPeerId: peerId) == generation else {
            completion(false)
            return
        }
        let applied = Atomic<Bool>(value: false)
        let _ = (updateHiddenAccountsSettings(accountManager: context.sharedContext.accountManager, { current in
            guard ArchiveLockSession.shared.authorizationGeneration(accountId: ownerId, accountPeerId: peerId) == generation,
                  hidden ? (current.owner(of: hiddenId) == nil || current.owner(of: hiddenId) == ownerId) : current.owner(of: hiddenId) == ownerId else { return current }
            let updated = current.withHidden(hiddenId, ownerAccountId: hidden ? ownerId : nil)
            let success = hidden ? updated.owner(of: hiddenId) == ownerId : !updated.isHidden(hiddenId)
            let _ = applied.swap(success)
            return updated
        }) |> deliverOnMainQueue).startStandalone(completed: {
            let success = applied.with { $0 }
            if success && hidden { clearHiddenAccountTraces(context: hiddenAccount) }
            completion(success)
        })
    }
    if hidden || ArchiveLockSession.shared.isUnlocked(accountId: ownerId, accountPeerId: peerId) {
        apply()
        return
    }
    presentArchivePasswordAlert(
        context: context,
        title: ArchiveLockLocalizedString.enterTitle,
        message: ArchiveLockLocalizedString.showAccountText,
        confirmTitle: ArchiveLockLocalizedString.unlock,
        verifyPassword: true,
        onSuccess: {
            apply()
        },
        onCancel: {
            completion(false)
        },
        expectedGeneration: generation
    )
}

private struct ArchiveTargetScopePlan {
    let archive: Bool
    let savedMessages: Bool
    let expands: Bool
    let weakens: Bool
}

private func archiveTargetScopePlan(current: ChatArchiveSettings, archive: Bool, savedMessages: Bool) -> ArchiveTargetScopePlan? {
    guard current.isPasswordConfigured, current.pendingCredentialRevision == nil else { return nil }
    let normalized = current.withUpdatedLockTargets(archive: archive, savedMessages: savedMessages)
    // Reject disabling the final standard target when no individual target
    // remains; never write a different policy than the caller requested.
    guard normalized.locksArchive == archive, normalized.locksSavedMessages == savedMessages else { return nil }
    return ArchiveTargetScopePlan(
        archive: archive,
        savedMessages: savedMessages,
        expands: (!current.locksArchive && archive) || (!current.locksSavedMessages && savedMessages),
        weakens: (current.locksArchive && !archive) || (current.locksSavedMessages && !savedMessages)
    )
}

/// Only a single Postbox transaction may begin; a timed-out queued reduction
/// can be cancelled before it mutates any lock. It cannot be cancelled as if
/// it never happened once its exact authorized write has begun.
private final class ArchiveTargetScopeWriteGate {
    private enum State { case pending, begun, cancelled }
    private let state = Atomic<State>(value: .pending)
    func claim() -> Bool {
        var claimed = false
        let _ = self.state.modify { value in
            if case .pending = value { claimed = true; return .begun }
            return value
        }
        return claimed
    }
    func cancelBeforeBegin() -> Bool {
        var cancelled = false
        let _ = self.state.modify { value in
            if case .pending = value { cancelled = true; return .cancelled }
            return value
        }
        return cancelled
    }
}

private func writeArchiveTargetScope(context: AccountContext, confirmed: ChatArchiveSettings, plan: ArchiveTargetScopePlan, generation: UInt64, receipt: String?, gate: ArchiveTargetScopeWriteGate) -> Signal<Bool, NoError> {
    return context.account.postbox.transaction { transaction -> Bool in
        let accountId = context.account.id.int64
        let peerId = context.account.peerId
        guard let state = transaction.getState() as? AuthorizedAccountState, state.peerId == peerId,
              let entry = transaction.getPreferencesEntry(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings),
              let current = entry.get(ChatArchiveSettings.self),
              archiveProtectionIdentityMatches(current, confirmed),
              ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: peerId) == generation,
              gate.claim(),
              ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: peerId) == generation else { return false }
        var updated = current.withUpdatedLockTargets(archive: plan.archive, savedMessages: plan.savedMessages)
        if let receipt { updated.protectionPresentationRevision = receipt }
        SharePresentationBoundary.invalidate()
        transaction.updatePreferencesEntry(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings, { _ in EnginePreferencesEntry(updated) })
        return true
    }
    |> map { written in
        if written { SharePresentationBoundary.invalidate() }
        return written
    }
}

/// Change a specific password's exact target set. Expanding protection
/// immediately locks the new scope behind a real presentation cover and a
/// fresh receipt; narrowing requires current-account credential proof.
public func setArchiveLockTargets(context: AccountContext, archive: Bool, savedMessages: Bool, present: @escaping (ViewController) -> Void, completion: @escaping (Bool) -> Void) {
    let accountId = context.account.id.int64
    let peerId = context.account.peerId
    guard let generation = ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: peerId) else { completion(false); return }
    var finished = false
    func finish(_ success: Bool) {
        guard !finished else { return }
        finished = true
        completion(success)
    }
    func isCurrent(_ expected: UInt64) -> Bool {
        return ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: peerId) == expected
    }
    readArchiveProtectionSettingsForConfirmation(context: context) { confirmed in
        guard isCurrent(generation), let confirmed, let plan = archiveTargetScopePlan(current: confirmed, archive: archive, savedMessages: savedMessages) else { finish(false); return }
        if !plan.expands && !plan.weakens { finish(true); return }

        func applyAuthorizedScope() {
            guard isCurrent(generation), !finished else { finish(false); return }
            let gate = ArchiveTargetScopeWriteGate()
            if !plan.expands {
                // No newly protected surface is introduced by reduction. An
                // obsolete/unstarted operation must never weaken protection.
                Queue.mainQueue().after(5.0) {
                    if gate.cancelBeforeBegin() { finish(false) }
                }
                let _ = (writeArchiveTargetScope(context: context, confirmed: confirmed, plan: plan, generation: generation, receipt: nil, gate: gate)
                |> deliverOnMainQueue).startStandalone(next: { written in
                    if written { clearStaleArchiveNotifications(context: context) }
                    finish(written && isCurrent(generation))
                }, completed: { finish(false) })
                return
            }

            guard let cover = beginArchiveProtectionCommitCover(context: context) else { finish(false); return }
            ArchiveLockSession.shared.relock()
            let lockedGeneration = generation &+ 1
            guard isCurrent(lockedGeneration),
                  let ticket = ArchiveProtectionPresentationFence.begin(accountId: accountId, accountPeerId: peerId, generation: lockedGeneration, requiresLocked: true) else {
                finish(false)
                closeArchiveProtectedPresentationAfterCommit(context: context, expectedRevision: nil, expectedGeneration: lockedGeneration, cover: cover)
                return
            }
            var settled = false
            func settle(_ written: Bool) {
                guard !settled else { return }
                settled = true
                cover.watchPendingRetirement(nil)
                cover.clearRecoveryAction()
                if written {
                    ArchiveProtectionPresentationFence.markDurablyCommitted(ticket)
                    clearStaleArchiveNotifications(context: context)
                    finish(isCurrent(lockedGeneration))
                } else {
                    // Definitively no scope write. Old authorized previews
                    // still need a locked close after the earlier relock.
                    ArchiveProtectionPresentationFence.rollbackFailedWrite(ticket)
                    finish(false)
                }
                if cover.isHeld {
                    closeArchiveProtectedPresentationAfterCommit(context: context, expectedRevision: written ? ticket.revision : nil, expectedGeneration: lockedGeneration, cover: cover)
                }
            }
            func offerRecovery() {
                guard !settled, cover.isHeld else { return }
                cover.waitForRecovery { [weak cover] in
                    guard let cover, cover.isHeld, !settled else { return }
                    readConfirmedArchiveClosePolicy(context: context, expectedRevision: ticket.revision, allowRemoved: false) { policy in
                        if policy != nil { settle(true) } else { offerRecovery() }
                    }
                }
            }
            cover.watchPendingRetirement { [weak cover] in
                guard let cover, cover.originalAccountRetired(accountId: accountId, accountPeerId: peerId) else { return }
                // If the queued transaction never began, cancel explicitly
                // before rolling back its exact fence; otherwise it must
                // settle durably exactly once even after the old root retires.
                if gate.cancelBeforeBegin() {
                    settled = true
                    ArchiveProtectionPresentationFence.rollbackFailedWrite(ticket)
                }
                finish(false)
                cover.release()
            }
            Queue.mainQueue().after(5.0) { offerRecovery() }
            let _ = (writeArchiveTargetScope(context: context, confirmed: confirmed, plan: plan, generation: lockedGeneration, receipt: ticket.revision, gate: gate)
            |> deliverOnMainQueue).startStandalone(next: settle, completed: {
                if !settled { offerRecovery() }
            })
        }

        if plan.weakens && !ArchiveLockSession.shared.isUnlocked(accountId: accountId, accountPeerId: peerId) {
            presentArchivePasswordAlert(context: context, title: ArchiveLockLocalizedString.enterTitle, message: ArchiveLockLocalizedString.lockLessText, confirmTitle: ArchiveLockLocalizedString.unlock, verifyPassword: true, onSuccess: applyAuthorizedScope, onCancel: { finish(false) }, expectedGeneration: generation)
        } else {
            applyAuthorizedScope()
        }
    }
}

public func removeArchivePassword(context: AccountContext, expectedGeneration: UInt64? = nil, present: @escaping (ViewController) -> Void, completion: @escaping (Bool) -> Void) {
    guard let generation = ArchiveLockSession.shared.authorizationGeneration(accountId: context.account.id.int64, accountPeerId: context.account.peerId), expectedGeneration == nil || expectedGeneration == generation else {
        completion(false)
        return
    }
    func isCurrent() -> Bool {
        return ArchiveLockSession.shared.authorizationGeneration(accountId: context.account.id.int64, accountPeerId: context.account.peerId) == generation
    }
    let _ = (context.engine.data.get(
        TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings)
    )
    |> deliverOnMainQueue).startStandalone(next: { preference in
        guard isCurrent() else {
            completion(false)
            return
        }
        let settings: ChatArchiveSettings
        if let preference {
            guard let decoded = preference.get(ChatArchiveSettings.self) else { completion(false); return }
            settings = decoded
        } else {
            settings = .default
        }
        guard settings.pendingCredentialRevision == nil else { completion(false); return }
        guard migrateAndResolvePasswordProtected(context: context, settings: settings) else {
            completion(true)
            return
        }
        presentArchivePasswordAlert(
            context: context,
            title: ArchiveLockLocalizedString.removeTitle,
            message: ArchiveLockLocalizedString.removeText,
            confirmTitle: ArchiveLockLocalizedString.remove,
            verifyPassword: true,
            onSuccess: {
                guard isCurrent() else {
                    completion(false)
                    return
                }
                ArchiveLockSession.shared.relock()
                guard ArchivePasswordKeychain.clear(peerId: context.account.peerId) else {
                    completion(false)
                    Queue.mainQueue().after(0.3) {
                        let strings = context.sharedContext.currentPresentationData.with { $0 }.strings
                        let alert = UIAlertController(title: ArchiveLockLocalizedString.removeTitle, message: ArchiveLockLocalizedString.storageError, preferredStyle: .alert)
                        alert.addAction(UIAlertAction(title: strings.Common_OK, style: .cancel, handler: nil))
                        presentUIAlert(context: context, alert: alert, onUnavailableHost: {})
                    }
                    return
                }
                // Without the password nothing could open the accounts it hid, so they are shown again.
                let ownerId = context.account.id.int64
                let _ = updateHiddenAccountsSettings(accountManager: context.sharedContext.accountManager, { current in
                    return current.removingOwner(ownerId)
                }).startStandalone()
                // Completion waits for the write. The settings screen re-reads them as soon as it hears back; reading
                // them before the write landed found the old verifier next to an empty Keychain, and
                // `archiveIsPasswordProtected` stored that verifier back, so "Remove password" undid itself.
                let _ = (updateChatArchiveSettings(engine: context.engine) { current in
                    // The verifier copy and the enrolled-biometrics snapshot go too.
                    current.clearingLegacyPasswordHash().withUpdatedIsPasswordConfigured(false).withUpdatedPasswordVerifier(nil).withUpdatedBiometricsDomainState(nil)
                }
                |> deliverOnMainQueue).startStandalone(completed: {
                    ArchivePasswordKeychain.noteBackupVerifier(nil, peerId: context.account.peerId)
                    completion(true)
                })
            },
            onCancel: {
                completion(false)
            },
            expectedGeneration: generation
        )
    })
}

/// Mute every peer currently in the archive that is not already muted forever.
/// Runs at most once per process lifetime.
public func muteAllArchivedChatsIfNeeded(context: AccountContext) {
    guard ArchiveLockSession.shared.claimMuteSweep(accountPeerId: context.account.peerId) else {
        return
    }
    alignKeepArchivedUnmutedIfNeeded(context: context)
    muteAllArchivedChats(context: context)
}

public func muteAllArchivedChats(context: AccountContext) {
    let _ = (context.account.postbox.transaction { transaction -> [EnginePeer.Id] in
        let peerIds = transaction.chatListGetAllPeerIds(groupId: Namespaces.PeerGroup.archive)
        var toMute: [EnginePeer.Id] = []
        for peerId in peerIds {
            var notificationPeerId = peerId
            if let peer = transaction.getPeer(peerId), peer is TelegramSecretChat, let associatedPeerId = peer.associatedPeerId {
                notificationPeerId = associatedPeerId
            }
            let settings = transaction.getPeerNotificationSettings(id: notificationPeerId) as? TelegramPeerNotificationSettings
            switch settings?.muteState {
            case let .muted(until) where until == Int32.max:
                continue
            default:
                toMute.append(peerId)
            }
        }
        return toMute
    }
    |> mapToSignal { peerIds -> Signal<Never, NoError> in
        if peerIds.isEmpty {
            return .complete()
        }
        return context.engine.peers.updateMultiplePeerMuteSettings(peerIds: peerIds, muted: true)
    }).startStandalone()
}

private func overlayMediaPeerId(from stateOrLoading: SharedMediaPlayerItemPlaybackStateOrLoading) -> EnginePeer.Id? {
    switch stateOrLoading {
    case .loading:
        return nil
    case let .state(state):
        if let playlistId = state.playlistId as? PeerMessagesMediaPlaylistId {
            switch playlistId {
            case let .peer(peerId), let .recentActions(peerId), let .savedMusic(peerId):
                return peerId
            case .feed, .custom:
                break
            }
        }
        if let itemId = state.item.id as? PeerMessagesMediaPlaylistItemId {
            return itemId.messageId.peerId
        }
        if let location = state.playlistLocation as? PeerMessagesPlaylistLocation {
            switch location.playlistId {
            case let .peer(peerId), let .recentActions(peerId), let .savedMusic(peerId):
                return peerId
            case .feed, .custom:
                return nil
            }
        }
        return nil
    }
}

private func stopOverlayMediaForArchivedPeers(context: AccountContext, archivedPeerIds: Set<EnginePeer.Id>, generation: UInt64) {
    guard !archivedPeerIds.isEmpty else {
        return
    }
    let mediaManager = context.sharedContext.mediaManager
    let _ = (combineLatest(
        mediaManager.globalMediaPlayerState,
        mediaManager.musicMediaPlayerState
    )
    |> take(1)
    |> deliverOnMainQueue).startStandalone(next: { globalState, musicState in
        guard ArchiveLockSession.shared.authorizationGeneration(accountId: context.account.id.int64, accountPeerId: context.account.peerId) == generation else {
            return
        }
        if let (_, stateOrLoading, type) = globalState, let peerId = overlayMediaPeerId(from: stateOrLoading), archivedPeerIds.contains(peerId) {
            mediaManager.setPlaylist(nil, type: type, control: .playback(.pause))
        }
        if let (_, stateOrLoading, type) = musicState, let peerId = overlayMediaPeerId(from: stateOrLoading), archivedPeerIds.contains(peerId) {
            mediaManager.setPlaylist(nil, type: type, control: .playback(.pause))
        }
    })
}

private var archiveLockProtectedControllerKey: UInt8 = 0

/// Marks a screen that only makes sense while the Archive is unlocked (e.g. Archive settings opened from the Archive),
/// so a relock closes it together with the Archive list.
public func markArchiveLockProtected(_ controller: UIViewController, isProtected: Bool = true) {
    objc_setAssociatedObject(controller, &archiveLockProtectedControllerKey, isProtected as NSNumber, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
}

private var archiveExternalPeerScopeKey: UInt8 = 0

/// A standalone notification mini-app has no ChatController peer on its
/// navigation wrapper; preserve the target for ordinary relock/cover logic.
public func markArchiveExternalPeerScoped(_ controller: UIViewController, peerId: EnginePeer.Id) {
    objc_setAssociatedObject(controller, &archiveExternalPeerScopeKey, NSNumber(value: peerId.toInt64()), .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
}

private func archivePrivacyTracksController(_ controller: UIViewController) -> Bool {
    return controller is ChatListController || controller is ChatController || controller is PeerInfoScreen
        || controller is GalleryController || controller is StoryContainerScreen || controller is OverlayAudioPlayerController
        || controller is ContextControllerProtocol
        || objc_getAssociatedObject(controller, &archiveExternalPeerScopeKey) != nil
        || (objc_getAssociatedObject(controller, &archiveLockProtectedControllerKey) as? NSNumber)?.boolValue == true
}

private func archiveLockShouldDismiss(_ controller: UIViewController, archivedPeerIds: Set<EnginePeer.Id>, archiveFolderProtected: Bool? = nil) -> Bool {
    // A covered privacy-management transition also retires context-menu
    // containers whose extracted snapshots may outlive the source list.
    if archiveFolderProtected != nil, controller is ContextControllerProtocol { return true }
    if let chatList = controller as? ChatListController {
        switch chatList.location {
        case .chatList(groupId: .archive):
            return archiveFolderProtected ?? ArchiveLockSession.shared.isPasswordConfigured
        case let .forum(peerId), let .savedMessagesChats(peerId):
            if archivedPeerIds.contains(peerId) { return true }
        default:
            break
        }
    }
    if (objc_getAssociatedObject(controller, &archiveLockProtectedControllerKey) as? NSNumber)?.boolValue == true {
        return true
    }
    if archivedPeerIds.isEmpty {
        return false
    }
    if let scope = objc_getAssociatedObject(controller, &archiveExternalPeerScopeKey) as? NSNumber,
       archivedPeerIds.contains(where: { $0.toInt64() == scope.int64Value }) { return true }
    if let chat = controller as? ChatController, let peerId = chat.chatLocation.peerId, archivedPeerIds.contains(peerId) {
        return true
    }
    if let peerInfo = controller as? PeerInfoScreen, peerInfo.archiveLockProtectsContents, archivedPeerIds.contains(peerInfo.peerId) {
        return true
    }
    if let overlayPlayer = controller as? OverlayAudioPlayerController, let peerId = overlayPlayer.chatLocation.peerId, archivedPeerIds.contains(peerId) {
        return true
    }
    if let gallery = controller as? GalleryController, let peerId = gallery.sourcePeerId, archivedPeerIds.contains(peerId) {
        return true
    }
    if let story = controller as? StoryContainerScreen, let peerId = story.focusedPeerId, archivedPeerIds.contains(peerId) {
        return true
    }
    return false
}

/// Work only with this account's root. A protected inline forum and a
/// retained search are not independent navigation-stack controllers.
private func rootChatLists(navigationController: NavigationController, context: AccountContext) -> [ChatListController] {
    var controllers: [UIViewController] = navigationController.viewControllers
    if let tabController = navigationController.viewControllers.first as? TabBarController {
        controllers.append(contentsOf: tabController.controllers)
    }
    return controllers.compactMap { controller -> ChatListController? in
        guard let list = controller as? ChatListController, case .chatList(groupId: .root) = list.location,
              list.context.account.id == context.account.id, list.context.account.peerId == context.account.peerId else { return nil }
        return list
    }
}

private func rootHasProtectedInline(_ list: ChatListController, policy: ArchiveConfirmedScreenPolicy) -> Bool {
    switch list.effectiveLocation {
    case let .forum(peerId), let .savedMessagesChats(peerId):
        return policy.lockedPeerIds.contains(peerId)
    default:
        return false
    }
}

private func closeProtectedRootChatListContent(navigationController: NavigationController, context: AccountContext, policy: ArchiveConfirmedScreenPolicy) {
    for list in rootChatLists(navigationController: navigationController, context: context) {
        // A search/inline transition can retain private previews even after a
        // logical isSearchActive or effectiveLocation flag has cleared.
        list.retireArchivePrivacyTransientContent()
    }
}

private func archiveConfirmedPresentationRemains(navigationController: NavigationController, context: AccountContext, policy: ArchiveConfirmedScreenPolicy) -> Bool {
    if navigationContainsArchiveUI(navigationController, archivedPeerIds: policy.lockedPeerIds, archiveFolderProtected: policy.archiveFolderProtected) {
        return true
    }
    if rootChatLists(navigationController: navigationController, context: context).contains(where: { rootHasProtectedInline($0, policy: policy) || $0.hasArchivePrivacyTransientContent }) {
        return true
    }
    // Include controllers hosted/presented outside the navigation stack.
    // A detached old controller is not a visible presentation.
    var remains = false
    navigationController.currentWindow?.forEachController { contained in
        guard let controller = contained as? UIViewController, let view = controller.viewIfLoaded, view.window != nil else { return }
        if archiveLockShouldDismiss(controller, archivedPeerIds: policy.lockedPeerIds, archiveFolderProtected: policy.archiveFolderProtected),
           !view.isHidden || !view.accessibilityElementsHidden {
            remains = true
        }
    }
    return remains
}

private func dismissPresentedArchiveControllers(from navigationController: UINavigationController, archivedPeerIds: Set<EnginePeer.Id>, confirmedPolicy: ArchiveConfirmedScreenPolicy? = nil) {
    var toDismiss: [ViewController] = []
    let stackIdentities = Set(navigationController.viewControllers.map { ObjectIdentifier($0) })
    
    let enqueue: (UIViewController) -> Void = { controller in
        guard let controller = controller as? ViewController else {
            return
        }
        guard archiveLockShouldDismiss(controller, archivedPeerIds: archivedPeerIds, archiveFolderProtected: confirmedPolicy?.archiveFolderProtected) else {
            return
        }
        if stackIdentities.contains(ObjectIdentifier(controller)) {
            return
        }
        if !toDismiss.contains(where: { $0 === controller }) {
            toDismiss.append(controller)
        }
    }
    
    let collectFromHost: (ViewController) -> Void = { host in
        host.forEachController { contained in
            if let viewController = contained as? ViewController {
                enqueue(viewController)
            }
            return true
        }
    }
    
    for controller in navigationController.viewControllers {
        if let viewController = controller as? ViewController {
            collectFromHost(viewController)
        }
    }
    
    if let navigationController = navigationController as? NavigationController {
        navigationController.currentWindow?.forEachController { contained in
            if let viewController = contained as? ViewController {
                enqueue(viewController)
            }
        }
        for overlay in navigationController.overlayControllers {
            enqueue(overlay)
        }
        for overlay in navigationController.globalOverlayControllers {
            enqueue(overlay)
        }
    }
    
    for controller in toDismiss {
        if confirmedPolicy != nil {
            controller.viewIfLoaded?.isHidden = true
            controller.viewIfLoaded?.accessibilityElementsHidden = true
        }
        controller.dismiss(animated: false)
    }
}

/// Pop Archive chat-list controllers and any open chats / peer-info / gallery / story / overlay
/// audio surfaces whose peer currently lives in Archive. Also stops overlay media playback for
/// those peers. Safe to call multiple times; never animates (avoids races with swipe/context completions).
public func dismissOpenArchiveControllers(from navigationController: UINavigationController?, context: AccountContext? = nil) {
    dismissOpenArchiveControllers(from: navigationController, context: context, confirmedPolicy: nil)
}

private func dismissOpenArchiveControllers(from navigationController: UINavigationController?, context: AccountContext?, confirmedPolicy: ArchiveConfirmedScreenPolicy?) {
    let expectedGeneration: UInt64?
    if let context {
        guard let generation = ArchiveLockSession.shared.authorizationGeneration(accountId: context.account.id.int64, accountPeerId: context.account.peerId) else {
            return
        }
        expectedGeneration = generation
    } else {
        expectedGeneration = nil
    }
    func isCurrent() -> Bool {
        if let context, let expectedGeneration {
            return ArchiveLockSession.shared.authorizationGeneration(accountId: context.account.id.int64, accountPeerId: context.account.peerId) == expectedGeneration
        }
        return true
    }
    let apply: (Set<EnginePeer.Id>) -> Void = { archivedPeerIds in
        let work = {
            guard isCurrent() else {
                return
            }
            defer {
                if let context {
                    // Presented controllers can finish dismissing on the next runloop.
                    Queue.mainQueue().async {
                        guard isCurrent() else {
                            return
                        }
                        removeArchiveLockSwitcherCover(context: context)
                    }
                }
            }
            if let context, let expectedGeneration {
                stopOverlayMediaForArchivedPeers(context: context, archivedPeerIds: archivedPeerIds, generation: expectedGeneration)
            }
            guard let navigationController else {
                return
            }
            dismissPresentedArchiveControllers(from: navigationController, archivedPeerIds: archivedPeerIds, confirmedPolicy: confirmedPolicy)
            
            let controllers = navigationController.viewControllers
            let filtered = controllers.filter { controller in
                return !archiveLockShouldDismiss(controller, archivedPeerIds: archivedPeerIds, archiveFolderProtected: confirmedPolicy?.archiveFolderProtected)
            }
            guard filtered.count != controllers.count else {
                return
            }
            // Prefer a single pop when only the top controller is leaving — cheaper and less
            // crash-prone than replacing the whole stack mid-transition.
            guard !filtered.isEmpty else {
                return
            }
            if confirmedPolicy != nil {
                // These controllers are being removed non-animated. Conceal
                // their actual view and AX tree before the next rendered frame.
                for controller in controllers where archiveLockShouldDismiss(controller, archivedPeerIds: archivedPeerIds, archiveFolderProtected: confirmedPolicy?.archiveFolderProtected) {
                    controller.viewIfLoaded?.isHidden = true
                    controller.viewIfLoaded?.accessibilityElementsHidden = true
                }
            }
            if controllers.count == filtered.count + 1,
               let topController = controllers.last,
               archiveLockShouldDismiss(topController, archivedPeerIds: archivedPeerIds, archiveFolderProtected: confirmedPolicy?.archiveFolderProtected) {
                navigationController.popViewController(animated: false)
            } else {
                navigationController.setViewControllers(filtered, animated: false)
            }
        }
        if Queue.mainQueue().isCurrent() {
            work()
        } else {
            Queue.mainQueue().async(work)
        }
    }
    if let confirmedPolicy {
        apply(confirmedPolicy.lockedPeerIds)
        return
    }
    if let context, let lockedPeerIds = ArchiveLockSession.shared.currentLockedPeerIds(accountId: context.account.id.int64, accountPeerId: context.account.peerId) {
        apply(lockedPeerIds)
        return
    } else if context == nil, ArchiveLockSession.shared.areLockedPeerIdsResolved {
        apply(ArchiveLockSession.shared.currentLockedPeerIds())
        return
    }
    // Do not apply an empty peer-id set first: that would pop the Archive folder but leave
    // archived chats / Peer Info / gallery on the stack until the async fetch lands (App
    // Switcher leak window). Wait for the full id set when we have a context; otherwise only
    // the folder match (empty ids still dismisses `.archive` chat lists) is available.
    if let context {
        let _ = (context.account.postbox.transaction { transaction -> Set<EnginePeer.Id> in
            return archiveLockedPeerIds(transaction: transaction)
        }
        |> deliverOnMainQueue).startStandalone(next: apply)
    } else {
        apply([])
    }
}

/// After moving a chat out of Archive: hide the folder again, clear the
/// password session, and leave the Archive screen. Unarchived peers become
/// searchable again automatically (search filters on live group membership).
public func lockArchiveAfterUnarchive(navigationController: UINavigationController?, context: AccountContext? = nil) {
    // Without a password the Archive behaves like the stock one: unarchiving a chat from inside it
    // removes that row and nothing else — it must not hide the folder or close the screen.
    guard ArchiveLockSession.shared.isPasswordConfigured else {
        return
    }
    ArchiveLockSession.shared.relock()
    // Defer navigation mutation until after the unarchive swipe/context
    // completion finishes — tearing down Archive VC synchronously was crashing.
    Queue.mainQueue().after(0.3, {
        dismissOpenArchiveControllers(from: navigationController, context: context)
    })
}

/// Filters share and search results using the same archive-lock state as the chat list.
public func archiveSearchFilteredPeers(context: AccountContext, peers: [EnginePeer]) -> Signal<[EnginePeer], NoError> {
    return context.account.postbox.transaction { transaction in
        peers.filter { !archiveSearchShouldHide(transaction: transaction, peerId: $0.id, accountId: context.account.id.int64) }
    }
}

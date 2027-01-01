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

public enum ArchiveUnlockResult {
    case unlocked
    case cancelled
    /// Archive is not password-protected.
    case notProtected
}

private func migrateAndResolvePasswordProtected(context: AccountContext, settings: ChatArchiveSettings) -> Bool {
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
            current.withUpdatedPasswordVerifier(hash)
        }.startStandalone()
    }
    if ArchivePasswordKeychain.hasPassword(peerId: peerId), settings.legacyLockPasswordHash != nil || (protected && !settings.isPasswordConfigured) {
        // Also backfills isPasswordConfigured for accounts that set a password before that
        // flag existed, so the notification/CallKit redaction check (which only has Postbox,
        // not Keychain, access in the Notification Service Extension) stays correct.
        let _ = updateChatArchiveSettings(engine: context.engine) { current in
            current.clearingLegacyPasswordHash().withUpdatedIsPasswordConfigured(true)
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
        let settings = preference?.get(ChatArchiveSettings.self) ?? .default
        if settings.isPasswordConfigured {
            return true
        }
        let protected = archiveIsPasswordProtected(peerId: peerId, settings: settings)
        if protected {
            // Accounts that set the password before the Postbox mirror existed: write the mirror now, so search, contacts,
            // notifications and a launch with the device still locked (Keychain unreadable) all see the lock.
            let _ = updateChatArchiveSettings(engine: context.engine) { current in
                current.withUpdatedIsPasswordConfigured(true)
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
        let settings = preference?.get(ChatArchiveSettings.self) ?? .default
        return (settings.locksArchive, settings.locksSavedMessages)
    }
    |> distinctUntilChanged(isEqual: { $0.archive == $1.archive && $0.savedMessages == $1.savedMessages })
}

private weak var archiveSwitcherCoveringView: WindowCoveringView?

private func navigationContainsArchiveUI(_ navigationController: NavigationController, archivedPeerIds: Set<EnginePeer.Id>) -> Bool {
    let check: (UIViewController) -> Bool = { controller in
        return archiveLockShouldDismiss(controller, archivedPeerIds: archivedPeerIds)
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

private func archiveLockedPeerIdsSignal(context: AccountContext) -> Signal<Set<EnginePeer.Id>, NoError> {
    let passwordConfigured = context.engine.data.subscribe(
        TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings)
    )
    |> map { preference in
        return preference?.get(ChatArchiveSettings.self) ?? .default
    }
    |> distinctUntilChanged
    
    return combineLatest(
        passwordConfigured,
        context.engine.messages.chatList(group: .archive, count: 100)
    )
    |> mapToSignal { settings, _ -> Signal<Set<EnginePeer.Id>, NoError> in
        if !settings.isPasswordConfigured {
            return .single([])
        }
        return context.account.postbox.transaction { transaction in
            return archiveLockedPeerIds(transaction: transaction)
        }
    }
    |> distinctUntilChanged
}

/// Whether a search result from this chat stays out of global results while its lock is in force: chats in a locked
/// Archive, and Saved Messages under its own lock. For searches outside ChatListUI that list whole messages. Safe off the
/// main queue (the session is lock-protected); the session is bound by the gates the app has already passed.
public func archiveLockHidesSearchResult(context: AccountContext, peerId: EnginePeer.Id) -> Bool {
    return ArchiveLockSession.shared.isLockedArchivedPeer(peerId)
}

/// Sync Peer Info gate: false when a password is configured, the session is locked, and the
/// peer lives in Archive (or the locked-peer cache has not been read yet — fail closed).
public func archivePeerInfoAllowed(context: AccountContext, peerId: EnginePeer.Id) -> Bool {
    bindArchiveLockSession(context: context)
    return !ArchiveLockSession.shared.isLockedArchivedPeer(peerId)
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
    ArchiveLockSession.shared.bindLockedPeerIds(accountId: context.account.id.int64, lockedPeerIds: archiveLockedPeerIdsSignal(context: context))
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
    func isCurrent() -> Bool {
        return expectedGeneration == nil || ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: accountPeerId) == expectedGeneration
    }
    let completion: (ArchiveUnlockResult) -> Void = { result in
        completionImpl(isCurrent() ? result : .cancelled)
    }
    if expectedGeneration == nil {
        bindArchiveLockSession(context: context)
    }
    guard isCurrent(), unlockSession || expectedGeneration != nil else {
        completion(.cancelled)
        return
    }
    let authorizationGeneration = ArchiveLockSession.shared.authorizationGeneration
    func acceptAuthentication() -> Bool {
        if let expectedGeneration {
            if !unlockSession {
                // A lock-management mutation needs password proof, not an
                // open session that would reveal other protected chats.
                return isCurrent()
            }
            return ArchiveLockSession.shared.unlock(accountId: accountId, accountPeerId: accountPeerId, generation: expectedGeneration)
        }
        // Legacy prompts tolerate transient same-account inactivity (e.g. password autofill).
        guard ArchiveLockSession.shared.authorizationGeneration == authorizationGeneration || ArchiveLockSession.shared.isBound(accountPeerId: accountPeerId) else {
            return false
        }
        ArchiveLockSession.shared.unlock()
        return true
    }
    
    let _ = (context.engine.data.get(
        TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings)
    )
    |> deliverOnMainQueue).startStandalone(next: { preference in
        guard isCurrent() else {
            completion(.cancelled)
            return
        }
        let settings = preference?.get(ChatArchiveSettings.self) ?? .default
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
        if expectedGeneration == nil ? ArchiveLockSession.shared.isUnlocked : ArchiveLockSession.shared.isUnlocked(accountId: context.account.id.int64, accountPeerId: context.account.peerId) {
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
                    // A relock while the prompt was up bumps the generation. It used to turn the correct password into a
                    // cancel after the screen had closed, so nothing opened; only a switch to another account voids it.
                    guard isCurrent(), expectedGeneration != nil || ArchiveLockSession.shared.authorizationGeneration == authorizationGeneration || ArchiveLockSession.shared.isBound(accountPeerId: accountPeerId) else {
                        completion(.cancelled)
                        return
                    }
                    // The password proves the owner, so this is the moment to record which faces / fingers
                    // are enrolled: Face ID is trusted only against a snapshot taken after the password.
                    if settings.useBiometrics, settings.biometricsDomainState == nil, let domainState = LocalAuth.currentBiometricsDomainState(), !domainState.isEmpty {
                        let _ = updateChatArchiveSettings(engine: context.engine) { current in
                            current.withUpdatedBiometricsDomainState(domainState)
                        }.startStandalone()
                    }
                    guard acceptAuthentication() else {
                        completion(.cancelled)
                        return
                    }
                    completion(.unlocked)
                },
                onCancel: {
                    completion(.cancelled)
                },
                allowOwnerReset: true,
                fullScreenSubject: subject,
                expectedGeneration: expectedGeneration,
                ownerResetUnlockSession: unlockSession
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
            let _ = (LocalAuth.auth(reason: ArchiveLockLocalizedString.biometricReason)
            |> deliverOnMainQueue).start(next: { success, domainState in
                endSuppress()
                releaseBiometrics()
                guard isCurrent() else {
                    completion(.cancelled)
                    return
                }
                if success, let trusted = settings.biometricsDomainState, let domainState, !domainState.isEmpty, domainState != trusted {
                    // Biometric enrollment changed since Face ID / Touch ID was turned on: fall back to the password and stop
                    // trusting biometrics until the owner turns it on again.
                    Logger.shared.log("ArchiveLock", "biometric enrollment changed; biometrics disabled for the Archive")
                    let _ = updateChatArchiveSettings(engine: context.engine) { current in
                        current.withUpdatedUseBiometrics(false).withUpdatedBiometricsDomainState(nil)
                    }.startStandalone()
                    showPasswordPrompt()
                    return
                }
                if success, settings.biometricsDomainState == nil {
                    // Biometrics were switched on before the enrolment was recorded. Trusting whatever face scans first
                    // would let anyone who knows the device passcode enrol their own face and open the Archive, so this
                    // unlock goes through the password once; the password path above then records the enrolment.
                    Logger.shared.log("ArchiveLock", "no recorded biometric enrolment; asking for the password once")
                    showPasswordPrompt()
                    return
                }
                if success {
                    guard isCurrent(), expectedGeneration != nil || ArchiveLockSession.shared.authorizationGeneration == authorizationGeneration || ArchiveLockSession.shared.isBound(accountPeerId: accountPeerId) else {
                        completion(.cancelled)
                        return
                    }
                    // Same reset the password path does on success. Both outcomes mean the owner
                    // proved who they are, and the counter throttles guessing, not the owner — but
                    // only one of the two was clearing it, so unlocking with Face ID left the
                    // cooldown standing and the next password entry could still be refused.
                    ArchivePasswordKeychain.clearFailureState(peerId: context.account.peerId)
                    guard acceptAuthentication() else {
                        completion(.cancelled)
                        return
                    }
                    completion(.unlocked)
                } else {
                    showPasswordPrompt()
                }
            }, completed: {
                endSuppress()
                releaseBiometrics()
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
        let settings = preference?.get(ChatArchiveSettings.self) ?? .default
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
    if expectedGeneration == nil {
        bindArchiveLockSession(context: context)
    }
    func isCurrent() -> Bool {
        return expectedGeneration == nil || ArchiveLockSession.shared.authorizationGeneration(accountId: context.account.id.int64, accountPeerId: context.account.peerId) == expectedGeneration
    }
    guard isCurrent(), unlockSession || expectedGeneration != nil else {
        completion(.cancelled)
        return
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
        let settings = preference?.get(ChatArchiveSettings.self) ?? .default
        let protected = migrateAndResolvePasswordProtected(context: context, settings: settings)
        let isSavedMessages = peerId == context.account.peerId
        let covered = settings.individuallyLockedPeers.contains(peerId) || (isSavedMessages ? settings.locksSavedMessages : (group == .archive && settings.locksArchive))
        guard covered, protected else {
            completion(.notProtected)
            return
        }
        if expectedGeneration == nil ? ArchiveLockSession.shared.isUnlocked : ArchiveLockSession.shared.isUnlocked(accountId: context.account.id.int64, accountPeerId: context.account.peerId) {
            completion(.unlocked)
            return
        }
        ensureArchiveUnlocked(context: context, forSavedMessages: isSavedMessages, individuallyLockedPeer: peerId, expectedGeneration: expectedGeneration, unlockSession: unlockSession, present: present, completion: completion)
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
    ownerResetUnlockSession: Bool = true
) {
    func isCurrent() -> Bool {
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
                    wrappedOnSuccess()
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
            guard !finished, let screen else { return }
            guard isCurrent() else {
                finished = true
                screen.close()
                wrappedOnCancel()
                return
            }
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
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

/// Block ordinary navigation while the authenticated Keychain write and its
/// durable Postbox policy are in flight. Never replace App Lock or remove a
/// cover owned by another account/surface. Individual list fences outlive
/// this transaction and only uncover their own new rendered rows.
func beginArchiveProtectionCommitCover(context: AccountContext) -> () -> Void {
    guard let window = context.sharedContext.mainWindow, window.coveringView == nil else { return {} }
    let cover = WindowCoveringView()
    cover.backgroundColor = context.sharedContext.currentPresentationData.with({ $0 }).theme.chatList.backgroundColor.withAlphaComponent(1.0)
    cover.accessibilityViewIsModal = true
    cover.isUserInteractionEnabled = true
    window.coveringView = cover
    return {
        if window.coveringView === cover {
            window.coveringView = nil
        }
    }
}

/// Read the current authoritative account preference *after* final user
/// confirmation, before changing Keychain. An unreadable stored preference is
/// not evidence that an old lock is absent.
private func readArchiveProtectionSettingsForConfirmation(context: AccountContext, completion: @escaping (ChatArchiveSettings?) -> Void) {
    var answered = false
    let _ = (context.engine.data.get(
        TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings)
    )
    |> deliverOnMainQueue).startStandalone(next: { preference in
        guard !answered else { return }
        answered = true
        if let preference {
            completion(preference.get(ChatArchiveSettings.self))
        } else {
            completion(.default)
        }
    }, completed: {
        if !answered { answered = true; completion(nil) }
    })
}

public func setArchivePassword(context: AccountContext, firstLockedPeer: EnginePeer.Id? = nil, expectedGeneration: UInt64? = nil, unlockSession: Bool = true, requiresUnconfigured: Bool = true, present: @escaping (ViewController) -> Void, completion: @escaping (Bool) -> Void) {
    let accountId = context.account.id.int64
    let peerId = context.account.peerId
    guard let generation = ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: peerId),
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
            let initialEnrollment = requiresUnconfigured || firstLockedPeer != nil
            guard let ticket = ArchiveProtectionPresentationFence.begin(accountId: accountId, accountPeerId: peerId, generation: generation, requiresLocked: initialEnrollment && !unlockSession) else {
                finish(false)
                return
            }
            let releaseCommitCover = beginArchiveProtectionCommitCover(context: context)
            let fail: () -> Void = {
                ArchiveProtectionPresentationFence.rollbackFailedWrite(ticket)
                releaseCommitCover()
                finish(false)
            }
            readArchiveProtectionSettingsForConfirmation(context: context) { confirmedSettings in
                guard ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: peerId) == generation, let confirmedSettings else { fail(); return }
                let verifier: String?
                if initialEnrollment {
                    guard !confirmedSettings.isPasswordConfigured, confirmedSettings.passwordVerifier == nil, confirmedSettings.legacyLockPasswordHash == nil,
                          let added = ArchivePasswordKeychain.storeNewPassword(password: password, peerId: peerId) else { fail(); return }
                    verifier = added
                } else {
                    // Separately authorized owner recovery/replacement.
                    guard ArchivePasswordKeychain.store(password: password, peerId: peerId) else { fail(); return }
                    verifier = ArchivePasswordKeychain.loadHash(peerId: peerId)
                }
                ArchivePasswordKeychain.clearFailureState(peerId: context.account.peerId)
                ArchivePasswordKeychain.noteBackupVerifier(verifier, peerId: context.account.peerId)
                // Whoever sets the password is the owner it trusts, so the enrolment is recorded now. Clearing it made the
                // first Face ID unlock after a new password ask for the password again.
                let domainState = LocalAuth.currentBiometricsDomainState()
                let _ = (updateChatArchiveSettings(engine: context.engine) { current in
                    var updated = current.clearingLegacyPasswordHash().withUpdatedIsPasswordConfigured(true).withUpdatedPasswordVerifier(verifier).withUpdatedBiometricsDomainState(current.useBiometrics ? domainState : nil)
                    if let firstLockedPeer {
                        updated = updated.withUpdatedIndividualLock(firstLockedPeer, locked: true)
                        if initialEnrollment {
                            updated = updated.withUpdatedLockTargets(archive: false, savedMessages: false)
                        }
                    } else if initialEnrollment {
                        // Removing an individual-only password can leave both
                        // standard targets off and no individual peers. A new
                        // generic password must still protect at least one
                        // target. Normalize through the existing policy, which
                        // falls back to Archive only and preserves valid choices.
                        updated = updated.withUpdatedLockTargets(archive: updated.locksArchive, savedMessages: updated.locksSavedMessages)
                    }
                    // Receipt and policy are inseparable. Later mirror/biometric/
                    // notification updates preserve the receipt.
                    updated.protectionPresentationRevision = ticket.revision
                    return updated
                }
                |> deliverOnMainQueue).startStandalone(completed: {
                    // The stored credential must always receive its own Postbox
                    // mirror even if the account changed while storage completed;
                    // the generic flow's generation guard rejects stale UI success.
                    clearStaleArchiveNotifications(context: context)
                    ArchiveProtectionPresentationFence.markDurablyCommitted(ticket)
                    releaseCommitCover()
                    finish(true)
                })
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
    presentArchivePasswordAlert(
        context: context,
        title: ArchiveLockLocalizedString.enterTitle,
        message: ArchiveLockLocalizedString.changeCurrentText,
        confirmTitle: ArchiveLockLocalizedString.continueAction,
        verifyPassword: true,
        onSuccess: {
            presentArchivePasswordAlert(
                context: context,
                title: ArchiveLockLocalizedString.setTitle,
                message: ArchiveLockLocalizedString.setText,
                confirmTitle: ArchiveLockLocalizedString.continueAction,
                verifyPassword: false,
                onSuccess: {
                    completion(true)
                },
                onCancel: {
                    completion(false)
                },
                capturePassword: { password in
                    guard ArchivePasswordKeychain.store(password: password, peerId: context.account.peerId) else {
                        return false
                    }
                    ArchivePasswordKeychain.clearFailureState(peerId: context.account.peerId)
                    let verifier = ArchivePasswordKeychain.loadHash(peerId: context.account.peerId)
                    // The cached backup copy follows the new password at once (as `setArchivePassword` does): while it
                    // held the old verifier, the old password still matched and was written back into the Keychain.
                    ArchivePasswordKeychain.noteBackupVerifier(verifier, peerId: context.account.peerId)
                    let _ = updateChatArchiveSettings(engine: context.engine) { current in
                        current.withUpdatedPasswordVerifier(verifier)
                    }.startStandalone()
                    return true
                }
            )
        },
        onCancel: {
            completion(false)
        }
    )
}

/// Toggle per-account Face ID/Touch ID as a convenience unlock. Only meaningful while a
/// password is set; the settings UI hides this row otherwise.
public func setArchiveUseBiometrics(context: AccountContext, enabled: Bool) {
    // Remember which enrollment was trusted; a face or finger added later must not open the Archive. The enrolment is
    // trusted only while this account's Archive is open, i.e. after its password: otherwise someone who knows the
    // device passcode could enrol their own face and then switch Face ID on. Without a snapshot the next Face ID
    // success asks for the password once, which records it.
    let domainState = enabled && ArchiveLockSession.shared.isUnlocked(accountPeerId: context.account.peerId) ? LocalAuth.currentBiometricsDomainState() : nil
    let _ = updateChatArchiveSettings(engine: context.engine) { current in
        current.withUpdatedUseBiometrics(enabled).withUpdatedBiometricsDomainState(domainState)
    }.startStandalone()
}

/// Asks for the owner's Archive password before the app opens one of the accounts it hides (or signs it out), presenting
/// over `context`, the account on screen. Password only: Face ID would let anyone holding the unlocked phone open an
/// account they cannot see. No prompt while the owner's Archive is already open: that password was just entered.
/// `completion(true)` once it matched; the caller unlocks `HiddenAccountsSession` and goes on.
public func ensureHiddenAccountUnlocked(context: AccountContext, owner: AccountContext, completion: @escaping (Bool) -> Void) {
    if ArchiveLockSession.shared.isUnlocked(accountPeerId: owner.account.peerId) {
        completion(true)
        return
    }
    let _ = (owner.engine.data.get(
        TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings)
    )
    |> deliverOnMainQueue).startStandalone(next: { preference in
        let settings = preference?.get(ChatArchiveSettings.self) ?? .default
        let peerId = owner.account.peerId
        guard archiveIsPasswordProtected(peerId: peerId, settings: settings) else {
            // The owner has no password any more, so it hides nothing (`SharedAccountContextImpl` shows such accounts).
            completion(true)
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
                completion(true)
            },
            onCancel: {
                completion(false)
            },
            passwordPeerId: peerId,
            fullScreenSubject: .hiddenAccount
        )
    })
}

/// Hide `hiddenAccount` behind the Archive password of `context` (the account on screen, which must have one), or show it
/// again. Hiding takes effect at once and asks nothing; showing it again asks for the password unless the Archive is open.
public func setAccountHidden(context: AccountContext, hiddenAccount: AccountContext, hidden: Bool, present: @escaping (ViewController) -> Void, completion: @escaping (Bool) -> Void) {
    let ownerId = context.account.id.int64
    let hiddenId = hiddenAccount.account.id.int64
    let apply: () -> Void = {
        let _ = updateHiddenAccountsSettings(accountManager: context.sharedContext.accountManager, { current in
            return current.withHidden(hiddenId, ownerAccountId: hidden ? ownerId : nil)
        }).startStandalone()
        if hidden {
            clearHiddenAccountTraces(context: hiddenAccount)
        }
        completion(true)
    }
    if hidden || ArchiveLockSession.shared.isUnlocked(accountPeerId: context.account.peerId) {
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
        }
    )
}

/// Change what the password locks (Archive settings). Locking more asks nothing; locking less asks for the password unless
/// the Archive is open, like removing it. At least one of the two stays locked.
public func setArchiveLockTargets(context: AccountContext, archive: Bool, savedMessages: Bool, present: @escaping (ViewController) -> Void, completion: @escaping (Bool) -> Void) {
    let _ = (context.engine.data.get(
        TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings)
    )
    |> deliverOnMainQueue).startStandalone(next: { preference in
        let current = preference?.get(ChatArchiveSettings.self) ?? .default
        let updated = current.withUpdatedLockTargets(archive: archive, savedMessages: savedMessages)
        let apply: () -> Void = {
            let _ = updateChatArchiveSettings(engine: context.engine) { settings in
                settings.withUpdatedLockTargets(archive: archive, savedMessages: savedMessages)
            }.startStandalone()
            if updated.isArchiveLocked || updated.isSavedMessagesLocked {
                clearStaleArchiveNotifications(context: context)
            }
            completion(updated.locksArchive == archive && updated.locksSavedMessages == savedMessages)
        }
        let weakens = (current.locksArchive && !updated.locksArchive) || (current.locksSavedMessages && !updated.locksSavedMessages)
        if !weakens || ArchiveLockSession.shared.isUnlocked || !migrateAndResolvePasswordProtected(context: context, settings: current) {
            apply()
            return
        }
        presentArchivePasswordAlert(
            context: context,
            title: ArchiveLockLocalizedString.enterTitle,
            message: ArchiveLockLocalizedString.lockLessText,
            confirmTitle: ArchiveLockLocalizedString.unlock,
            verifyPassword: true,
            onSuccess: {
                apply()
            },
            onCancel: {
                completion(false)
            }
        )
    })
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
        let settings = preference?.get(ChatArchiveSettings.self) ?? .default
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

private func archiveLockShouldDismiss(_ controller: UIViewController, archivedPeerIds: Set<EnginePeer.Id>) -> Bool {
    if let chatList = controller as? ChatListControllerImpl, case .chatList(groupId: .archive) = chatList.location {
        return ArchiveLockSession.shared.isPasswordConfigured
    }
    if (objc_getAssociatedObject(controller, &archiveLockProtectedControllerKey) as? NSNumber)?.boolValue == true {
        return true
    }
    if archivedPeerIds.isEmpty {
        return false
    }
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

private func dismissPresentedArchiveControllers(from navigationController: UINavigationController, archivedPeerIds: Set<EnginePeer.Id>) {
    var toDismiss: [ViewController] = []
    let stackIdentities = Set(navigationController.viewControllers.map { ObjectIdentifier($0) })
    
    let enqueue: (UIViewController) -> Void = { controller in
        guard let controller = controller as? ViewController else {
            return
        }
        guard archiveLockShouldDismiss(controller, archivedPeerIds: archivedPeerIds) else {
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
        controller.dismiss(animated: false)
    }
}

/// Pop Archive chat-list controllers and any open chats / peer-info / gallery / story / overlay
/// audio surfaces whose peer currently lives in Archive. Also stops overlay media playback for
/// those peers. Safe to call multiple times; never animates (avoids races with swipe/context completions).
public func dismissOpenArchiveControllers(from navigationController: UINavigationController?, context: AccountContext? = nil) {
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
            dismissPresentedArchiveControllers(from: navigationController, archivedPeerIds: archivedPeerIds)
            
            let controllers = navigationController.viewControllers
            let filtered = controllers.filter { controller in
                return !archiveLockShouldDismiss(controller, archivedPeerIds: archivedPeerIds)
            }
            guard filtered.count != controllers.count else {
                return
            }
            // Prefer a single pop when only the top controller is leaving — cheaper and less
            // crash-prone than replacing the whole stack mid-transition.
            guard !filtered.isEmpty else {
                return
            }
            if controllers.count == filtered.count + 1,
               let topController = controllers.last,
               archiveLockShouldDismiss(topController, archivedPeerIds: archivedPeerIds) {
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
        peers.filter { !archiveSearchShouldHide(transaction: transaction, peerId: $0.id) }
    }
}

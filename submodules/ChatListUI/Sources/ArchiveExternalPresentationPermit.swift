import Foundation
import UIKit
import Display
import Postbox
import SwiftSignalKit
import TelegramCore
import TelegramUIPreferences
import AccountContext

private struct ExternalArchivePolicy: Equatable {
    let protected: Bool
    let revision: String?
    let covered: Bool
}

private func externalArchivePolicyForScope(settings: ChatArchiveSettings?, accountPeerId: EnginePeer.Id, peerId: EnginePeer.Id, inArchive: Bool, credentialDefinitelyAbsent: Bool) -> ExternalArchivePolicy? {
    guard let settings, settings.pendingCredentialRevision == nil else { return nil }
    let hasCredential = settings.isPasswordConfigured || settings.passwordVerifier != nil || settings.legacyLockPasswordHash != nil
    if !hasCredential && !credentialDefinitelyAbsent { return nil }
    let covered = settings.individuallyLockedPeers.contains(peerId)
        || (peerId == accountPeerId ? settings.locksSavedMessages : (settings.locksArchive && inArchive))
    return ExternalArchivePolicy(protected: covered && hasCredential, revision: settings.protectionPresentationRevision, covered: covered)
}

/// Strict, read-only policy; an absent preference plus a definitely absent
/// Keychain credential is not the same as a corrupt/unavailable preference.
private func externalArchivePolicy(context: AccountContext, peerId: EnginePeer.Id) -> Signal<ExternalArchivePolicy?, NoError> {
    let accountId = context.account.id.int64
    let accountPeerId = context.account.peerId
    return context.account.postbox.transaction { transaction -> ExternalArchivePolicy? in
        guard let state = transaction.getState() as? AuthorizedAccountState, state.peerId == accountPeerId else { return nil }
        let settings: ChatArchiveSettings
        if let entry = transaction.getPreferencesEntry(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings) {
            guard let decoded = entry.get(ChatArchiveSettings.self) else { return nil }
            settings = decoded
        } else {
            settings = .default
        }
        let hasCredential = settings.isPasswordConfigured || settings.passwordVerifier != nil || settings.legacyLockPasswordHash != nil
        let definitelyAbsent = !hasCredential && ArchivePasswordKeychain.definitelyAbsentForVisibleExport(peerId: accountPeerId)
        let inArchive = transaction.getPeerChatListIndex(peerId)?.0 == Namespaces.PeerGroup.archive
        return externalArchivePolicyForScope(settings: settings, accountPeerId: accountPeerId, peerId: peerId, inArchive: inArchive, credentialDefinitelyAbsent: definitelyAbsent)
    }
    |> deliverOnMainQueue
    |> timeout(5.0, queue: Queue.mainQueue(), alternate: .single(nil))
    |> mapToSignal { policy -> Signal<ExternalArchivePolicy?, NoError> in
        guard let policy else { return .single(nil) }
        // Read the live presentation barrier after returning to the main
        // queue. Pending/superseding credentials cannot authorize a stale
        // unprotected snapshot.
        return combineLatest(
            ArchiveProtectionPresentationFence.state(accountId: accountId, accountPeerId: accountPeerId),
            context.sharedContext.appLockContext.isPasscodeLocked,
            context.sharedContext.applicationBindings.applicationIsActive
        )
        |> take(1)
        |> deliverOnMainQueue
        |> map { state, passcodeLocked, active in
            guard !passcodeLocked, active, UIApplication.shared.applicationState == .active else { return nil }
            if let revision = state.revision, !state.committed || policy.revision != revision { return nil }
            return policy
        }
    }
    |> take(1)
}

/// A notification's route may not turn stale media or a delayed bot result
/// into a fresh authorization. It is scoped to one login, epoch, target,
/// exact visible root, request and the verified policy at the initial tap.
public final class ArchiveExternalPresentationPermit {
    private let accountId: Int64
    private let accountPeerId: EnginePeer.Id
    public let peerId: EnginePeer.Id
    private let generation: UInt64
    private let policy: ExternalArchivePolicy
    private weak var root: NavigationController?
    private let requestIsCurrent: () -> Bool

    fileprivate init(context: AccountContext, root: NavigationController, peerId: EnginePeer.Id, generation: UInt64, policy: ExternalArchivePolicy, requestIsCurrent: @escaping () -> Bool) {
        self.accountId = context.account.id.int64
        self.accountPeerId = context.account.peerId
        self.peerId = peerId
        self.generation = generation
        self.root = root
        self.policy = policy
        self.requestIsCurrent = requestIsCurrent
    }

    public func isCurrent(context: AccountContext) -> Bool {
        guard UIApplication.shared.applicationState == .active,
              let root = self.root, context.sharedContext.mainWindow?.viewController === root,
              context.account.id.int64 == self.accountId, context.account.peerId == self.accountPeerId,
              self.requestIsCurrent(),
              ArchiveLockSession.shared.authorizationGeneration(accountId: self.accountId, accountPeerId: self.accountPeerId) == self.generation else { return false }
        return !self.policy.protected || ArchiveLockSession.shared.isUnlocked(accountId: self.accountId, accountPeerId: self.accountPeerId)
    }

    /// Every deferred actual presentation obtains fresh local membership and
    /// policy; a now-protected formerly ordinary route is discarded, not
    /// silently treated as an already-authenticated operation.
    public func validationSignal(context: AccountContext) -> Signal<Bool, NoError> {
        guard self.isCurrent(context: context) else { return .single(false) }
        return externalArchivePolicy(context: context, peerId: self.peerId)
        |> map { [weak self] latest -> Bool in
            guard let self, self.isCurrent(context: context) else { return false }
            return latest == self.policy
        }
    }
}

public func authorizeArchiveExternalNotification(context: AccountContext, root: NavigationController, peerId: EnginePeer.Id, expectedGeneration: UInt64, requestIsCurrent: @escaping () -> Bool, present: @escaping (ViewController) -> Void, completion: @escaping (ArchiveExternalPresentationPermit?) -> Void) {
    let accountId = context.account.id.int64
    let accountPeerId = context.account.peerId
    func current() -> Bool {
        return context.sharedContext.mainWindow?.viewController === root && requestIsCurrent()
            && ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: accountPeerId) == expectedGeneration
    }
    guard current() else { completion(nil); return }
    let _ = externalArchivePolicy(context: context, peerId: peerId).startStandalone(next: { policy in
        guard current(), let policy else { completion(nil); return }
        func verify() {
            let permit = ArchiveExternalPresentationPermit(context: context, root: root, peerId: peerId, generation: expectedGeneration, policy: policy, requestIsCurrent: requestIsCurrent)
            let _ = permit.validationSignal(context: context).startStandalone(next: { allowed in
                completion(allowed && permit.isCurrent(context: context) ? permit : nil)
            })
        }
        if policy.protected {
            ensureArchivedPeerAccessible(context: context, peerId: peerId, expectedGeneration: expectedGeneration, present: { controller in
                if current() { present(controller) }
            }, completion: { result in
                guard current(), case .unlocked = result else { completion(nil); return }
                verify()
            })
        } else {
            verify()
        }
    })
}

import Foundation
import SwiftSignalKit
import TelegramCore
import Postbox

/// Durable, account-Postbox-scoped reservation. No plaintext or new
/// verifier is stored here: the fingerprint only identifies the prepared
/// Keychain verifier and permits exact interrupted-write reconciliation.
public struct ArchivePendingCredential: Codable, Equatable {
    public let revision: String
    public let verifierFingerprint: String
    public let previousVerifierFingerprint: String?
    public let previousKeychainAbsent: Bool
    public let initialEnrollment: Bool
    public let firstLockedPeerId: Int64?
    public let biometricsDomainState: Data?

    public init(revision: String, verifierFingerprint: String, previousVerifierFingerprint: String?, previousKeychainAbsent: Bool, initialEnrollment: Bool, firstLockedPeerId: Int64?, biometricsDomainState: Data?) {
        self.revision = revision
        self.verifierFingerprint = verifierFingerprint
        self.previousVerifierFingerprint = previousVerifierFingerprint
        self.previousKeychainAbsent = previousKeychainAbsent
        self.initialEnrollment = initialEnrollment
        self.firstLockedPeerId = firstLockedPeerId
        self.biometricsDomainState = biometricsDomainState
    }
}

/// Validate packed IDs before constructing PeerId (which asserts a 56-bit
/// positive cloud ID). Empty/unused namespaces are never protected peers.
private func archiveIsRepresentableProtectedPeer(_ packed: Int64) -> Bool {
    let bits = UInt64(bitPattern: packed)
    let namespace = (bits >> 32) & 7
    let idBits = bits & ~(UInt64(7) << 32)
    return namespace <= 3 && idBits != 0 && (namespace == 3 ? bits >> 35 == 0 : bits >> 59 == 0)
}

public struct ChatArchiveSettings: Equatable, Codable {
    public var isHiddenByDefault: Bool
    public var hiddenPsaPeerId: EnginePeer.Id?
    /// Retained until migration into Keychain succeeds.
    public var legacyLockPasswordHash: String?
    /// Per-account: allow Face ID/Touch ID as a convenience unlock alongside the password.
    /// Only meaningful while a password is set; forced back to `false` when the password is removed.
    public var useBiometrics: Bool
    /// Plain mirror of "does this account currently have an Archive password set" — kept in
    /// sync with the Keychain by ArchiveLockHelpers. Exists so processes that only have this
    /// account's Postbox (no Keychain access group shared with the main app, e.g. the
    /// Notification Service Extension) can still decide whether to redact a locked-archived
    /// peer's notifications, without needing the password hash itself.
    public var isPasswordConfigured: Bool
    /// Copy of the salted PBKDF2 verifier (never the password) kept next to the account's data. The Keychain item is
    /// bound to the app's signing identity, so a re-signed or re-installed sideload build can no longer read it; this copy
    /// lets the Keychain be restored instead of silently leaving the Archive unprotected or unopenable.
    public var passwordVerifier: String?
    /// Biometric enrollment (`LAContext.evaluatedPolicyDomainState`) at the time Face ID / Touch ID unlock was trusted.
    /// A different enrollment (a newly added face or finger) must not open the Archive.
    public var biometricsDomainState: Data?
    /// What the password locks. Both standard targets default to on for older settings.
    public var locksArchive: Bool
    public var locksSavedMessages: Bool
    public var individuallyLockedPeers: Set<EnginePeer.Id>
    /// Opaque presentation receipt, written in the same transaction as a new
    /// lock. Preserve across other settings writes; old archives decode nil.
    /// Never contains a credential, peer identifier or authentication decision.
    public var protectionPresentationRevision: String?
    public var pendingCredential: ArchivePendingCredential?
    /// All external readers treat non-nil as unresolved / deny all.
    public var pendingCredentialRevision: String? { self.pendingCredential?.revision }
    /// Preserve the intended first individual target even if the main app
    /// restarts before committing its verifier mirror.
    public var effectivePresentationLockedPeers: Set<EnginePeer.Id> {
        var result = self.individuallyLockedPeers
        if let id = self.pendingCredential?.firstLockedPeerId { result.insert(EnginePeer.Id(id)) }
        return result
    }

    public func locksPeer(_ peerId: EnginePeer.Id) -> Bool {
        return (self.isPasswordConfigured || self.pendingCredentialRevision != nil) && self.effectivePresentationLockedPeers.contains(peerId)
    }

    /// Whether the Archive folder and its chats are locked: a password is set and it covers them.
    public var isArchiveLocked: Bool {
        return self.pendingCredentialRevision != nil || (self.isPasswordConfigured && self.locksArchive)
    }

    /// Whether Saved Messages is locked: a password is set and it covers it.
    public var isSavedMessagesLocked: Bool {
        return self.pendingCredentialRevision != nil || (self.isPasswordConfigured && self.locksSavedMessages)
    }

    public static var `default`: ChatArchiveSettings {
        return ChatArchiveSettings(isHiddenByDefault: false, hiddenPsaPeerId: nil, legacyLockPasswordHash: nil, useBiometrics: false, isPasswordConfigured: false)
    }

    public init(isHiddenByDefault: Bool, hiddenPsaPeerId: EnginePeer.Id?, legacyLockPasswordHash: String? = nil, useBiometrics: Bool = false, isPasswordConfigured: Bool = false, passwordVerifier: String? = nil, biometricsDomainState: Data? = nil, locksArchive: Bool = true, locksSavedMessages: Bool = true, individuallyLockedPeers: Set<EnginePeer.Id> = [], protectionPresentationRevision: String? = nil, pendingCredential: ArchivePendingCredential? = nil) {
        self.isHiddenByDefault = isHiddenByDefault
        self.hiddenPsaPeerId = hiddenPsaPeerId
        self.legacyLockPasswordHash = legacyLockPasswordHash
        self.useBiometrics = useBiometrics
        self.isPasswordConfigured = isPasswordConfigured
        self.passwordVerifier = passwordVerifier
        self.biometricsDomainState = biometricsDomainState
        self.individuallyLockedPeers = individuallyLockedPeers
        self.protectionPresentationRevision = protectionPresentationRevision
        self.pendingCredential = pendingCredential
        self.locksArchive = locksArchive
        self.locksSavedMessages = locksSavedMessages
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: StringCodingKey.self)

        self.isHiddenByDefault = (try container.decode(Int32.self, forKey: "isHiddenByDefault")) != 0
        self.hiddenPsaPeerId = (try container.decodeIfPresent(Int64.self, forKey: "hiddenPsaPeerId")).flatMap(EnginePeer.Id.init)
        if let hash = try container.decodeIfPresent(String.self, forKey: "lockPasswordHash"), !hash.isEmpty {
            self.legacyLockPasswordHash = hash
        } else if let legacy = try container.decodeIfPresent(String.self, forKey: "lockPassword"), !legacy.isEmpty {
            self.legacyLockPasswordHash = archivePasswordHash(legacy)
        } else {
            self.legacyLockPasswordHash = nil
        }
        self.useBiometrics = ((try container.decodeIfPresent(Int32.self, forKey: "useBiometrics")) ?? 0) != 0
        self.isPasswordConfigured = ((try container.decodeIfPresent(Int32.self, forKey: "isPasswordConfigured")) ?? 0) != 0
        if let verifier = try container.decodeIfPresent(String.self, forKey: "passwordVerifier"), !verifier.isEmpty {
            self.passwordVerifier = verifier
        } else {
            self.passwordVerifier = nil
        }
        self.biometricsDomainState = try container.decodeIfPresent(Data.self, forKey: "biometricsDomainState")
        // Absent in settings written before the choice existed: both, as the lock behaved then.
        let locksSavedMessages = ((try container.decodeIfPresent(Int32.self, forKey: "locksSavedMessages")) ?? 1) != 0
        let locksArchive = ((try container.decodeIfPresent(Int32.self, forKey: "locksArchive")) ?? 1) != 0
        self.locksSavedMessages = locksSavedMessages
        let rawProtectedPeers = try container.decodeIfPresent([Int64].self, forKey: "individuallyLockedPeers") ?? []
        guard rawProtectedPeers.allSatisfy(archiveIsRepresentableProtectedPeer) else {
            throw DecodingError.dataCorruptedError(forKey: "individuallyLockedPeers", in: container, debugDescription: "Invalid protected peer id")
        }
        self.individuallyLockedPeers = Set(rawProtectedPeers.map(EnginePeer.Id.init))
        self.locksArchive = locksArchive
        self.protectionPresentationRevision = try container.decodeIfPresent(String.self, forKey: "protectionPresentationRevision")
        self.pendingCredential = try container.decodeIfPresent(ArchivePendingCredential.self, forKey: "pendingCredential")
        if let pending = self.pendingCredential {
            func isFingerprint(_ value: String) -> Bool {
                return value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
            }

            guard UUID(uuidString: pending.revision) != nil, isFingerprint(pending.verifierFingerprint),
                  pending.previousVerifierFingerprint.map(isFingerprint) ?? true,
                  pending.firstLockedPeerId.map(archiveIsRepresentableProtectedPeer) ?? true,
                  pending.firstLockedPeerId == nil || pending.initialEnrollment,
                  !(pending.previousKeychainAbsent && pending.previousVerifierFingerprint != nil),
                  !pending.initialEnrollment || pending.previousKeychainAbsent else {
                throw DecodingError.dataCorruptedError(forKey: "pendingCredential", in: container, debugDescription: "Invalid pending credential marker")
            }
        }
        // Extensions must redact before the main app has migrated the legacy credential.
        self.isPasswordConfigured = self.isPasswordConfigured || self.legacyLockPasswordHash != nil || self.passwordVerifier != nil
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: StringCodingKey.self)

        try container.encode((self.isHiddenByDefault ? 1 : 0) as Int32, forKey: "isHiddenByDefault")
        if let hiddenPsaPeerId = self.hiddenPsaPeerId {
            try container.encode(hiddenPsaPeerId.toInt64(), forKey: "hiddenPsaPeerId")
        } else {
            try container.encodeNil(forKey: "hiddenPsaPeerId")
        }
        // Only clearingLegacyPasswordHash after successful migration may remove this copy.
        try container.encodeIfPresent(self.legacyLockPasswordHash, forKey: "lockPasswordHash")
        try container.encodeNil(forKey: "lockPassword")
        try container.encode((self.useBiometrics ? 1 : 0) as Int32, forKey: "useBiometrics")
        try container.encode((self.isPasswordConfigured ? 1 : 0) as Int32, forKey: "isPasswordConfigured")
        try container.encodeIfPresent(self.passwordVerifier, forKey: "passwordVerifier")
        try container.encodeIfPresent(self.biometricsDomainState, forKey: "biometricsDomainState")
        try container.encode((self.locksArchive ? 1 : 0) as Int32, forKey: "locksArchive")
        try container.encode((self.locksSavedMessages ? 1 : 0) as Int32, forKey: "locksSavedMessages")
        try container.encode(self.individuallyLockedPeers.map { $0.toInt64() }.sorted(), forKey: "individuallyLockedPeers")
        try container.encodeIfPresent(self.protectionPresentationRevision, forKey: "protectionPresentationRevision")
        try container.encodeIfPresent(self.pendingCredential, forKey: "pendingCredential")
    }

    public func clearingLegacyPasswordHash() -> ChatArchiveSettings {
        return ChatArchiveSettings(isHiddenByDefault: self.isHiddenByDefault, hiddenPsaPeerId: self.hiddenPsaPeerId, legacyLockPasswordHash: nil, useBiometrics: self.useBiometrics, isPasswordConfigured: self.isPasswordConfigured, passwordVerifier: self.passwordVerifier, biometricsDomainState: self.biometricsDomainState, locksArchive: self.locksArchive, locksSavedMessages: self.locksSavedMessages, individuallyLockedPeers: self.individuallyLockedPeers, protectionPresentationRevision: self.protectionPresentationRevision, pendingCredential: self.pendingCredential)
    }

    public func withUpdatedUseBiometrics(_ useBiometrics: Bool) -> ChatArchiveSettings {
        return ChatArchiveSettings(isHiddenByDefault: self.isHiddenByDefault, hiddenPsaPeerId: self.hiddenPsaPeerId, legacyLockPasswordHash: self.legacyLockPasswordHash, useBiometrics: useBiometrics, isPasswordConfigured: self.isPasswordConfigured, passwordVerifier: self.passwordVerifier, biometricsDomainState: self.biometricsDomainState, locksArchive: self.locksArchive, locksSavedMessages: self.locksSavedMessages, individuallyLockedPeers: self.individuallyLockedPeers, protectionPresentationRevision: self.protectionPresentationRevision, pendingCredential: self.pendingCredential)
    }

    public func withUpdatedIsPasswordConfigured(_ isPasswordConfigured: Bool) -> ChatArchiveSettings {
        return ChatArchiveSettings(isHiddenByDefault: self.isHiddenByDefault, hiddenPsaPeerId: self.hiddenPsaPeerId, legacyLockPasswordHash: self.legacyLockPasswordHash, useBiometrics: isPasswordConfigured ? self.useBiometrics : false, isPasswordConfigured: isPasswordConfigured, passwordVerifier: isPasswordConfigured ? self.passwordVerifier : nil, biometricsDomainState: isPasswordConfigured ? self.biometricsDomainState : nil, locksArchive: self.locksArchive, locksSavedMessages: self.locksSavedMessages, individuallyLockedPeers: isPasswordConfigured ? self.individuallyLockedPeers : [], protectionPresentationRevision: self.protectionPresentationRevision, pendingCredential: self.pendingCredential)
    }

    /// Change what the password locks. At least one stays locked: asking for neither keeps the Archive.
    public func withUpdatedLockTargets(archive: Bool, savedMessages: Bool) -> ChatArchiveSettings {
        var result = self
        result.locksSavedMessages = savedMessages
        result.locksArchive = archive || (!savedMessages && result.individuallyLockedPeers.isEmpty)
        return result
    }

    public func withUpdatedIndividualLock(_ peerId: EnginePeer.Id, locked: Bool) -> ChatArchiveSettings {
        var result = self
        if locked {
            result.individuallyLockedPeers.insert(peerId)
        } else {
            result.individuallyLockedPeers.remove(peerId)
        }
        return result
    }

    public func withUpdatedBiometricsDomainState(_ biometricsDomainState: Data?) -> ChatArchiveSettings {
        var result = self
        result.biometricsDomainState = biometricsDomainState
        return result
    }

    public func withUpdatedPasswordVerifier(_ passwordVerifier: String?) -> ChatArchiveSettings {
        return ChatArchiveSettings(isHiddenByDefault: self.isHiddenByDefault, hiddenPsaPeerId: self.hiddenPsaPeerId, legacyLockPasswordHash: self.legacyLockPasswordHash, useBiometrics: self.useBiometrics, isPasswordConfigured: self.isPasswordConfigured || passwordVerifier != nil, passwordVerifier: passwordVerifier, biometricsDomainState: self.biometricsDomainState, locksArchive: self.locksArchive, locksSavedMessages: self.locksSavedMessages, individuallyLockedPeers: self.individuallyLockedPeers, protectionPresentationRevision: self.protectionPresentationRevision, pendingCredential: self.pendingCredential)
    }
}

/// A one-shot, account-scoped presentation barrier for a newly configured
/// lock. Publishing is synchronous on the main queue: existing lists stop
/// exposing their old rendered previews before UIKit can dismiss the alert.
/// Each list independently accepts only its own actual committed receipt, not
/// a timer or a newer account's authorization. Keep the latest revision for a
/// retained page that wasn't on screen during the commit.
public enum ArchiveProtectionPresentationFence {
    fileprivate struct Entry: Equatable {
        let peerId: EnginePeer.Id
        let revision: String
        var durable: Bool
        var committed: Bool
    }

    public struct Ticket {
        fileprivate let accountId: Int64
        fileprivate let entry: Entry
        fileprivate let previous: Entry?
        fileprivate let generation: UInt64
        fileprivate let requiresLocked: Bool
        public var revision: String { self.entry.revision }
    }

    // Both begin and rollback, and list subscription creation, run on main.
    // ValuePromise delivers observers synchronously on the publishing queue.
    private static var entries: [Int64: Entry] = [:]
    private static let revisions = ValuePromise<[Int64: Entry]>([:], ignoreRepeated: true)

    public struct State: Equatable {
        public let revision: String?
        public let durable: Bool
        public let committed: Bool

        public func presentedRevision(stored: String?) -> String? {
            guard let revision = self.revision else { return stored }
            return self.committed && stored == revision ? stored : nil
        }
    }

    /// Synchronous main-thread credential proof admission; a new write
    /// reserves a new receipt before reaching Keychain or persisted policy.
    public static func currentState(accountId: Int64, accountPeerId: EnginePeer.Id) -> State? {
        guard Thread.isMainThread else { return nil }
        guard let entry = self.entries[accountId], entry.peerId == accountPeerId else {
            return State(revision: nil, durable: false, committed: false)
        }
        return State(revision: entry.revision, durable: entry.durable, committed: entry.committed)
    }

    public static func state(accountId: Int64, accountPeerId: EnginePeer.Id) -> Signal<State, NoError> {
        return self.revisions.get()
        |> map { entries -> State in
            guard let entry = entries[accountId], entry.peerId == accountPeerId else { return State(revision: nil, durable: false, committed: false) }
            return State(revision: entry.revision, durable: entry.durable, committed: entry.committed)
        }
        |> distinctUntilChanged
    }

    public static func requiredRevision(accountId: Int64, accountPeerId: EnginePeer.Id) -> Signal<String?, NoError> {
        return self.state(accountId: accountId, accountPeerId: accountPeerId)
        |> map { $0.revision }
        |> distinctUntilChanged
    }

    public static func begin(accountId: Int64, accountPeerId: EnginePeer.Id, generation: UInt64, requiresLocked: Bool = true) -> Ticket? {
        guard Thread.isMainThread, ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: accountPeerId) == generation else { return nil }
        SharePresentationBoundary.invalidate()
        let entry = Entry(peerId: accountPeerId, revision: UUID().uuidString, durable: false, committed: false)
        let ticket = Ticket(accountId: accountId, entry: entry, previous: self.entries[accountId], generation: generation, requiresLocked: requiresLocked)
        self.entries[accountId] = entry
        self.revisions.set(self.entries)
        return ticket
    }

    /// A transaction can become durable after account A→B→A or while
    /// its old authorization is still open. Record that fact, but do NOT
    /// relock a new epoch or release an unlocked render receipt.
    @discardableResult
    public static func markDurablyCommitted(_ ticket: Ticket) -> Bool {
        guard Thread.isMainThread, self.entries[ticket.accountId] == ticket.entry else { return false }
        let session = ArchiveLockSession.shared
        SharePresentationBoundary.invalidate()
        var entry = ticket.entry
        entry.durable = true
        let exactEpoch = session.authorizationGeneration(accountId: ticket.accountId, accountPeerId: ticket.entry.peerId) == ticket.generation
        let locked = !session.isUnlocked(accountId: ticket.accountId, accountPeerId: ticket.entry.peerId)
            && !session.isExplicitlyRevealed(accountId: ticket.accountId, accountPeerId: ticket.entry.peerId)
        entry.committed = exactEpoch && (!ticket.requiresLocked || locked)
        self.entries[ticket.accountId] = entry
        self.revisions.set(self.entries)
        return entry.committed
    }

    /// Only a current authorized root may call this AFTER reading the exact
    /// durable receipt from its own strictly decoded Postbox. It does not
    /// grant authorization or change any session generation.
    @discardableResult
    public static func revalidateDurableLockedReceipt(accountId: Int64, accountPeerId: EnginePeer.Id, generation: UInt64, storedRevision: String) -> Bool {
        guard Thread.isMainThread, var entry = self.entries[accountId], entry.peerId == accountPeerId, entry.revision == storedRevision, entry.durable, !entry.committed,
              ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: accountPeerId) == generation,
              !ArchiveLockSession.shared.isUnlocked(accountId: accountId, accountPeerId: accountPeerId),
              !ArchiveLockSession.shared.isExplicitlyRevealed(accountId: accountId, accountPeerId: accountPeerId) else { return false }
        entry.committed = true
        self.entries[accountId] = entry
        self.revisions.set(self.entries)
        return true
    }

    /// A reattached root reconciled an exact durable credential reservation
    /// whose original transaction was abandoned or superseded. Do not leave
    /// an earlier process-local list mask unrecoverable after the CAS wins.
    @discardableResult
    public static func recordRecoveredDurableLockedReceipt(accountId: Int64, accountPeerId: EnginePeer.Id, generation: UInt64, storedRevision: String) -> Bool {
        guard Thread.isMainThread, var entry = self.entries[accountId], entry.peerId == accountPeerId,
              entry.revision == storedRevision,
              ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: accountPeerId) == generation,
              !ArchiveLockSession.shared.isUnlocked(accountId: accountId, accountPeerId: accountPeerId),
              !ArchiveLockSession.shared.isExplicitlyRevealed(accountId: accountId, accountPeerId: accountPeerId) else { return false }
        entry.durable = true
        entry.committed = true
        self.entries[accountId] = entry
        self.revisions.set(self.entries)
        return true
    }

    /// Main-queue final commit-cover check. Each renderer still owns its
    /// own synchronous mask until this exact revision is ACTUALLY replaced.
    public static func isRenderableLockedReceipt(accountId: Int64, accountPeerId: EnginePeer.Id, generation: UInt64, revision: String) -> Bool {
        guard Thread.isMainThread, let entry = self.entries[accountId], entry.peerId == accountPeerId, entry.revision == revision, entry.durable, entry.committed,
              ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: accountPeerId) == generation,
              !ArchiveLockSession.shared.isUnlocked(accountId: accountId, accountPeerId: accountPeerId),
              !ArchiveLockSession.shared.isExplicitlyRevealed(accountId: accountId, accountPeerId: accountPeerId) else { return false }
        return true
    }

    /// Only a failed credential write can roll back this exact fence. Never
    /// roll back a successful write on account switch, background or timeout.
    public static func rollbackFailedWrite(_ ticket: Ticket) {
        guard Thread.isMainThread, self.entries[ticket.accountId] == ticket.entry else { return }
        self.entries[ticket.accountId] = ticket.previous
        self.revisions.set(self.entries)
    }
}

/// How the secret Archive folder is presented in the main chat list.
/// `collapsing` keeps the row for one official spring hide (0.4s), then `omitted`.
public enum ArchiveFolderPresentation: Equatable {
    case omitted
    case expanded
    case collapsing
}

/// In-memory session state for the secret Archive:
/// - `isRevealed`: folder row visible (10 taps on Settings).
/// - `isUnlocked`: password accepted for this process.
/// Both clear on background / Lock Now / after unarchiving a chat / when leaving the Archive
/// folder back to the main chat list. The session does **not** stay open after that leave: an
/// attacker who finds the phone still in the foreground must pass the password again.
///
/// Revealing the folder (Settings × 10) must not leak contents. While a password is set and the
/// session is still locked, the Archive row is title-only — no peer names, last-message preview,
/// unread counts, or stories.
///
/// Both gates only exist to protect a password that is actually set. An account with no Archive
/// password has a stock Telegram Archive — always in the chat list, opened without a prompt — so
/// every gate here reads through `passwordConfigured` rather than the raw flag.
public final class ArchiveLockSession {
    public static let shared = ArchiveLockSession()
    
    /// Match ChatListItem's official archive hide spring (`duration: 0.4`).
    private static let collapseAnimationDuration: Double = 0.4
    
    private let lock = NSLock()
    private var unlocked = false
    private var revealed = false
    /// Whether the currently bound account has an Archive password. Pushed in by
    /// `bindPasswordProtection`; false until the first push, which is the fail-closed direction
    /// (the folder stays omitted) rather than the leaky one.
    private var passwordConfigured = false
    /// False until the bound account's stored password state has actually been read once. The
    /// first value is the account's existing state, not a change the user just made, so it must
    /// not play the hide animation — a protected account has to start out omitted, not collapse
    /// into omitted while the chat list is still appearing.
    private var passwordStateResolved = false
    private var passwordBindingAccountId: Int64?
    /// The bound account's peer id, for checks that only know the account from its Postbox (`archiveSearchShouldHide`).
    private var passwordBindingAccountPeerId: EnginePeer.Id?
    private var passwordDisposable: Disposable?
    private var muteSweepAccountIds = Set<Int64>()
    private var keepArchivedAlignAccountIds = Set<Int64>()
    private var backgroundDisposable: Disposable?
    private var lockedPeerIdsBindingAccountId: Int64?
    private var lockedPeerIdsDisposable: Disposable?
    private var lockedPeerIds = Set<EnginePeer.Id>()
    /// Whether the bound account's password covers Saved Messages. True until the first value (fail closed: its row in
    /// Settings stays hidden rather than flashing in).
    private var savedMessagesLocked = true
    private var savedMessagesBindingAccountId: Int64?
    private var savedMessagesDisposable: Disposable?
    private let savedMessagesListedPromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    private var lockedPeerIdsResolved = false
    /// App-switcher cover / foreground cleanup. Looked up at fire time so they can be
    /// registered after `bindBackgroundRelock` (first-wins) has already claimed the slot.
    private var willRelockHandlerValue: (() -> Void)?
    private var didBecomeActiveHandlerValue: (() -> Void)?
    /// >0 while Archive biometric unlock is in progress. Face ID/Touch ID resigns active and
    /// would otherwise `relock()` mid-prompt (clear reveal + schedule dismiss of the folder
    /// we are about to open).
    private var suppressBackgroundRelockCount: Int = 0
    private var collapseGeneration: Int = 0
    private var authorizationGenerationValue: UInt64 = 0
    // Legacy password AutoFill temporarily resigns active in the foreground.
    // It may resume in the same login only; a real background, explicit
    // relock or any account rebind invalidates its prompt even on A→B→A.
    private var legacyPromptGenerationValue: UInt64 = 0
    private let authorizationGenerationPromise = ValuePromise<UInt64>(0, ignoreRepeated: true)
    private let relockedPipe = ValuePipe<Void>()
    private let revealedPromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    private let unlockedPromise = ValuePromise<Bool>(false, ignoreRepeated: true)
    private let folderPresentationPromise = ValuePromise<ArchiveFolderPresentation>(.omitted, ignoreRepeated: true)
    
    private init() {}

    /// Invalidates outstanding password/biometric prompts on relock or account change.
    public var authorizationGeneration: UInt64 {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.authorizationGenerationValue
    }
    
    /// Emits even if an already-locked session changes account or is relocked.
    public var authorizationGenerationSignal: Signal<UInt64, NoError> {
        return self.authorizationGenerationPromise.get()
    }

    public var isUnlocked: Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.unlocked
    }

    /// Whether this account's Archive is open right now. False for every account but the bound one: an unlock belongs
    /// to the account it was entered on.
    public func isUnlocked(accountPeerId: EnginePeer.Id) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.unlocked && self.passwordBindingAccountPeerId == accountPeerId
    }
    
    /// A retained list page belongs to a specific login record, even if the peer later logs in again.
    public func isUnlocked(accountId: Int64, accountPeerId: EnginePeer.Id) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.unlocked && self.passwordBindingAccountId == accountId && self.passwordBindingAccountPeerId == accountPeerId
    }

    /// A deferred UI action may proceed only for the exact live login and still-current
    /// generation. A retained page must never rebind the global session for itself.
    public func authorizationGeneration(accountId: Int64, accountPeerId: EnginePeer.Id) -> UInt64? {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard self.passwordBindingAccountId == accountId, self.passwordBindingAccountPeerId == accountPeerId else {
            return nil
        }
        return self.authorizationGenerationValue
    }

    /// Legacy-only prompt generation: tolerates a temporary foreground
    /// resign-active but never grants authority after changing account.
    public func legacyPromptGeneration(accountId: Int64, accountPeerId: EnginePeer.Id) -> UInt64? {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard self.passwordBindingAccountId == accountId, self.passwordBindingAccountPeerId == accountPeerId else { return nil }
        return self.legacyPromptGenerationValue
    }

    @discardableResult
    public func unlockAfterLegacyPrompt(accountId: Int64, accountPeerId: EnginePeer.Id, generation: UInt64) -> Bool {
        self.lock.lock()
        guard self.passwordBindingAccountId == accountId, self.passwordBindingAccountPeerId == accountPeerId,
              self.legacyPromptGenerationValue == generation else {
            self.lock.unlock()
            return false
        }
        self.unlocked = true
        self.lock.unlock()
        self.unlockedPromise.set(true)
        return true
    }

    /// Atomically accept authentication for a deferred, account-scoped UI action.
    /// Call on the main queue with the other session mutations.
    @discardableResult
    public func unlock(accountId: Int64, accountPeerId: EnginePeer.Id, generation: UInt64) -> Bool {
        self.lock.lock()
        guard self.passwordBindingAccountId == accountId, self.passwordBindingAccountPeerId == accountPeerId, self.authorizationGenerationValue == generation else {
            self.lock.unlock()
            return false
        }
        self.unlocked = true
        self.lock.unlock()
        self.unlockedPromise.set(true)
        return true
    }

    /// A protected folder's actual reveal, never an earlier account's
    /// replayed presentation signal. V2 hides immediately when it is revoked.
    public func isExplicitlyRevealed(accountId: Int64, accountPeerId: EnginePeer.Id) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.revealed && self.passwordBindingAccountId == accountId && self.passwordBindingAccountPeerId == accountPeerId
    }

    /// Whether the session is bound to this account. A correct password entered while a relock happened in between
    /// (Control Center, the password field's Face ID AutoFill, a banner) still belongs to this account.
    public func isBound(accountPeerId: EnginePeer.Id) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.passwordBindingAccountPeerId == accountPeerId
    }
    
    /// Whether the Archive folder may appear in the main chat list. With no password there is
    /// nothing to hide, so the folder is always available and the 10-tap gesture is a no-op.
    public var isRevealed: Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return !self.passwordConfigured || self.revealed
    }
    
    /// Whether the bound account's password covers Saved Messages.
    public var isSavedMessagesLocked: Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.savedMessagesLocked
    }

    /// Whether Saved Messages is listed in Settings: it is not locked, or Settings × 10 revealed it (opening it still asks
    /// for the password).
    public var isSavedMessagesListed: Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return !self.savedMessagesLocked || self.revealed
    }

    public var savedMessagesListedSignal: Signal<Bool, NoError> {
        return self.savedMessagesListedPromise.get()
    }

    private func updateSavedMessagesListed() {
        self.savedMessagesListedPromise.set(self.isSavedMessagesListed)
    }

    /// Whether the currently bound account's Archive folder is locked (`isPasswordConfigured` is true only when the
    /// password covers the Archive: `bindPasswordProtection` is fed `archiveFolderLockSignal`).
    public var isPasswordConfigured: Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.passwordConfigured
    }
    
    /// Folder row may be visible (Settings × 10) while still locked; the row must then be
    /// title-only so last-message / peers / unread / stories cannot leak before the password.
    public var hidesFolderRowContents: Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.passwordConfigured && !self.unlocked
    }
    
    /// Whether the lock is in force at all. `unlocked` is the belt to `passwordConfigured`'s braces:
    /// it can only be set by a password flow, and it is cleared when the password is removed, so it
    /// still reads true in the brief window after launch before the stored password state arrives.
    public var isLockActive: Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.passwordConfigured || self.unlocked || (self.lockedPeerIdsBindingAccountId == self.passwordBindingAccountId && !self.lockedPeerIds.isEmpty)
    }
    
    /// Fires whenever the session is re-locked (Lock Now / background / unarchive / leaving Archive).
    public var relockedSignal: Signal<Void, NoError> {
        return self.relockedPipe.signal()
    }
    
    /// Current reveal flag (updates when Settings 10-tap reveals or when relocked).
    public var revealedSignal: Signal<Bool, NoError> {
        return self.revealedPromise.get()
    }
    
    /// Current unlock flag. Drives the main chat-list Archive row so it stays title-only
    /// until the password is accepted, then can show previews again.
    public var unlockedSignal: Signal<Bool, NoError> {
        return self.unlockedPromise.get()
    }
    
    /// List presentation including the transient `collapsing` auto-close phase.
    public var folderPresentationSignal: Signal<ArchiveFolderPresentation, NoError> {
        return self.folderPresentationPromise.get()
    }
    
    public func unlock() {
        self.lock.lock()
        self.unlocked = true
        self.lock.unlock()
        self.unlockedPromise.set(true)
    }
    
    /// Show the Archive folder (Settings tab × 10). Does not skip the password.
    public func reveal() {
        var changed = false
        self.lock.lock()
        self.collapseGeneration &+= 1
        if !self.revealed {
            self.revealed = true
            changed = true
        }
        self.lock.unlock()
        if changed {
            self.revealedPromise.set(true)
            self.folderPresentationPromise.set(.expanded)
        } else {
            // Cancel a mid-collapse omit if Settings is tapped again.
            self.folderPresentationPromise.set(.expanded)
        }
        self.updateSavedMessagesListed()
    }
    
    public func relock(keepLegacyForegroundPrompt: Bool = false) {
        // With no password there is no lock to re-apply, and re-locking has side effects the
        // stock Archive must not get: it pops an open Archive screen and hides the folder row. A Settings × 10 reveal of
        // a locked Saved Messages alone (the Archive itself not locked) is still taken back.
        self.lock.lock()
        let revealedOnly = self.revealed
        self.lock.unlock()
        guard self.isLockActive || revealedOnly else {
            // No stock Archive visibility/pop side effects, but a new-password
            // confirmation or an unresolved individual lock can still be pending.
            // Invalidate deferred authentication even before the first stored
            // protection update reaches the live peer cache.
            self.lock.lock()
            self.authorizationGenerationValue &+= 1
            if !keepLegacyForegroundPrompt { self.legacyPromptGenerationValue &+= 1 }
            let generation = self.authorizationGenerationValue
            self.suppressBackgroundRelockCount = 0
            self.lock.unlock()
            self.authorizationGenerationPromise.set(generation)
            return
        }
        var shouldNotifyRelock = false
        var shouldNotifyReveal = false
        var collapseGeneration = 0
        self.lock.lock()
        self.authorizationGenerationValue &+= 1
        if !keepLegacyForegroundPrompt { self.legacyPromptGenerationValue &+= 1 }
        let authorizationGeneration = self.authorizationGenerationValue
        self.suppressBackgroundRelockCount = 0
        if self.unlocked {
            self.unlocked = false
            shouldNotifyRelock = true
        }
        if self.revealed {
            self.revealed = false
            shouldNotifyReveal = true
            self.collapseGeneration &+= 1
            collapseGeneration = self.collapseGeneration
        }
        self.lock.unlock()
        self.authorizationGenerationPromise.set(authorizationGeneration)
        if shouldNotifyReveal {
            self.revealedPromise.set(false)
            self.beginFolderCollapse(generation: collapseGeneration)
        }
        if shouldNotifyRelock {
            self.unlockedPromise.set(false)
        }
        if shouldNotifyRelock || shouldNotifyReveal {
            self.relockedPipe.putNext(Void())
        }
        self.updateSavedMessagesListed()
    }
    
    /// Keep the folder row briefly so ChatList can play the official spring collapse, then omit it
    /// so pull-to-reveal stays unavailable while locked. Must be called without holding `lock`;
    /// `generation` is the value `collapseGeneration` was bumped to by the caller, so a reveal that
    /// lands mid-collapse cancels the trailing omit instead of racing it.
    private func beginFolderCollapse(generation: Int) {
        self.folderPresentationPromise.set(.collapsing)
        Queue.mainQueue().after(ArchiveLockSession.collapseAnimationDuration, { [weak self] in
            guard let self else {
                return
            }
            self.lock.lock()
            let stillCurrent = self.collapseGeneration == generation && !self.revealed
            self.lock.unlock()
            if stillCurrent {
                self.folderPresentationPromise.set(.omitted)
            }
        })
    }
    
    /// Tracks whether the bound account has an Archive password.
    ///
    /// `accountId` is the account *record* id rather than the peer id: logging out and back into
    /// the same account produces a new record against a new postbox, and keying on the peer id
    /// would keep the subscription to the discarded one and freeze the flag at its last value.
    ///
    /// The flag gates every lock behaviour, so it must never be left describing a previous
    /// account: binding for a different account replaces the existing subscription rather than
    /// adding to it, and a late value from the superseded one is dropped by the id check in
    /// `updatePasswordConfigured`.
    public func bindPasswordProtection(accountId: Int64, accountPeerId: EnginePeer.Id? = nil, isPasswordConfigured: Signal<Bool, NoError>) {
        self.lock.lock()
        if self.passwordBindingAccountId == accountId {
            self.lock.unlock()
            return
        }
        self.passwordBindingAccountPeerId = accountPeerId
        let previousDisposable = self.passwordDisposable
        // Claim the slot with a placeholder before subscribing, so a second caller for this same
        // account takes the early return above instead of starting a duplicate subscription.
        self.passwordBindingAccountId = accountId
        self.passwordDisposable = EmptyDisposable
        self.passwordStateResolved = false
        self.authorizationGenerationValue &+= 1
        self.legacyPromptGenerationValue &+= 1
        // The Saved Messages subscription is attached shortly after this
        // binding; the previous account's visible row must not flash meanwhile.
        self.savedMessagesLocked = true
        let authorizationGeneration = self.authorizationGenerationValue
        self.suppressBackgroundRelockCount = 0
        // A session authenticated for another account must never authorize this one.
        self.passwordConfigured = true
        self.unlocked = false
        self.revealed = false
        self.collapseGeneration &+= 1
        self.lock.unlock()
        self.authorizationGenerationPromise.set(authorizationGeneration)
        self.unlockedPromise.set(false)
        self.revealedPromise.set(false)
        self.folderPresentationPromise.set(.omitted)
        self.updateSavedMessagesListed()
        previousDisposable?.dispose()
        
        let disposable = (isPasswordConfigured
        |> distinctUntilChanged
        |> deliverOnMainQueue).startStrict(next: { [weak self] value in
            self?.updatePasswordConfigured(value, accountId: accountId)
        })
        
        var isObsolete = false
        self.lock.lock()
        if self.passwordBindingAccountId == accountId {
            self.passwordDisposable = disposable
        } else {
            isObsolete = true
        }
        self.lock.unlock()
        if isObsolete {
            disposable.dispose()
        }
    }
    
    private func updatePasswordConfigured(_ value: Bool, accountId: Int64) {
        var collapseGeneration = 0
        var shouldCollapseFolder = false
        var shouldClearUnlocked = false
        self.lock.lock()
        guard self.passwordBindingAccountId == accountId else {
            self.lock.unlock()
            return
        }
        let wasResolved = self.passwordStateResolved
        self.passwordStateResolved = true
        let didChange = self.passwordConfigured != value
        self.passwordConfigured = value
        if didChange, !value {
            // The password is gone, so nothing is unlocked any more. Leaving the flag set would
            // keep `isLockActive` true and re-lock a now-stock Archive on the next background.
            self.unlocked = false
            shouldClearUnlocked = true
        }
        if didChange, value {
            // The folder was on screen unconditionally while the account was unprotected, and any
            // reveal earned back then belongs to that unprotected state — drop it so the freshly
            // protected Archive starts hidden behind the 10-tap gesture again.
            self.revealed = false
            self.collapseGeneration &+= 1
            collapseGeneration = self.collapseGeneration
            // Only a password the user just set hides a folder that was visible a moment ago. The
            // first read of an already-protected account has nothing to hide, and animating there
            // would flash the row on screen at launch.
            shouldCollapseFolder = wasResolved
        }
        let effectiveRevealed = !value || self.revealed
        self.lock.unlock()
        // `unlocked` is deliberately left alone when a password is *set*: `setArchivePassword`
        // unlocks the session as part of the same flow, and this push lands after it.
        self.revealedPromise.set(effectiveRevealed)
        self.updateSavedMessagesListed()
        if shouldClearUnlocked {
            self.unlockedPromise.set(false)
        }
        if shouldCollapseFolder {
            self.beginFolderCollapse(generation: collapseGeneration)
        }
    }
    
    /// Returns true the first time per account in this process; used to mute existing archived chats once.
    public func claimMuteSweep(accountPeerId: EnginePeer.Id) -> Bool {
        let id = accountPeerId.toInt64()
        self.lock.lock()
        defer { self.lock.unlock() }
        if self.muteSweepAccountIds.contains(id) {
            return false
        }
        self.muteSweepAccountIds.insert(id)
        return true
    }
    
    /// Returns true the first time per account in this process; used to align keepArchivedUnmuted with force-mute.
    public func claimKeepArchivedAlign(accountPeerId: EnginePeer.Id) -> Bool {
        let id = accountPeerId.toInt64()
        self.lock.lock()
        defer { self.lock.unlock() }
        if self.keepArchivedAlignAccountIds.contains(id) {
            return false
        }
        self.keepArchivedAlignAccountIds.insert(id)
        return true
    }
    
    public func beginSuppressBackgroundRelock(accountId: Int64, accountPeerId: EnginePeer.Id, generation: UInt64) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard self.passwordBindingAccountId == accountId, self.passwordBindingAccountPeerId == accountPeerId, self.authorizationGenerationValue == generation else {
            return false
        }
        self.suppressBackgroundRelockCount += 1
        return true
    }

    public func endSuppressBackgroundRelock(accountId: Int64, accountPeerId: EnginePeer.Id, generation: UInt64) {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard self.passwordBindingAccountId == accountId, self.passwordBindingAccountPeerId == accountPeerId, self.authorizationGenerationValue == generation else {
            return
        }
        self.suppressBackgroundRelockCount = max(0, self.suppressBackgroundRelockCount - 1)
    }

    /// App-switcher cover, installed from TelegramUI where `Window1` is available. Invoked on
    /// the main queue immediately before `relock()` so the snapshot still sees `isUnlocked`.
    public var willRelockHandler: (() -> Void)? {
        get {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self.willRelockHandlerValue
        }
        set {
            self.lock.lock()
            self.willRelockHandlerValue = newValue
            self.lock.unlock()
        }
    }
    
    /// Remove the Archive app-switcher cover on foreground if App Lock did not replace it.
    public var didBecomeActiveHandler: (() -> Void)? {
        get {
            self.lock.lock()
            defer { self.lock.unlock() }
            return self.didBecomeActiveHandlerValue
        }
        set {
            self.lock.lock()
            self.didBecomeActiveHandlerValue = newValue
            self.lock.unlock()
        }
    }
    
    /// Peer IDs protected by the account's chat, Archive or Saved Messages lock.
    public func currentLockedPeerIds() -> Set<EnginePeer.Id> {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.lockedPeerIds
    }
    
    /// A password binding is installed before the membership subscription is
    /// replaced. Never consume the preceding account's resolved peer cache
    /// during that interval; a caller can query its own Postbox instead.
    public func currentLockedPeerIds(accountId: Int64, accountPeerId: EnginePeer.Id) -> Set<EnginePeer.Id>? {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard self.passwordBindingAccountId == accountId, self.passwordBindingAccountPeerId == accountPeerId,
              self.lockedPeerIdsBindingAccountId == accountId, self.lockedPeerIdsResolved else {
            return nil
        }
        return self.lockedPeerIds
    }

    public var areLockedPeerIdsResolved: Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.lockedPeerIdsResolved
    }
    
    /// True when the current lock prevents opening this peer.
    ///
    /// Until the locked-peer-id cache has been read once, this fails closed for every peer so
    /// a launch race cannot push archived profile UI.
    public func isLockedArchivedPeer(_ peerId: EnginePeer.Id) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        if self.unlocked {
            return false
        }
        // The account's own peer is Saved Messages, locked by its own target: with only Saved Messages locked,
        // `passwordConfigured` (the Archive's) is false and its profile, chat and topics opened without the password.
        if let accountPeerId = self.passwordBindingAccountPeerId, peerId == accountPeerId {
            return self.savedMessagesLocked
        }
        if self.passwordConfigured && !self.lockedPeerIdsResolved {
            return true
        }
        if !self.passwordConfigured && self.lockedPeerIdsBindingAccountId != self.passwordBindingAccountId {
            return false
        }
        return self.lockedPeerIds.contains(peerId)
    }
    
    /// Synchronous presentation guard for a specific login. A retained
    /// controller must never use another login's unlock or membership cache;
    /// absence of the Archive folder lock does not prove individual peers safe.
    public func isLockedArchivedPeer(_ peerId: EnginePeer.Id, accountId: Int64, accountPeerId: EnginePeer.Id) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        guard self.passwordBindingAccountId == accountId, self.passwordBindingAccountPeerId == accountPeerId else { return true }
        guard self.lockedPeerIdsBindingAccountId == accountId, self.lockedPeerIdsResolved else { return true }
        if self.unlocked { return false }
        if peerId == accountPeerId {
            return self.savedMessagesBindingAccountId != accountId || self.savedMessagesLocked || self.lockedPeerIds.contains(peerId)
        }
        return self.lockedPeerIds.contains(peerId)
    }

    /// Tracks whether the bound account's password covers Saved Messages. Same replacement rules as
    /// `bindPasswordProtection`: a new account record replaces the subscription and starts locked.
    public func bindSavedMessagesLock(accountId: Int64, isLocked: Signal<Bool, NoError>) {
        self.lock.lock()
        if self.savedMessagesBindingAccountId == accountId {
            self.lock.unlock()
            return
        }
        let previousDisposable = self.savedMessagesDisposable
        self.savedMessagesBindingAccountId = accountId
        self.savedMessagesDisposable = EmptyDisposable
        self.savedMessagesLocked = true
        self.lock.unlock()
        previousDisposable?.dispose()
        self.updateSavedMessagesListed()

        let disposable = (isLocked
        |> distinctUntilChanged
        |> deliverOnMainQueue).startStrict(next: { [weak self] value in
            guard let self else {
                return
            }
            self.lock.lock()
            guard self.savedMessagesBindingAccountId == accountId else {
                self.lock.unlock()
                return
            }
            self.savedMessagesLocked = value
            self.lock.unlock()
            self.updateSavedMessagesListed()
        })

        var isObsolete = false
        self.lock.lock()
        if self.savedMessagesBindingAccountId == accountId {
            self.savedMessagesDisposable = disposable
        } else {
            isObsolete = true
        }
        self.lock.unlock()
        if isObsolete {
            disposable.dispose()
        }
    }

    /// Keep `currentLockedPeerIds` in sync with Postbox. Replaces any previous subscription
    /// when the bound account record changes (same pattern as `bindPasswordProtection`).
    public func bindLockedPeerIds(accountId: Int64, lockedPeerIds: Signal<Set<EnginePeer.Id>, NoError>) {
        self.bindLockedPeerPolicy(accountId: accountId, lockedPeerIds: lockedPeerIds |> map(Optional.some))
    }

    public func bindLockedPeerPolicy(accountId: Int64, lockedPeerIds: Signal<Set<EnginePeer.Id>?, NoError>) {
        self.lock.lock()
        if self.lockedPeerIdsBindingAccountId == accountId {
            self.lock.unlock()
            return
        }
        let previousDisposable = self.lockedPeerIdsDisposable
        self.lockedPeerIdsBindingAccountId = accountId
        self.lockedPeerIdsDisposable = EmptyDisposable
        self.lockedPeerIdsResolved = false
        self.lockedPeerIds = []
        self.lock.unlock()
        previousDisposable?.dispose()
        
        let disposable = (lockedPeerIds
        |> distinctUntilChanged
        |> deliverOnMainQueue).startStrict(next: { [weak self] value in
            guard let self else {
                return
            }
            self.lock.lock()
            guard self.lockedPeerIdsBindingAccountId == accountId else {
                self.lock.unlock()
                return
            }
            self.lockedPeerIds = value ?? []
            self.lockedPeerIdsResolved = value != nil
            self.lock.unlock()
        })
        
        var isObsolete = false
        self.lock.lock()
        if self.lockedPeerIdsBindingAccountId == accountId {
            self.lockedPeerIdsDisposable = disposable
        } else {
            isObsolete = true
        }
        self.lock.unlock()
        if isObsolete {
            disposable.dispose()
        }
    }
    
    /// Re-lock Archive when the app leaves the active state.
    ///
    /// Handlers are looked up at fire time (`willRelockHandler` / `didBecomeActiveHandler`) so
    /// account switches can refresh them without rebinding the subscription. `applicationInForeground`
    /// distinguishes Face ID resign-active (still foreground — suppressible) from a true Home
    /// background (always relock, even mid-biometric).
    public func bindBackgroundRelock(applicationIsActive: Signal<Bool, NoError>, applicationInForeground: Signal<Bool, NoError>) {
        // Claim the "binding" slot atomically with a placeholder before subscribing, so two
        // concurrent callers can't both observe "not yet bound" and both subscribe — only the
        // caller that wins the claim installs a real disposable; the loser's subscription is
        // disposed immediately instead of being silently orphaned by an overwritten assignment.
        self.lock.lock()
        let alreadyBound = self.backgroundDisposable != nil
        if !alreadyBound {
            self.backgroundDisposable = EmptyDisposable
        }
        self.lock.unlock()
        if alreadyBound {
            return
        }
        let disposable = (combineLatest(applicationIsActive, applicationInForeground)
        |> distinctUntilChanged(isEqual: { lhs, rhs in
            return lhs.0 == rhs.0 && lhs.1 == rhs.1
        })
        |> deliverOnMainQueue).startStrict(next: { [weak self] isActive, inForeground in
            guard let self else {
                return
            }
            if isActive {
                self.didBecomeActiveHandler?()
            } else {
                self.lock.lock()
                let suppressed = self.suppressBackgroundRelockCount > 0
                self.lock.unlock()
                // Face ID/Touch ID resigns active while still foreground — skip. A real
                // background (Home / app switcher settle) must always relock.
                if suppressed && inForeground {
                    return
                }
                self.willRelockHandler?()
                self.relock(keepLegacyForegroundPrompt: inForeground)
                // Hidden accounts close only on a real background: leaving one switches the whole app to another
                // account, which Control Center or a call banner over the app must not do.
                if !inForeground {
                    HiddenAccountsSession.shared.relock()
                }
            }
        })
        self.lock.lock()
        self.backgroundDisposable = disposable
        self.lock.unlock()
    }
}

public func updateChatArchiveSettings(engine: TelegramEngine, _ f: @escaping (ChatArchiveSettings) -> ChatArchiveSettings) -> Signal<Never, NoError> {
    return engine.preferences.update(id: ApplicationSpecificPreferencesKeys.chatArchiveSettings, { entry in
        let currentSettings: ChatArchiveSettings
        if let entry {
            guard let decoded = entry.get(ChatArchiveSettings.self), decoded.pendingCredentialRevision == nil else { return entry }
            currentSettings = decoded
        } else {
            currentSettings = .default
        }
        let updated = f(currentSettings)
        if updated != currentSettings { SharePresentationBoundary.invalidate() }
        return SharedPreferencesEntry(updated)
    })
    |> afterCompleted { SharePresentationBoundary.invalidate() }
}

/// Irreversible visible-media export in the initially unprotected-account-only policy.
/// Unlike presentation settings, malformed persisted protection is never a default/unlocked value.
public func archiveSettingsPermitUnprotectedVisibleExport(engine: TelegramEngine) -> Signal<Bool, NoError> {
    return engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings))
    |> map { entry -> Bool in
        if let entry {
            guard let state = entry.get(ChatArchiveSettings.self), state.pendingCredentialRevision == nil, !state.isPasswordConfigured,
                  state.legacyLockPasswordHash == nil, state.passwordVerifier == nil,
                  state.individuallyLockedPeers.isEmpty else { return false }
        }
        return true
    }
}

/// Whether Archive is password-protected for this account (Keychain, with prefs migration).
public func archiveIsPasswordProtected(peerId: EnginePeer.Id, settings: ChatArchiveSettings) -> Bool {
    // Never restore the prior backup over a newly written Keychain verifier
    // while its exact durable intent is still pending.
    if settings.pendingCredentialRevision != nil { return true }
    ArchivePasswordKeychain.noteBackupVerifier(settings.passwordVerifier, peerId: peerId)
    if ArchivePasswordKeychain.migrateFromPreferencesIfNeeded(peerId: peerId, legacyHash: settings.legacyLockPasswordHash) {
        return true
    }
    // A re-signed build cannot read the old Keychain item. Put the backup verifier back so the password keeps working.
    if let verifier = settings.passwordVerifier, !verifier.isEmpty {
        if !ArchivePasswordKeychain.hasPassword(peerId: peerId) {
            _ = ArchivePasswordKeychain.storeHash(verifier, peerId: peerId)
        }
        return true
    }
    return settings.isPasswordConfigured || ArchivePasswordKeychain.hasPassword(peerId: peerId)
}

/// Whether a peer's notifications/calls should be fully redacted because it currently lives
/// in a password-protected Archive. Single source of truth for this check so the Notification
/// Service Extension (Postbox only, no Keychain access group shared with the main app) and the
/// main app's CallKit/VoIP handling can't drift out of sync with each other.
///
/// Uses `ChatArchiveSettings.isPasswordConfigured` (a plain Postbox-resident mirror of the
/// Keychain state) rather than `archiveIsPasswordProtected`/`ArchivePasswordKeychain` directly,
/// since the latter requires Keychain access this check must also work without.
public func archiveNotificationShouldRedact(transaction: Transaction, peerId: EnginePeer.Id) -> Bool {
    guard let authorized = transaction.getState() as? AuthorizedAccountState else { return true }
    let savedMessagesPeerId = authorized.peerId
    let settings: ChatArchiveSettings
    if let entry = transaction.getPreferencesEntry(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings) {
        guard let decoded = entry.get(ChatArchiveSettings.self), decoded.pendingCredentialRevision == nil else { return true }
        settings = decoded
    } else {
        settings = .default
    }
    if !settings.isPasswordConfigured && (settings.passwordVerifier != nil || settings.legacyLockPasswordHash != nil || !settings.individuallyLockedPeers.isEmpty) {
        return true // An inconsistent credential mirror is unresolved, not unprotected.
    }
    if settings.locksPeer(peerId) {
        return true
    }
    if peerId == savedMessagesPeerId {
        return settings.isSavedMessagesLocked
    }
    guard transaction.getPeerChatListIndex(peerId)?.0 == Namespaces.PeerGroup.archive else {
        return false
    }
    return settings.isArchiveLocked
}

public func hiddenAccountsSettings(accountManager: AccountManager<TelegramAccountManagerTypes>) -> Signal<HiddenAccountsSettings, NoError> {
    return accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.hiddenAccountsSettings])
    |> map { sharedData -> HiddenAccountsSettings in
        return sharedData.entries[ApplicationSpecificSharedDataKeys.hiddenAccountsSettings]?.get(HiddenAccountsSettings.self) ?? .default
    }
    |> distinctUntilChanged
}

/// Read the persisted hidden-account record without substituting .default on a decode failure.
/// Callers still require the live resolved session and current primary account before export.
public func storedHiddenAccountPermitsVisibleExport(accountManager: AccountManager<TelegramAccountManagerTypes>, accountId: Int64) -> Signal<Bool, NoError> {
    return accountManager.sharedData(keys: [ApplicationSpecificSharedDataKeys.hiddenAccountsSettings])
    |> map { snapshot -> Bool in
        if let entry = snapshot.entries[ApplicationSpecificSharedDataKeys.hiddenAccountsSettings] {
            guard let settings = entry.get(HiddenAccountsSettings.self) else { return false }
            return !settings.isHidden(accountId)
        }
        return true
    }
}

/// Changes the hidden accounts, dropping entries for accounts that are no longer signed in on the way.
public func updateHiddenAccountsSettings(accountManager: AccountManager<TelegramAccountManagerTypes>, _ f: @escaping (HiddenAccountsSettings) -> HiddenAccountsSettings) -> Signal<Never, NoError> {
    return accountManager.transaction { transaction -> Void in
        var liveAccountIds = Set<Int64>()
        for record in transaction.getRecords() {
            let loggedOut = record.attributes.contains(where: { attribute in
                if case .loggedOut = attribute {
                    return true
                } else {
                    return false
                }
            })
            if !loggedOut {
                liveAccountIds.insert(record.id.int64)
            }
        }
        transaction.updateSharedData(ApplicationSpecificSharedDataKeys.hiddenAccountsSettings, { entry in
            let current: HiddenAccountsSettings
            if let entry {
                guard let decoded = entry.get(HiddenAccountsSettings.self) else { return entry }
                current = decoded
            } else { current = .default }
            let updated = f(current).keepingAccounts(liveAccountIds)
            if updated != current { SharePresentationBoundary.invalidate() }
            return SharedPreferencesEntry(updated)
        })
    }
    |> ignoreValues
    |> afterCompleted { SharePresentationBoundary.invalidate() }
}

/// Whether this account's notifications and calls are redacted because it is hidden and not opened. Reads the stored
/// settings, so it answers on a cold start (a VoIP push) before `HiddenAccountsSession` has resolved.
public func hiddenAccountIsLocked(accountManager: AccountManager<TelegramAccountManagerTypes>, accountId: Int64) -> Signal<Bool, NoError> {
    return hiddenAccountsSettings(accountManager: accountManager)
    |> take(1)
    |> map { settings -> Bool in
        return settings.isHidden(accountId) && !HiddenAccountsSession.shared.state.unlockedAccountIds.contains(accountId)
    }
}

/// Whether search, mentions and the share sheet leave this peer out: it is in a password-protected Archive and that Archive
/// is locked. Unlike notifications and calls (`archiveNotificationShouldRedact`, which also run in extensions and while
/// the app is in the background), these are on screen in front of someone who has just opened the Archive, and hiding
/// its chats from them there made searching inside an unlocked Archive find nothing.
public func archiveSearchShouldHide(transaction: Transaction, peerId: EnginePeer.Id, accountId: Int64) -> Bool {
    guard let accountPeerId = (transaction.getState() as? AuthorizedAccountState)?.peerId else { return true }
    // In-app cross-account share can still show ordinary peers of a secondary
    // account. Only the exact mounted login earns the open-Archive exception.
    if ArchiveLockSession.shared.isUnlocked(accountId: accountId, accountPeerId: accountPeerId) {
        // An open session must not override an interrupted credential write or
        // unreadable policy, nor apply to a new login of the same peer.
        if let entry = transaction.getPreferencesEntry(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings) {
            guard let policy = entry.get(ChatArchiveSettings.self), policy.pendingCredentialRevision == nil,
                  policy.isPasswordConfigured || (policy.passwordVerifier == nil && policy.legacyLockPasswordHash == nil && policy.individuallyLockedPeers.isEmpty) else { return true }
        }
        return false
    }
    return archiveNotificationShouldRedact(transaction: transaction, peerId: peerId)
}

/// Engine-data equivalent of `archiveNotificationShouldRedact` for call sites that already
/// have `ChatListGroup` + settings and must not import Postbox (CallListUI, ContactListUI).
public func archiveNotificationShouldRedact(chatListGroup: EngineChatList.Group?, isPasswordConfigured: Bool) -> Bool {
    return chatListGroup == .archive && isPasswordConfigured
}

/// Account-scoped set for surfaces outside the protected chat. Never borrow a different
/// account's unlock state. Avoid subscribing to archive messages when the folder is unprotected.
public func protectedChatPeerIds(engine: TelegramEngine, candidates: Set<EnginePeer.Id>) -> Signal<Set<EnginePeer.Id>, NoError> {
    return engine.data.subscribe(TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings))
    |> map { entry -> ChatArchiveSettings? in
        if let entry { return entry.get(ChatArchiveSettings.self) }
        return .default
    }
    |> distinctUntilChanged
    |> mapToSignal { value -> Signal<Set<EnginePeer.Id>, NoError> in
        guard let settings = value, settings.pendingCredentialRevision == nil else { return .single(candidates) }
        guard settings.isPasswordConfigured else { return .single([]) }
        var peers = settings.individuallyLockedPeers
        if settings.isSavedMessagesLocked { peers.insert(engine.account.peerId) }
        let locked = peers.intersection(candidates)
        let remaining = candidates.subtracting(locked)
        guard settings.isArchiveLocked, !remaining.isEmpty else { return .single(locked) }
        // Observe membership even for a chat far below the visible archive window.
        return engine.data.subscribe(EngineDataMap(remaining.map(TelegramEngine.EngineData.Item.Messages.ChatListGroup.init)))
        |> map { groups in
            var result = locked
            for (peerId, group) in groups where group == .archive {
                result.insert(peerId)
            }
            return result
        }
    }
    |> distinctUntilChanged
}

/// An actual, readable native vCard. Absence from a hydrated result means it
/// was deleted, is unreadable, or its stable identifier no longer identifies this card.
public struct ArchiveCandidateCardIdentity: Equatable, Hashable {
    public let givenName: String
    public let familyName: String
    public let numbers: [String]
    public let labels: [String]
    public init(givenName: String, familyName: String, numbers: [String], labels: [String]) {
        self.givenName = givenName; self.familyName = familyName; self.numbers = numbers; self.labels = labels
    }
}

/// Complete native URL identity, not a lossy one-peer alias. Preserve arbitrary
/// labels as well as values, including unsupported/malformed Telegram addresses.
public struct ArchiveCandidateCardURL: Hashable {
    public enum Kind: Hashable { case url, socialProfile, instantMessage }
    public let kind: Kind
    public let label: String
    public let value: String
    public let service: String
    public let username: String
    public init(label: String, value: String, kind: Kind = .url, service: String = "", username: String = "") {
        self.kind = kind; self.label = label; self.value = value; self.service = service; self.username = username
    }
}

public struct ArchiveCandidateCard: Equatable {
    public var peerIds: Set<EnginePeer.Id>
    public var unresolvedTelegramURL: Bool
    public var unresolvedPhone = false
    public var identity: ArchiveCandidateCardIdentity?
    public var nativeURLs: Set<ArchiveCandidateCardURL>?
    public var ambiguousIdentity = false
    public init(peerIds: Set<EnginePeer.Id> = [], unresolvedTelegramURL: Bool = false) {
        self.peerIds = peerIds
        self.unresolvedTelegramURL = unresolvedTelegramURL
    }
    /// A separately hydrated full card must represent the same actual native
    /// snapshot. A missing URL observation can never claim verified empty.
    public func matchesNativeContent(identity: ArchiveCandidateCardIdentity, urls: Set<ArchiveCandidateCardURL>) -> Bool {
        guard !self.ambiguousIdentity, self.identity == identity, let original = self.nativeURLs else { return false }
        return original == urls
    }
    public func permits(hidden: Set<EnginePeer.Id>, protectedPolicy: Bool) -> Bool {
        return !self.ambiguousIdentity && self.peerIds.isDisjoint(with: hidden) && (!protectedPolicy || (!self.unresolvedTelegramURL && !self.unresolvedPhone))
    }
}

/// The Contacts notification and Postbox delivery queues can change a security
/// projection while its main-queue repaint is pending. Actions read this token
/// directly; UIKit is never mutated from a source queue.
public final class ArchiveCandidateSourceEpoch {
    private let revision = Atomic<UInt64>(value: 0)
    private let parents: [Stamp]
    public struct Stamp: Equatable {
        fileprivate let owner: ArchiveCandidateSourceEpoch
        fileprivate let revision: UInt64
        public var isCurrent: Bool { return self.owner.revision.with { $0 == self.revision } && self.owner.parents.allSatisfy { $0.isCurrent } }
        public static func == (lhs: Stamp, rhs: Stamp) -> Bool {
            return lhs.owner === rhs.owner && lhs.revision == rhs.revision
        }
    }
    public init(boundTo parent: Stamp? = nil, also other: Stamp? = nil) { self.parents = [parent, other].compactMap { $0 } }
    @discardableResult public func advance() -> Stamp {
        return Stamp(owner: self, revision: self.revision.modify { $0 &+ 1 })
    }
}

public struct ArchiveCandidateCardEvidence: Equatable {
    public let cards: [String: ArchiveCandidateCard]?
    public let stamp: ArchiveCandidateSourceEpoch.Stamp?
    private init(_ cards: [String: ArchiveCandidateCard]?) { self.cards = cards; self.stamp = nil }
    public static var noCandidates: Self { return Self([:]) }
    public static var unavailable: Self { return Self(nil) }
    public init(cards: [String: ArchiveCandidateCard]?, stamp: ArchiveCandidateSourceEpoch.Stamp) {
        self.cards = cards; self.stamp = stamp
    }
}

// Presentation boundary for a single Contacts, Contacts Search or Recent Calls list.
// All state below is main-queue confined. A receipt is not an authentication token:
// it is valid only for the exact mounted list, account record, generation and candidate set.
public final class ArchiveCandidateListGate {
    public struct Receipt: Equatable {
        fileprivate let nonce: UUID
        fileprivate let authorizationStamp: ArchiveCandidateSourceEpoch.Stamp
        fileprivate let policyStamp: ArchiveCandidateSourceEpoch.Stamp
        fileprivate let membershipStamp: ArchiveCandidateSourceEpoch.Stamp?
        fileprivate let cardStamp: ArchiveCandidateSourceEpoch.Stamp?
        fileprivate let contentStamp: ArchiveCandidateSourceEpoch.Stamp?
        fileprivate let inputRevision: UInt64
        fileprivate let generation: UInt64
        fileprivate let unlocked: Bool
        fileprivate let candidates: Set<EnginePeer.Id>
        public let hidden: Set<EnginePeer.Id>
        public let protectedPolicy: Bool
    }

    private struct Scope: Equatable {
        let configured: Bool
        let archive: Bool
        let saved: Bool
        let individual: Set<EnginePeer.Id>
        let revision: String?
    }
    private let engine: TelegramEngine
    private var candidates = Set<EnginePeer.Id>()
    private var contentStamp: ArchiveCandidateSourceEpoch.Stamp?
    private var cardEvidence: ArchiveCandidateCardEvidence = .noCandidates
    private var inputRevision: UInt64 = 0
    private let subscriptions = MetaDisposable()
    private let groupSubscription = MetaDisposable()
    private let output = ValuePromise<Receipt?>(nil, ignoreRepeated: true)
    private let authorizationEpoch = ArchiveCandidateSourceEpoch()
    private let activeNonce = Atomic<UUID?>(value: nil)
    private var latest: Receipt?
    private var painted: Receipt?
    private var request = UUID()
    private var watch: (() -> Void)?
    private var replacing = false
    public var setCovered: ((Bool) -> Void)?

    public init(engine: TelegramEngine) {
        self.engine = engine
    }

    deinit {
        _ = self.activeNonce.swap(nil)
        self.subscriptions.dispose()
        self.groupSubscription.dispose()
    }

    private func invalidate() {
        _ = self.activeNonce.swap(nil)
        self.latest = nil
        self.painted = nil
        self.setCovered?(true)
        if self.latest == nil { self.output.set(nil) }
    }

    public func start() {
        precondition(Thread.isMainThread)
        self.invalidate()
        let accountId = self.engine.account.id.int64
        let peerId = self.engine.account.peerId
        let key = TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings)
        let policyEpoch = ArchiveCandidateSourceEpoch()
        let policy = self.engine.data.subscribe(key)
        |> map { entry -> Scope? in
            let settings: ChatArchiveSettings
            if let entry {
                guard let decoded = entry.get(ChatArchiveSettings.self) else { return nil }
                settings = decoded
            } else {
                settings = .default
            }
            guard settings.pendingCredentialRevision == nil else { return nil }
            if !settings.isPasswordConfigured {
                guard settings.individuallyLockedPeers.isEmpty, !settings.useBiometrics, settings.biometricsDomainState == nil, settings.legacyLockPasswordHash == nil, settings.passwordVerifier == nil else { return nil }
            }
            return Scope(configured: settings.isPasswordConfigured, archive: settings.locksArchive, saved: settings.locksSavedMessages, individual: settings.individuallyLockedPeers, revision: settings.protectionPresentationRevision)
        }
        |> distinctUntilChanged
        |> map { ($0, policyEpoch.advance()) }
        let session = ArchiveLockSession.shared
        let authorizationEpoch = self.authorizationEpoch
        self.subscriptions.set((combineLatest(policy, session.authorizationGenerationSignal, session.unlockedSignal, ArchiveProtectionPresentationFence.state(accountId: accountId, accountPeerId: peerId))
        |> map { ($0, $1, $3, authorizationEpoch.advance()) }
        |> deliverOnMainQueue).start(next: { [weak self] scope, generation, fence, authorizationStamp in
            let (scope, policyStamp) = scope
            guard let self, policyStamp.isCurrent else { return }
            self.watch = nil
            self.request = UUID()
            self.groupSubscription.set(nil)
            self.invalidate()
            guard let scope, session.authorizationGeneration(accountId: accountId, accountPeerId: peerId) == generation,
                  fence.revision == nil || (fence.committed && fence.revision == scope.revision) else { return }
            guard scope.configured || ArchivePasswordKeychain.definitelyAbsentForVisibleExport(peerId: peerId) else { return }
            let unlocked = session.isUnlocked(accountId: accountId, accountPeerId: peerId)
            self.watch = { [weak self] in
                guard let self, !self.replacing else { return }
                let request = UUID()
                self.request = request
                self.groupSubscription.set(nil)
                let candidates = self.candidates
                let hidden = scope.configured && !unlocked ? candidates.intersection(scope.individual.union(scope.saved ? [peerId] : [])) : []
                let cardStamp = self.cardEvidence.stamp
                let contentStamp = self.contentStamp
                let publish: (Set<EnginePeer.Id>, ArchiveCandidateSourceEpoch.Stamp?) -> Void = { [weak self] hidden, membershipStamp in
                    guard policyStamp.isCurrent, cardStamp?.isCurrent != false, contentStamp?.isCurrent != false, membershipStamp?.isCurrent != false else { return }
                    guard let self, self.request == request, session.authorizationGeneration(accountId: accountId, accountPeerId: peerId) == generation,
                          session.isUnlocked(accountId: accountId, accountPeerId: peerId) == unlocked else { return }
                    if let current = self.latest, current.candidates == candidates && current.hidden == hidden && self.current(current) && current.membershipStamp == membershipStamp { return }
                    self.invalidate()
                    // A parent selection/privacy callback may have synchronously changed the request.
                    guard self.request == request, policyStamp.isCurrent, cardStamp?.isCurrent != false, contentStamp?.isCurrent != false,
                          membershipStamp?.isCurrent != false,
                          session.authorizationGeneration(accountId: accountId, accountPeerId: peerId) == generation,
                          session.isUnlocked(accountId: accountId, accountPeerId: peerId) == unlocked else { return }
                    let receipt = Receipt(nonce: UUID(), authorizationStamp: authorizationStamp, policyStamp: policyStamp, membershipStamp: membershipStamp, cardStamp: cardStamp, contentStamp: contentStamp, inputRevision: self.inputRevision, generation: generation, unlocked: unlocked, candidates: candidates, hidden: hidden, protectedPolicy: scope.configured && !unlocked)
                    _ = self.activeNonce.swap(receipt.nonce)
                    self.latest = receipt
                    self.output.set(receipt)
                }
                let remaining = candidates.subtracting(hidden)
                guard scope.configured && !unlocked && scope.archive && !remaining.isEmpty else { publish(hidden, nil); return }
                let membershipEpoch = ArchiveCandidateSourceEpoch()
                // Only candidate rows from this list, never the global folder or its first page.
                self.groupSubscription.set((self.engine.data.subscribe(key, EngineDataMap(remaining.map(TelegramEngine.EngineData.Item.Messages.ChatListGroup.init)))
                |> map { entry, groups -> Set<EnginePeer.Id>? in
                    // Both values are extracted from one Postbox CombinedView. A preference from
                    // a different transaction may not authorize these memberships.
                    guard let decoded = entry?.get(ChatArchiveSettings.self), decoded.pendingCredentialRevision == nil, decoded.isPasswordConfigured,
                          decoded.locksArchive == scope.archive, decoded.locksSavedMessages == scope.saved,
                          decoded.individuallyLockedPeers == scope.individual, decoded.protectionPresentationRevision == scope.revision,
                          groups.count == remaining.count, Set(groups.keys) == remaining else { return nil }
                    var result = hidden
                    for (id, group) in groups where group == .archive { result.insert(id) }
                    return result
                }
                |> distinctUntilChanged
                |> map { ($0, membershipEpoch.advance()) }
                |> deliverOnMainQueue).start(next: { [weak self] result, stamp in
                    guard let self, self.request == request, stamp.isCurrent else { return }
                    guard let result else { self.invalidate(); return }
                    publish(result, stamp)
                }))
            }
            self.watch?()
        }))
    }

    /// Blank retained results immediately; a different query can take arbitrarily long
    /// to produce even its first local/device result. No timeout reopens it.
    public func beginReplacement() {
        precondition(Thread.isMainThread)
        self.inputRevision &+= 1
        self.replacing = true
        self.request = UUID()
        self.groupSubscription.set(nil)
        self.invalidate()
    }

    // Call on main. Same candidate IDs keep their live subscription across typing,
    // presentation-data changes, presence updates and scrolling.
    public func decisions(for ids: Set<EnginePeer.Id>, cardEvidence: ArchiveCandidateCardEvidence = .noCandidates, contentStamp: ArchiveCandidateSourceEpoch.Stamp? = nil) -> Signal<Receipt, NoError> {
        precondition(Thread.isMainThread)
        if self.replacing || self.candidates != ids || self.cardEvidence != cardEvidence || self.contentStamp != contentStamp {
            self.contentStamp = contentStamp
            self.inputRevision &+= 1
            self.cardEvidence = cardEvidence
            self.replacing = false
            self.candidates = ids
            self.request = UUID()
            self.invalidate()
            self.watch?()
        }
        let inputRevision = self.inputRevision
        return self.output.get() |> mapToSignal { value -> Signal<Receipt, NoError> in
            guard let value, value.inputRevision == inputRevision, value.candidates == ids else { return .complete() }
            return .single(value)
        }
    }

    private func current(_ receipt: Receipt) -> Bool {
        let account = self.engine.account
        let session = ArchiveLockSession.shared
        return self.latest?.nonce == receipt.nonce
            && receipt.authorizationStamp.isCurrent && receipt.policyStamp.isCurrent && receipt.membershipStamp?.isCurrent != false && receipt.cardStamp?.isCurrent != false && receipt.contentStamp?.isCurrent != false
            && session.authorizationGeneration(accountId: account.id.int64, accountPeerId: account.peerId) == receipt.generation
            && session.isUnlocked(accountId: account.id.int64, accountPeerId: account.peerId) == receipt.unlocked
    }

    /// Acquire on main. The returned predicate is revoke-only and safe to evaluate on
    /// an OS/database queue: it reads atomics and the account session lock, never UIKit.
    /// Its caller must retain the gate and its live subscriptions for the transaction.
    public func sourceValidation(_ receipt: Receipt) -> (() -> Bool)? {
        guard Thread.isMainThread, self.current(receipt) else { return nil }
        let nonce = self.activeNonce, record = self.engine.account.id.int64, owner = self.engine.account.peerId
        return {
            let session = ArchiveLockSession.shared
            return nonce.with { $0 == receipt.nonce } && receipt.authorizationStamp.isCurrent && receipt.policyStamp.isCurrent && receipt.membershipStamp?.isCurrent != false
                && receipt.cardStamp?.isCurrent != false && receipt.contentStamp?.isCurrent != false
                && session.authorizationGeneration(accountId: record, accountPeerId: owner) == receipt.generation
                && session.isUnlocked(accountId: record, accountPeerId: owner) == receipt.unlocked
        }
    }
    /// The confirmed clear operation is account-wide, not tied to a list page of
    /// message IDs. Normal server acknowledgments must not cancel its next batch.
    public func unrestrictedSourceValidation() -> (() -> Bool)? {
        guard Thread.isMainThread, let receipt = self.painted, !receipt.protectedPolicy, self.current(receipt) else { return nil }
        let record = self.engine.account.id.int64, owner = self.engine.account.peerId
        return {
            receipt.authorizationStamp.isCurrent && receipt.policyStamp.isCurrent
                && ArchiveLockSession.shared.authorizationGeneration(accountId: record, accountPeerId: owner) == receipt.generation
                && ArchiveLockSession.shared.isUnlocked(accountId: record, accountPeerId: owner) == receipt.unlocked
        }
    }
    public func renderedSourceValidation() -> (() -> Bool)? {
        guard Thread.isMainThread, let painted = self.painted else { return nil }
        return self.sourceValidation(painted)
    }

    @discardableResult public func didPaint(_ receipt: Receipt, beforeUncover: () -> Void = {}) -> Bool {
        precondition(Thread.isMainThread)
        guard self.current(receipt) else { return false }
        beforeUncover()
        guard self.current(receipt) else { return false }
        self.painted = receipt
        self.setCovered?(false)
        return true
    }

    public func permits(_ peerId: EnginePeer.Id) -> Bool {
        guard let painted = self.painted, self.current(painted) else { return false }
        return painted.candidates.contains(peerId) && !painted.hidden.contains(peerId)
    }

    /// Transfer a user's already-confirmed, still-current picker selection to exactly
    /// those IDs. This is not a paint acknowledgement. A future receipt may not regrant it.
    public func confirmedAction(_ receipt: Receipt, peers: Set<EnginePeer.Id>) -> (() -> Bool)? {
        guard !peers.isEmpty, peers == receipt.candidates, peers.isDisjoint(with: receipt.hidden), self.current(receipt) else { return nil }
        return { self.current(receipt) }
    }

    public func confirmedDeviceAction(_ receipt: Receipt, cardId: String) -> (() -> Bool)? {
        guard self.current(receipt), let stamp = receipt.cardStamp, self.cardEvidence.stamp == stamp,
              let card = self.cardEvidence.cards?[cardId], card.identity != nil, card.peerIds.isSubset(of: receipt.candidates),
              card.permits(hidden: receipt.hidden, protectedPolicy: receipt.protectedPolicy) else { return nil }
        return { self.current(receipt) }
    }

    public func renderedCard(_ id: String) -> ArchiveCandidateCard? {
        guard let painted = self.painted, self.confirmedDeviceAction(painted, cardId: id) != nil else { return nil }
        return self.cardEvidence.cards?[id]
    }

    /// A chooser receives only its own redacted candidates, not authority for the hidden IDs.
    public func visibleChooser(_ receipt: Receipt, candidates: Set<EnginePeer.Id>) -> (Set<EnginePeer.Id>, () -> Bool)? {
        guard !candidates.isEmpty, candidates == receipt.candidates, self.current(receipt) else { return nil }
        return (candidates.subtracting(receipt.hidden), { self.current(receipt) })
    }

    /// A server-global operation (e.g. clear call history) is not scoped to currently loaded rows.
    public func unrestrictedActionValidation() -> (() -> Bool)? {
        guard let painted = self.painted, !painted.protectedPolicy else { return nil }
        return self.renderedActionValidation()
    }

    public func renderedActionValidation() -> (() -> Bool)? {
        guard let painted = self.painted, self.current(painted) else { return nil }
        let nonce = painted.nonce
        return { [weak self] in self?.painted?.nonce == nonce && self?.acceptsRenderedActions == true }
    }

    /// For application callbacks that leave this queue for a database lookup or sheet.
    /// A subsequent re-login/unlock cannot resume a tap from an older presentation.
    public func actionValidation(for id: EnginePeer.Id) -> (() -> Bool)? {
        guard self.permits(id), let nonce = self.painted?.nonce else { return nil }
        return { [weak self] in self?.painted?.nonce == nonce && self?.permits(id) == true }
    }

    public var acceptsRenderedActions: Bool {
        guard let painted = self.painted else { return false }
        return self.current(painted)
    }
}

/// Peer IDs currently sitting in a password-protected Archive. Empty when no password is set.
public func archiveLockedPeerIds(transaction: Transaction) -> Set<EnginePeer.Id> {
    let settings = transaction.getPreferencesEntry(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings)?.get(ChatArchiveSettings.self) ?? .default
    guard settings.isPasswordConfigured || settings.pendingCredentialRevision != nil else {
        return []
    }
    var peerIds = settings.effectivePresentationLockedPeers
    if settings.isArchiveLocked {
        peerIds.formUnion(transaction.chatListGetAllPeerIds(groupId: Namespaces.PeerGroup.archive))
    }
    if settings.isSavedMessagesLocked, let peerId = (transaction.getState() as? AuthorizedAccountState)?.peerId {
        peerIds.insert(peerId)
    }
    return peerIds
}

/// Establishes the writer-side grant for the exact contact selection. Never
/// re-resolve a selected human to a different contact while their send is queued.
public func archiveContactEnqueueAdmission(accountId: Int64, accountPeerId: EnginePeer.Id, peerIds: Set<EnginePeer.Id>, cards: [ArchiveCandidateCard], source: @escaping () -> Bool) -> ContactEnqueueAdmission {
    let numbers = Set(cards.flatMap { $0.identity?.numbers ?? [] })
    let item = TelegramEngine.EngineData.Item.Contacts.DevicePhoneMatches(numbers)
    return ContactEnqueueAdmission(accountId: accountId, isCurrent: source, allows: { transaction, destination in
        guard archiveCandidateAllowsCallEffect(transaction: transaction, accountId: accountId, accountPeerId: accountPeerId, recipients: peerIds.union([destination])) else { return false }
        if !cards.isEmpty {
            let settings: ChatArchiveSettings
            if let pref = transaction.getFreshPreferencesEntry(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings) {
                guard let value = pref.get(ChatArchiveSettings.self) else { return false }
                settings = value
            } else { settings = .default }
            let protected = settings.isPasswordConfigured && !ArchiveLockSession.shared.isUnlocked(accountId: accountId, accountPeerId: accountPeerId)
            let matches = item.read(transaction: transaction)
            for card in cards {
                guard !card.ambiguousIdentity, let identity = card.identity, card.permits(hidden: [], protectedPolicy: protected) else { return false }
                for number in identity.numbers {
                    if case let .peer(id)? = matches[number] {
                        guard card.peerIds.contains(id) else { return false }
                    } else if protected || !card.unresolvedPhone { return false }
                }
            }
        }
        return true
    })
}

/// A guarded invitation checks the *actual write transaction*, not a previous list
/// emission. Read only the submitted users' membership, on their original account.
public func archiveCandidateAllowsCallEffect(transaction: Transaction, accountId: Int64, accountPeerId: EnginePeer.Id, recipients: Set<EnginePeer.Id>?) -> Bool {
    guard recipients?.isEmpty != true, (transaction.getFreshState() as? AuthorizedAccountState)?.peerId == accountPeerId,
          ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: accountPeerId) != nil else { return false }
    let key = ApplicationSpecificPreferencesKeys.chatArchiveSettings
    let settings: ChatArchiveSettings
    if let entry = transaction.getFreshPreferencesEntry(key: key) {
        guard let value = entry.get(ChatArchiveSettings.self) else { return false }
        settings = value
    } else { settings = .default }
    guard settings.pendingCredentialRevision == nil else { return false }
    if let recipients, !recipients.allSatisfy({ id in transaction.getFreshPeer(id).map { !$0.isDeleted } == true }) { return false }
    guard settings.isPasswordConfigured else {
        return settings.individuallyLockedPeers.isEmpty && !settings.useBiometrics && settings.biometricsDomainState == nil && settings.legacyLockPasswordHash == nil && settings.passwordVerifier == nil
            && ArchivePasswordKeychain.definitelyAbsentForVisibleExport(peerId: accountPeerId)
    }
    if ArchiveLockSession.shared.isUnlocked(accountId: accountId, accountPeerId: accountPeerId) { return true }
    guard let recipients else { return false } // nil denotes a global destructive action
    return recipients.allSatisfy { id in
        !settings.individuallyLockedPeers.contains(id) && (id != accountPeerId || !settings.locksSavedMessages)
            && (!settings.locksArchive || transaction.getPeerChatListInclusion(id, fresh: true).groupId != Namespaces.PeerGroup.archive)
    }
}

/// Widget timelines and system widget configuration outlive the app's unlock session.
/// Consult the persisted account's protection in the actual metadata transaction;
/// an unreadable existing policy is not an unlocked/default policy.
public func widgetArchiveShouldRedact(transaction: Transaction, peerId: EnginePeer.Id) -> Bool {
    guard transaction.getState() is AuthorizedAccountState else {
        return true
    }
    if let entry = transaction.getPreferencesEntry(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings),
       entry.get(ChatArchiveSettings.self) == nil {
        return true
    }
    // Includes individual peers, Saved Messages and actual Archive membership.
    // Never use the main app's session-unlocked exception from an extension.
    return archiveNotificationShouldRedact(transaction: transaction, peerId: peerId)
}

/// A missing record is a fresh installation. A present record can authorize export
/// only when both persisted ID arrays are well-formed and unambiguous. Bound work
/// for malformed stores independently of account count (the product supports far fewer).
public func storedVisibleAccountIdsForExtension(entry: PreferencesEntry?, candidates: Set<Int64>) -> Set<Int64> {
    guard let entry else { return candidates }
    guard let fields = entry.strictInt64ArrayFields(named: ["hidden", "owners"], maximumCount: 4096),
          let hiddenIds = fields["hidden"], let owners = fields["owners"], hiddenIds.count == owners.count else {
        return []
    }
    let hidden = Set(hiddenIds)
    guard hidden.count == hiddenIds.count, hidden.isDisjoint(with: owners) else { return [] }
    return candidates.subtracting(hidden)
}

/// A fresh persisted visible-account read for a single widget operation. Old
/// configured account IDs and cached chooser account lists cannot authorize
/// export after an account was hidden; malformed settings omit every candidate.
public func widgetVisibleAccountIds(accountManager: AccountManager<TelegramAccountManagerTypes>, candidates: Set<Int64>) -> Signal<Set<Int64>, NoError> {
    return accountManager.transaction { transaction in
        return storedVisibleAccountIdsForExtension(entry: transaction.getSharedData(ApplicationSpecificSharedDataKeys.hiddenAccountsSettings), candidates: candidates)
    }
    |> take(1)
}


/// The Share extension starts from one explicit current account. It may offer
/// other still-signed-in, visible accounts, but cannot reveal a hidden primary
/// or silently substitute another account when the original one is revoked.
public func shareExtensionVisibleAccountIds(expectedPrimary: AccountRecordId, currentId: AccountRecordId?, records: [AccountRecord<TelegramAccountManagerTypes.Attribute>], hiddenEntry: PreferencesEntry?, candidates: Set<Int64>) -> Set<Int64> {
    guard currentId == expectedPrimary else { return [] }
    let live = Set(records.compactMap { record -> Int64? in
        guard !record.attributes.contains(where: { attribute in
            if case .loggedOut = attribute { return true }
            return false
        }) else { return nil }
        return record.id.int64
    })
    let visible = storedVisibleAccountIdsForExtension(entry: hiddenEntry, candidates: candidates.intersection(live))
    return visible.contains(expectedPrimary.int64) ? visible : []
}


/// No unlock-session exception in an OS extension. Missing policy is only a
/// verified ordinary account when Keychain confirms absence; decode/lookup
/// failure, contradictory settings and an invalid account never grant export.
public func shareArchiveCandidatePolicy(transaction: Transaction, accountPeerId: EnginePeer.Id) -> ChatArchiveSettings? {
    guard let state = transaction.getFreshState() as? AuthorizedAccountState, state.peerId == accountPeerId else { return nil }
    let policy: ChatArchiveSettings
    if let raw = transaction.getFreshPreferencesEntry(key: ApplicationSpecificPreferencesKeys.chatArchiveSettings) {
        guard let decoded = raw.get(ChatArchiveSettings.self) else { return nil }
        policy = decoded
    } else {
        policy = .default
    }
    guard policy.pendingCredentialRevision == nil else { return nil }
    if !policy.isPasswordConfigured {
        guard policy.individuallyLockedPeers.isEmpty, !policy.useBiometrics, policy.biometricsDomainState == nil,
              policy.legacyLockPasswordHash == nil, policy.passwordVerifier == nil,
              ArchivePasswordKeychain.definitelyAbsentForVisibleExport(peerId: accountPeerId) else { return nil }
    }
    return policy
}

public func shareArchiveCandidateIds(transaction: Transaction, accountPeerId: EnginePeer.Id, policy: ChatArchiveSettings, candidates: Set<EnginePeer.Id>) -> Set<EnginePeer.Id> {
    guard policy.pendingCredentialRevision == nil else { return [] }
    return Set(candidates.filter { id in
        guard let raw = transaction.getFreshPeer(id), !raw.isDeleted else { return false }
        guard policy.isPasswordConfigured else { return true }
        if policy.locksPeer(id) || (id == accountPeerId && policy.isSavedMessagesLocked) { return false }
        return !policy.isArchiveLocked || transaction.getPeerChatListInclusion(id, fresh: true).groupId != Namespaces.PeerGroup.archive
    })
}

import Foundation

// UIKit presentation is simulated; the password prompt/confirmation state machine
// is extracted unchanged from ArchiveLockHelpers.swift by the runner.
final class UITextField {
    enum Option { case no, none, done }
    var text: String?
    var placeholder: String?
    var accessibilityLabel: String?
    var accessibilityIdentifier: String?
    var isSecureTextEntry = false
    var autocorrectionType: Option = .no
    var autocapitalizationType: Option = .none
    var returnKeyType: Option = .done
}
final class UIAlertAction {
    enum Style { case cancel, `default`, destructive }
    let handler: ((UIAlertAction) -> Void)?
    init(title: String, style: Style, handler: ((UIAlertAction) -> Void)?) { self.handler = handler }
    func invoke() { handler?(self) }
}
final class UIAlertController {
    enum Style { case alert }
    let message: String?
    var textFields: [UITextField]? = []
    var actions: [UIAlertAction] = []
    init(title: String, message: String?, preferredStyle: Style) { self.message = message }
    func addTextField(configurationHandler: (UITextField) -> Void) {
        let field = UITextField(); configurationHandler(field); textFields?.append(field)
    }
    func addAction(_ action: UIAlertAction) { actions.append(action) }
    func dismiss(animated: Bool, completion: (() -> Void)? = nil) { completion?() }
}
final class Logger {
    static let shared = Logger()
    func log(_ tag: String, _ message: String) {}
}
final class ArchiveLockSession {
    static let shared = ArchiveLockSession()
    var authorizationGeneration: UInt64 = 0
    var accountId: Int64 = 1
    var accountPeerId: EnginePeer.Id = 1
    var unlockCount = 0
    var suppressCount = 0
    var fixtureUnlockedForRecovery = false
    var fixtureRevealedForRecovery = false
    func isUnlocked(accountId: Int64, accountPeerId: EnginePeer.Id) -> Bool { fixtureUnlockedForRecovery }
    func isExplicitlyRevealed(accountId: Int64, accountPeerId: EnginePeer.Id) -> Bool { fixtureRevealedForRecovery }
    func authorizationGeneration(accountId: Int64, accountPeerId: EnginePeer.Id) -> UInt64? {
        return self.accountId == accountId && self.accountPeerId == accountPeerId ? self.authorizationGeneration : nil
    }
    func unlock(accountId: Int64, accountPeerId: EnginePeer.Id, generation: UInt64) -> Bool {
        guard authorizationGeneration(accountId: accountId, accountPeerId: accountPeerId) == generation else { return false }
        unlockCount += 1
        return true
    }
    func beginSuppressBackgroundRelock(accountId: Int64, accountPeerId: EnginePeer.Id, generation: UInt64) -> Bool {
        guard authorizationGeneration(accountId: accountId, accountPeerId: accountPeerId) == generation else { return false }
        suppressCount += 1
        return true
    }
    func endSuppressBackgroundRelock(accountId: Int64, accountPeerId: EnginePeer.Id, generation: UInt64) {
        if authorizationGeneration(accountId: accountId, accountPeerId: accountPeerId) == generation {
            suppressCount = max(0, suppressCount - 1)
        }
    }
}
public enum ArchiveUnlockResult {
    case unlocked, cancelled, notProtected
}
struct Signal<Value, Error> {
    var value: Value? = nil
    var customStart: (((Value) -> Void)?, (() -> Void)?) -> Void = { _, completed in completed?() }
    var hasCustomStart = false
    func startStandalone(next: ((Value) -> Void)? = nil, completed: (() -> Void)? = nil) {
        if hasCustomStart { customStart(next,completed) } else { if let value { next?(value) }; completed?() }
    }
}
func deliverOnMainQueue<Value, Error>(_ signal: Signal<Value, Error>) -> Signal<Value, Error> { signal }
infix operator |>
func |><Value, Error, Result>(_ signal: Signal<Value, Error>, _ transform: (Signal<Value, Error>) -> Result) -> Result { transform(signal) }
enum LocalAuth {
    static var result: Bool? = true
    static var duringAuthentication: () -> Void = {}
    static func authenticateDeviceOwner(reason: String) -> Signal<Bool?, NoError> {
        duringAuthentication()
        return Signal(value: .some(result))
    }
    static func currentBiometricsDomainState() -> Data? { nil }
}
typealias NoError = Never
final class Queue {
    static var callbacks: [() -> Void] = []
    static func mainQueue() -> Queue { Queue() }
    func after(_ delay: Double, _ action: @escaping () -> Void) { Self.callbacks.append(action) }
    static func drain() {
        while !callbacks.isEmpty { callbacks.removeFirst()() }
    }
}
struct Strings {
    let Common_OK = "OK"
    let Common_Cancel = "Cancel"
    let Common_Done = "Done"
}
struct Presentation { let strings = Strings() }
struct PresentationValue {
    func with<T>(_ body: (Presentation) -> T) -> T { body(Presentation()) }
}
struct SharedContext { let currentPresentationData = PresentationValue() }
public enum EnginePeer { public typealias Id = Int64 }
extension Int64 { func toInt64() -> Int64 { self } }
func archivePasswordHash(_ value: String) -> String { "fingerprint:" + value }
enum SharePresentationBoundary { static var invalidations = 0; static func invalidate() { invalidations += 1 } }
// INSERT_PRODUCTION_PENDING_CREDENTIAL
struct AccountRecordId { let int64: Int64 = 1 }
struct Account { let id = AccountRecordId(); let peerId: EnginePeer.Id = 1 }
public typealias ViewController = Any
public final class AccountContext {
    let account = Account()
    let sharedContext = SharedContext()
    let engine = 0
}
enum ArchivePasswordKeychain {
    static var stored: String? = "password"
    static var backup: String? = "password"
    static var storeSucceeds = true
    static var indeterminatePreparedInstall = false
    static func store(password: String, peerId: Int64) -> Bool {
        guard storeSucceeds else { return false }
        stored = password
        return true
    }
    static func loadHash(peerId: Int64) -> String? { stored }
    static func definitelyAbsentForVisibleExport(peerId: Int64) -> Bool { stored == nil }
    static func prepareCredentialVerifier(password: String) -> String? { password }
    static func installPreparedCredentialVerifier(_ verifier: String, peerId: Int64, initialEnrollment: Bool) -> Bool {
        // The cross-process reservation must exist before any external credential side effect.
        precondition(archiveSettings.pendingCredential?.verifierFingerprint == archivePasswordHash(verifier))
        if indeterminatePreparedInstall {
            stored = "fixture-conflicting-verifier"
            return false
        }
        guard storeSucceeds, !initialEnrollment || stored == nil else { return false }
        stored = verifier
        return true
    }
    static func hasPassword(peerId: Int64) -> Bool { stored != nil }
    static func storeNewPassword(password: String, peerId: Int64) -> String? {
        guard stored == nil, storeSucceeds else { return nil }
        stored=password
        return password
    }
    static func noteBackupVerifier(_ value: String?, peerId: Int64) { backup = value }
    static var cooldown: Double = 0
    static var failures = 0
    static func remainingCooldown(peerId: Int64) -> Double { cooldown }
    static var matchCalls = 0
    static func matchesPassword(_ value: String, peerId: Int64) -> Bool {
        matchCalls += 1
        return value == stored || value == backup
    }
    static func clearFailureState(peerId: Int64) { failures = 0 }
    static func recordFailure(peerId: Int64) { failures += 1 }
    static func failureCount(peerId: Int64) -> Int { failures }
}
enum ArchiveLockLocalizedString {
    static let setTitle = "Set"
    static let setText = "Set password"
    static let individualChatSetupTitle = "Set Chat Password"
    static let individualChatSetupPrompt = "Set a password for this chat"
    static let continueAction = "Continue"
    static let passwordPlaceholder = "Password"
    static let confirmTitle = "Confirm"
    static let confirmText = "Confirm password"
    static let storageError = "Storage failed"
    static let passwordsDoNotMatch = "Mismatch"
    static let lostReset = "Reset"
    static let lostReason = "Reason"
    static let enterTitle = "Enter"
    static let changeCurrentText = "Current password"
    static func tooManyAttempts(seconds: Int) -> String { "Cooldown" }
    static func incorrectPassword(attemptsLeft: Int) -> String { "Incorrect" }
}
struct ChatArchiveSettings: Equatable {
    var isPasswordConfigured = true
    var legacyLockPasswordHash: String? = nil
    var passwordVerifier: String? = "password"
    var useBiometrics = false
    var locksArchive = true
    var locksSavedMessages = true
    var individuallyLockedPeers: Set<EnginePeer.Id> = []
    var protectionPresentationRevision: String? = nil
    var pendingCredential: ArchivePendingCredential? = nil
    var pendingCredentialRevision: String? { pendingCredential?.revision }
    func clearingLegacyPasswordHash() -> Self { self }
    func withUpdatedIsPasswordConfigured(_ value: Bool) -> Self {
        var result = self; result.isPasswordConfigured = value; return result
    }
    func withUpdatedPasswordVerifier(_ value: String?) -> Self {
        var result = self; result.passwordVerifier = value; return result
    }
    func withUpdatedBiometricsDomainState(_ value: Data?) -> Self { self }
    func withUpdatedIndividualLock(_ peer: EnginePeer.Id, locked: Bool) -> Self {
        var result = self
        if locked {
            result.individuallyLockedPeers.insert(peer)
        } else {
            result.individuallyLockedPeers.remove(peer)
        }
        return result
    }
    // INSERT_PRODUCTION_TARGET_NORMALIZATION
}
var archiveSettings = ChatArchiveSettings()
var delayArchiveWrites = false
var pendingArchiveWrites: [() -> Void] = []
func updateChatArchiveSettings(engine: Int, _ update: @escaping (ChatArchiveSettings) -> ChatArchiveSettings) -> Signal<Bool, NoError> {
    if delayArchiveWrites {
        return Signal(customStart: { next, completed in
            pendingArchiveWrites.append {
                archiveSettings = update(archiveSettings)
                next?(true); completed?()
            }
        }, hasCustomStart: true)
    }
    archiveSettings = update(archiveSettings)
    return Signal(value: true)
}
var delayCredentialReservation = false
var pendingCredentialReservations: [() -> Void] = []
func writeArchiveCredentialMirror(context: AccountContext, confirmed: ChatArchiveSettings, update: @escaping (ChatArchiveSettings) -> ChatArchiveSettings) -> Signal<Bool, NoError> {
    guard archiveSettings == confirmed else { return Signal(value: false) }
    let result = update(archiveSettings)
    if confirmed.pendingCredential == nil && result.pendingCredential != nil {
        if delayCredentialReservation {
            return Signal(customStart: { next, completed in
                pendingCredentialReservations.append {
                    guard archiveSettings == confirmed else { next?(false); completed?(); return }
                    archiveSettings = result; next?(true); completed?()
                }
            }, hasCustomStart: true)
        }
        archiveSettings = result
        return Signal(value: true)
    }
    if confirmed.pendingCredential != nil, result.pendingCredential == nil,
       result.protectionPresentationRevision != confirmed.pendingCredentialRevision {
        archiveSettings = result
        return Signal(value: true) // Exact no-write reservation cleanup.
    }
    return updateChatArchiveSettings(engine: context.engine, update)
}
// Presentation stubs only. The actual account-scoped fence is compiled and
// exercised separately by ArchiveSessionTests.
enum ArchiveProtectionPresentationFence {
    struct Ticket { let revision: String; let previous: String?; let accountId: Int64; let peerId: EnginePeer.Id; let generation: UInt64 }
    static var active: String?
    static func begin(accountId: Int64, accountPeerId: EnginePeer.Id, generation: UInt64, requiresLocked: Bool = true) -> Ticket? {
        guard ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: accountPeerId)==generation else { return nil }
        let ticket=Ticket(revision: UUID().uuidString, previous: active, accountId: accountId, peerId: accountPeerId, generation: generation)
        active=ticket.revision
        return ticket
    }
    @discardableResult static func markDurablyCommitted(_ ticket: Ticket) -> Bool {
        return active == ticket.revision && ArchiveLockSession.shared.authorizationGeneration(accountId: ticket.accountId, accountPeerId: ticket.peerId) == ticket.generation
    }
    @discardableResult static func recordRecoveredDurableLockedReceipt(accountId: Int64, accountPeerId: EnginePeer.Id, generation: UInt64, storedRevision: String) -> Bool {
        active == storedRevision && ArchiveLockSession.shared.authorizationGeneration(accountId: accountId, accountPeerId: accountPeerId) == generation
    }
    static func rollbackFailedWrite(_ ticket: Ticket) {
        if active==ticket.revision { active=ticket.previous }
    }
}
var unreadableProtectionSettings = false
var delayProtectionSettings = false
var pendingProtectionReads: [() -> Void] = []
func readArchiveProtectionSettingsForConfirmation(context: AccountContext, completion: @escaping (ChatArchiveSettings?) -> Void) {
    let answer = { completion(unreadableProtectionSettings ? nil : archiveSettings) }
    if delayProtectionSettings { pendingProtectionReads.append(answer) } else { answer() }
}
var commitCovers = 0
var unavailableCommitCover = false
weak var lastCommitCover: ArchiveProtectionCommitCover?
struct ArchiveConfirmedScreenPolicy {}
func readConfirmedArchiveClosePolicy(context: AccountContext, expectedRevision: String?, allowRemoved: Bool, completion: @escaping (ArchiveConfirmedScreenPolicy?) -> Void) {
    completion(archiveSettings.isPasswordConfigured && archiveSettings.protectionPresentationRevision == expectedRevision ? ArchiveConfirmedScreenPolicy() : nil)
}
final class ArchiveProtectionCommitCover {
    private var held = true
    private var retired = false
    private var retirement: (() -> Void)?
    private var recovery: (() -> Void)?
    init() { commitCovers += 1 }
    var isHeld: Bool { held }
    var hasRecovery: Bool { recovery != nil }
    func release() {
        if held { held = false; commitCovers -= 1; retirement = nil; recovery = nil }
    }
    func watchPendingRetirement(_ action: (() -> Void)?) { retirement = action }
    func clearRecoveryAction() { recovery = nil }
    func waitForRecovery(_ action: @escaping () -> Void) { if held { recovery = action } }
    func originalAccountRetired(accountId: Int64, accountPeerId: EnginePeer.Id) -> Bool { retired }
    func simulateRetiredRoot() { retired = true; retirement?() }
    func simulateRetry() { let action = recovery; recovery = nil; action?() }
}
func beginArchiveProtectionCommitCover(context: AccountContext) -> ArchiveProtectionCommitCover? {
    if unavailableCommitCover { return nil }
    let cover = ArchiveProtectionCommitCover()
    lastCommitCover = cover
    return cover
}
// Only the native navigation boundary is mocked; success and cover lifetime
// remain decisions in extracted production enrollment/change code.
var protectedCloseReceipts: [String?] = []
var delayProtectedClose = false
var pendingProtectedCloses: [() -> Void] = []
func closeArchiveProtectedPresentationAfterCommit(context: AccountContext, expectedRevision: String?, expectedGeneration: UInt64, cover: ArchiveProtectionCommitCover) {
    // The actual helper is a no-op after a positively verified old root's
    // owned lease was retired while its mirror transaction was pending.
    guard cover.isHeld else { return }
    precondition(commitCovers > 0, "A persisted password may not expose old protected UI before close")
    precondition(archiveSettings.isPasswordConfigured)
    precondition(expectedRevision == archiveSettings.protectionPresentationRevision)
    protectedCloseReceipts.append(expectedRevision)
    if expectedGeneration != ArchiveLockSession.shared.authorizationGeneration || delayProtectedClose {
        // Stale callbacks cannot release until a separately proved retirement.
        pendingProtectedCloses.append(cover.release)
    } else {
        cover.release()
    }
}
func alignKeepArchivedUnmutedIfNeeded(context: AccountContext) {}
func clearStaleArchiveNotifications(context: AccountContext) {}
var presented: [UIAlertController] = []
// The full-screen lock (ArchiveUnlockScreen.swift) is simulated the same way: the screen only collects text and shows
// what the prompt logic tells it; every decision is in the extracted code.
final class ArchiveUnlockScreen {
    enum Subject { case archive, savedMessages, hiddenAccount }
    var submit: ((String) -> Void)?
    var cancel: (() -> Void)?
    var resetOwner: (() -> Void)?
    let subject: Subject
    let hasReset: Bool
    var messages: [String] = []
    var closed = false
    init(context: AccountContext, subject: Subject, message: String?, confirmTitle: String, resetTitle: String?) {
        self.subject = subject
        self.hasReset = resetTitle != nil
    }
    func showMessage(_ text: String, isError: Bool) { messages.append(text) }
    func close() { closed = true; presentedScreens.removeAll(where: { $0 === self }) }
    // The Close button, or anything else that dismisses the screen.
    func userClosed() { presentedScreens.removeAll(where: { $0 === self }); cancel?() }
}
var presentedScreens: [ArchiveUnlockScreen] = []
var screenHostAvailable = true
func presentArchiveUnlockScreen(context: AccountContext, screen: ArchiveUnlockScreen, onUnavailableHost: @escaping () -> Void) {
    if screenHostAvailable { presentedScreens.append(screen) } else { onUnavailableHost() }
}
func presentUIAlert(context: AccountContext, alert: UIAlertController, onUnavailableHost: @escaping () -> Void) { presented.append(alert) }

// UIKit keeps the alert alive while its action handler runs, then dismisses it.
func submit(_ text: String, cancel: Bool = false) {
    let alert = presented.removeLast()
    alert.textFields?.first?.text = text
    alert.actions[cancel ? 0 : 1].invoke()
}

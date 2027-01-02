import pathlib
import subprocess
import tempfile

root = pathlib.Path(__file__).resolve().parents[2]
source = (root / 'submodules/ChatListUI/Sources/ArchiveLockHelpers.swift').read_text(encoding='utf-8')
start = source.index('private var activePasswordPrompts:')
end = source.index('\nprivate var archiveAlertThemeSubscriptionKey:', start)
fixtures = (root / 'Tests/ArchiveLock/PasswordFlowFixtures.swift').read_text(encoding='utf-8')
# Exercise the exact production target normalizer in the extracted setup
# flow, not a mock that would let both targets remain off.
settings_source = (root / 'submodules/TelegramUIPreferences/Sources/ChatArchiveSettings.swift').read_text(encoding='utf-8')
target_start = settings_source.index('    public func withUpdatedLockTargets(')
target_end = settings_source.index('    public func withUpdatedIndividualLock(', target_start)
assert fixtures.count('// INSERT_PRODUCTION_TARGET_NORMALIZATION') == 1
fixtures = fixtures.replace('    // INSERT_PRODUCTION_TARGET_NORMALIZATION', settings_source[target_start:target_end].replace('public func', 'func', 1).rstrip())
pending_start = settings_source.index('public struct ArchivePendingCredential')
pending_end = settings_source.index('public struct ChatArchiveSettings', pending_start)
fixtures = fixtures.replace('// INSERT_PRODUCTION_PENDING_CREDENTIAL', settings_source[pending_start:pending_end].replace('public ', ''))
# Compile the real replacement and persistence code rather than an always-successful stub.
replacement_start = source.index('private var archiveCredentialReservationsInFlight:')
replacement_end = source.index('/// Recovery for a password', replacement_start)
change_start = source.index('public func changeArchivePassword(')
change_end = source.index('/// Toggle per-account Face ID', change_start)
tests = '''
let context = AccountContext()
var successes = 0
var cancelled = 0
var writes = 0
var storeSucceeds = false
presentArchivePasswordAlert(context: context, title: "Set", message: nil, confirmTitle: "Next", verifyPassword: false, onSuccess: { successes += 1 }, onCancel: { cancelled += 1 }, capturePassword: { _ in
    writes += 1
    return storeSucceeds
})
var duplicateCancelled = 0
presentArchivePasswordAlert(context: context, title: "Duplicate", message: nil, confirmTitle: "Next", verifyPassword: false, onSuccess: { preconditionFailure("Duplicate prompt unexpectedly succeeded") }, onCancel: { duplicateCancelled += 1 })
precondition(duplicateCancelled == 1 && presented.count == 1)
precondition(presented.last?.textFields?.first?.isSecureTextEntry == true)
precondition(presented.last?.textFields?.first?.accessibilityLabel == ArchiveLockLocalizedString.passwordPlaceholder)
precondition(presented.last?.textFields?.first?.accessibilityIdentifier == "archive.password.input")
weak var firstPrompt = presented.last
submit("password")
precondition(firstPrompt == nil, "Password prompt retained by its action")
Queue.drain()
precondition(presented.last?.textFields?.first?.isSecureTextEntry == true)
precondition(presented.last?.textFields?.first?.accessibilityLabel == ArchiveLockLocalizedString.passwordPlaceholder)
precondition(presented.last?.textFields?.first?.accessibilityIdentifier == "archive.password.confirm")
weak var firstConfirmation = presented.last
submit("password")
precondition(firstConfirmation == nil, "Confirmation retained by its action")
Queue.drain()
precondition(writes == 1 && successes == 0 && cancelled == 0)
precondition(presented.last?.message == ArchiveLockLocalizedString.storageError)
storeSucceeds = true
submit("password"); Queue.drain(); submit("password"); Queue.drain()
precondition(writes == 2 && successes == 1 && cancelled == 0 && presented.isEmpty)

for _ in 0..<20 {
    presentArchivePasswordAlert(context: context, title: "Set", message: nil, confirmTitle: "Next", verifyPassword: false, onSuccess: { successes += 1 }, onCancel: { cancelled += 1 }, capturePassword: { _ in writes += 1; return true })
    submit("password"); Queue.drain()
    weak var confirmation = presented.last
    submit("different"); Queue.drain()
    precondition(confirmation == nil)
    precondition(presented.last?.message == ArchiveLockLocalizedString.passwordsDoNotMatch)
    submit("", cancel: true); Queue.drain()
}
precondition(writes == 2 && successes == 1 && cancelled == 20)
precondition(presented.isEmpty && Queue.callbacks.isEmpty)
func beginOwnerReset() {
    presentArchivePasswordAlert(context: context, title: "Unlock", message: nil, confirmTitle: "Unlock", verifyPassword: true, onSuccess: { successes += 1 }, onCancel: { cancelled += 1 }, allowOwnerReset: true)
    let alert = presented.removeLast()
    precondition(alert.actions.count == 3)
    alert.actions[2].invoke()
}
func expectOldProtection() {
    precondition(ArchivePasswordKeychain.stored == "password")
    precondition(ArchivePasswordKeychain.backup == "password")
    precondition(archiveSettings.isPasswordConfigured && archiveSettings.passwordVerifier == "password")
}
let successesBeforeReset = successes
var expectedCancellations = cancelled
for authResult in [false, nil] as [Bool?] {
    LocalAuth.result = authResult
    beginOwnerReset()
    expectedCancellations += 1
    precondition(cancelled == expectedCancellations && successes == successesBeforeReset)
    precondition(presented.isEmpty && activePasswordPrompts.isEmpty)
    expectOldProtection()
}
LocalAuth.result = true
LocalAuth.duringAuthentication = { ArchiveLockSession.shared.authorizationGeneration += 1 }
beginOwnerReset()
expectedCancellations += 1
precondition(cancelled == expectedCancellations && presented.isEmpty)
expectOldProtection()
LocalAuth.duringAuthentication = {}

beginOwnerReset()
precondition(presented.count == 1, "Owner reset must actually present the new-password prompt")
expectOldProtection()
submit("", cancel: true)
expectedCancellations += 1
precondition(cancelled == expectedCancellations && activePasswordPrompts.isEmpty)
expectOldProtection()

beginOwnerReset()
submit("new-password"); Queue.drain()
submit("", cancel: true)
expectedCancellations += 1
precondition(cancelled == expectedCancellations && activePasswordPrompts.isEmpty)
expectOldProtection()

ArchivePasswordKeychain.storeSucceeds = false
beginOwnerReset()
submit("new-password"); Queue.drain(); submit("new-password"); Queue.drain()
precondition(presented.last?.message == ArchiveLockLocalizedString.storageError)
expectOldProtection()
precondition(successes == successesBeforeReset && cancelled == expectedCancellations)
ArchivePasswordKeychain.storeSucceeds = true
submit("new-password"); Queue.drain(); submit("new-password"); Queue.drain()
precondition(successes == successesBeforeReset + 1 && cancelled == expectedCancellations)
precondition(ArchivePasswordKeychain.stored == "new-password")
precondition(ArchivePasswordKeychain.backup == "new-password")
precondition(archiveSettings.isPasswordConfigured && archiveSettings.passwordVerifier == "new-password")
precondition(!ArchivePasswordKeychain.matchesPassword("password", peerId: 1))
precondition(presented.isEmpty && activePasswordPrompts.isEmpty)
print("Owner reset: rejected/stale authentication, cancellation, persistence failure/retry and replacement: passed")

// Admission is asynchronous and must precede any Keychain checker (which
// can restore a backup verifier). Stale/cancelled results do not get a retry.
var admissionCallbacks: [(Bool) -> Void] = []
var admittedSuccesses = 0
var admittedCancels = 0
func beginAdmissionScreen() -> ArchiveUnlockScreen {
    presentArchivePasswordAlert(context: context, title: "Unlock", message: nil, confirmTitle: "Unlock", verifyPassword: true,
        onSuccess: { admittedSuccesses += 1 }, onCancel: { admittedCancels += 1 }, fullScreenSubject: .archive,
        passwordVerificationAdmission: { answer in admissionCallbacks.append(answer) })
    return presentedScreens.last!
}
let initialMatchCount = ArchivePasswordKeychain.matchCalls
let rejectedScreen = beginAdmissionScreen()
rejectedScreen.submit?("new-password"); rejectedScreen.submit?("new-password")
precondition(admissionCallbacks.count == 1 && ArchivePasswordKeychain.matchCalls == initialMatchCount, "No duplicate or premature credential check")
admissionCallbacks.removeFirst()(false)
precondition(rejectedScreen.closed && admittedCancels == 1 && admittedSuccesses == 0)
precondition(ArchivePasswordKeychain.matchCalls == initialMatchCount && activePasswordPrompts.isEmpty)
let cancelledScreen = beginAdmissionScreen()
cancelledScreen.submit?("new-password"); cancelledScreen.userClosed()
admissionCallbacks.removeFirst()(true)
precondition(admittedCancels == 2 && admittedSuccesses == 0 && ArchivePasswordKeychain.matchCalls == initialMatchCount)
let admittedScreen = beginAdmissionScreen()
admittedScreen.submit?("new-password")
admissionCallbacks.removeFirst()(true)
precondition(admittedScreen.closed && admittedSuccesses == 1 && ArchivePasswordKeychain.matchCalls == initialMatchCount + 1)
precondition(activePasswordPrompts.isEmpty && presentedScreens.isEmpty)
print("Async credential admission: duplicate, stale and cancelled proof rejected before Keychain: passed")

// Full-screen unlock (scenes 27, 53): one screen across wrong attempts, the Keychain limit before every attempt,
// exactly one terminal result, and the single-flight entry released on every way out.
ArchivePasswordKeychain.failures = 0
var screenSuccesses = 0
var screenCancels = 0
func openScreen(_ subject: ArchiveUnlockScreen.Subject = .archive, reset: Bool = true) -> ArchiveUnlockScreen {
    presentArchivePasswordAlert(context: context, title: "Unlock", message: nil, confirmTitle: "Unlock", verifyPassword: true, onSuccess: { screenSuccesses += 1 }, onCancel: { screenCancels += 1 }, allowOwnerReset: reset, fullScreenSubject: subject)
    precondition(presented.isEmpty, "The unlock must not fall back to an alert")
    return presentedScreens.last!
}
var screen = openScreen()
precondition(screen.subject == .archive && screen.hasReset && presentedScreens.count == 1)
var duplicate = 0
presentArchivePasswordAlert(context: context, title: "Unlock", message: nil, confirmTitle: "Unlock", verifyPassword: true, onSuccess: { preconditionFailure() }, onCancel: { duplicate += 1 }, fullScreenSubject: .archive)
precondition(duplicate == 1 && presentedScreens.count == 1, "A second unlock while the screen is up is cancelled at once")
screen.submit?("wrong")
precondition(ArchivePasswordKeychain.failures == 1 && screen.messages.last == "Incorrect" && !screen.closed && presentedScreens.count == 1)
ArchivePasswordKeychain.cooldown = 30
screen.submit?("new-password")
precondition(screen.messages.last == "Cooldown" && screenSuccesses == 0, "No password is checked during the cooldown")
precondition(ArchivePasswordKeychain.failures == 1)
ArchivePasswordKeychain.cooldown = 0
screen.submit?("  new-password ")
precondition(screen.closed && screenSuccesses == 1 && screenCancels == 0 && ArchivePasswordKeychain.failures == 0)
precondition(activePasswordPrompts.isEmpty && presentedScreens.isEmpty)
screen.submit?("new-password"); screen.cancel?()
precondition(screenSuccesses == 1 && screenCancels == 0, "A finished screen reports nothing more")

for _ in 0..<20 {
    let s = openScreen(.savedMessages, reset: false)
    precondition(s.subject == .savedMessages && !s.hasReset)
    s.submit?("wrong")
    s.userClosed()
    s.cancel?()
    precondition(activePasswordPrompts.isEmpty && presentedScreens.isEmpty)
}
precondition(screenCancels == 20 && screenSuccesses == 1)
ArchivePasswordKeychain.failures = 0

ArchivePasswordKeychain.cooldown = 10
screen = openScreen(.hiddenAccount)
precondition(screen.messages == ["Cooldown"], "A standing cooldown is shown as soon as the screen opens")
screen.userClosed()
ArchivePasswordKeychain.cooldown = 0
precondition(screenCancels == 21 && activePasswordPrompts.isEmpty)

screenHostAvailable = false
presentArchivePasswordAlert(context: context, title: "Unlock", message: nil, confirmTitle: "Unlock", verifyPassword: true, onSuccess: { preconditionFailure() }, onCancel: { screenCancels += 1 }, fullScreenSubject: .archive)
precondition(screenCancels == 22 && activePasswordPrompts.isEmpty, "No host to present on is a cancellation")
screenHostAvailable = true

LocalAuth.result = false
screen = openScreen()
screen.resetOwner?()
precondition(screen.closed && screenCancels == 23 && activePasswordPrompts.isEmpty && presentedScreens.isEmpty, "A refused owner reset cancels")
LocalAuth.result = true
screen = openScreen()
screen.resetOwner?()
precondition(screen.closed && presented.count == 1, "An accepted owner reset continues with the new-password prompt")
submit("reset-password"); Queue.drain(); submit("reset-password"); Queue.drain()
precondition(screenSuccesses == 2 && screenCancels == 23 && activePasswordPrompts.isEmpty && presented.isEmpty)
precondition(ArchivePasswordKeychain.stored == "reset-password")
print("Full-screen unlock: wrong password, cooldown, success, close, 20 release cycles, no host and owner reset: passed")
print("Archive password persistence failure/retry, mismatches and 20 prompt release cycles: passed")

archiveSettings.isPasswordConfigured = false
archiveSettings.passwordVerifier = nil
archiveSettings.legacyLockPasswordHash = nil
ArchivePasswordKeychain.stored = nil
ArchivePasswordKeychain.backup = nil
let firstChat: EnginePeer.Id = 42
var firstChatLockSuccess = false
setArchivePassword(context: context, firstLockedPeer: firstChat, present: { _ in }, completion: { firstChatLockSuccess = $0 })
precondition(presented.last?.message == ArchiveLockLocalizedString.individualChatSetupPrompt)
submit("chat-password"); Queue.drain(); submit("chat-password"); Queue.drain()
precondition(firstChatLockSuccess && archiveSettings.isPasswordConfigured)
precondition(archiveSettings.individuallyLockedPeers == [firstChat])
precondition(!archiveSettings.locksArchive && !archiveSettings.locksSavedMessages)
print("First chat lock protects only the selected chat: passed")

// Actual extracted confirmation code: a rebind while the second secure prompt
// is visible cannot overwrite the old verifier or unlock the other account.
let mockSession = ArchiveLockSession.shared
let originalPassword = ArchivePasswordKeychain.stored
let originalUnlockCount = mockSession.unlockCount
var staleResult: Bool? = nil
setArchivePassword(context: context, expectedGeneration: mockSession.authorizationGeneration, present: { _ in }, completion: { staleResult = $0 })
submit("obsolete-password"); Queue.drain()
mockSession.accountId = 2
mockSession.authorizationGeneration += 1
submit("obsolete-password"); Queue.drain()
precondition(staleResult == false && ArchivePasswordKeychain.stored == originalPassword)
precondition(mockSession.unlockCount == originalUnlockCount && activePasswordPrompts.isEmpty)
mockSession.accountId = 1
mockSession.authorizationGeneration += 1

// Management-mode password replacement authenticates without opening other
// private chats in the process session.
var managementResult = false
setArchivePassword(context: context, expectedGeneration: mockSession.authorizationGeneration, unlockSession: false, requiresUnconfigured: false, present: { _ in }, completion: { managementResult = $0 })
submit("management-password"); Queue.drain(); submit("management-password"); Queue.drain()
precondition(managementResult && ArchivePasswordKeychain.stored == "management-password")
precondition(archiveSettings.individuallyLockedPeers == [firstChat] && !archiveSettings.locksArchive && !archiveSettings.locksSavedMessages, "Owner replacement must preserve an existing individual-only scope")
precondition(mockSession.unlockCount == originalUnlockCount)
print("Obsolete confirmation cannot write/unlock; management-only proof does not open session: passed")

// Actual extracted flow with an intentionally deferred durable transaction.
// The UI is already covered when Done returns, and success must not be sent
// before durable receipt/targets. A stale account cannot acquire unlock.
archiveSettings = ChatArchiveSettings(isPasswordConfigured: false, passwordVerifier: nil)
ArchivePasswordKeychain.stored = nil
ArchivePasswordKeychain.backup = nil
let priorFence = ArchiveProtectionPresentationFence.active
delayArchiveWrites = true
var delayedResult: Bool? = nil
setArchivePassword(context: context, expectedGeneration: mockSession.authorizationGeneration, unlockSession: false, present: { _ in }, completion: { delayedResult = $0 })
submit("delayed-password"); Queue.drain(); submit("delayed-password"); Queue.drain()
precondition(delayedResult == nil && pendingArchiveWrites.count == 1 && commitCovers == 1)
precondition(ArchiveProtectionPresentationFence.active != priorFence && ArchivePasswordKeychain.stored == "delayed-password")
precondition(!archiveSettings.isPasswordConfigured && archiveSettings.protectionPresentationRevision == nil)
let revision = ArchiveProtectionPresentationFence.active
mockSession.accountId = 2
mockSession.authorizationGeneration += 1
pendingArchiveWrites.removeFirst()()
precondition(delayedResult == false && commitCovers == 1 && pendingProtectedCloses.count == 1)
pendingProtectedCloses.removeFirst()() // native retirement proof, not the stale callback
precondition(commitCovers == 0)
precondition(archiveSettings.isPasswordConfigured && archiveSettings.protectionPresentationRevision == revision)
precondition(ArchiveProtectionPresentationFence.active == revision && mockSession.unlockCount == originalUnlockCount)
mockSession.accountId = 1
mockSession.authorizationGeneration += 1
delayArchiveWrites = false
ArchivePasswordKeychain.storeSucceeds = false
var failedResult: Bool? = nil
setArchivePassword(context: context, expectedGeneration: mockSession.authorizationGeneration, unlockSession: false, requiresUnconfigured: false, present: { _ in }, completion: { failedResult = $0 })
submit("failed-password"); Queue.drain(); submit("failed-password"); Queue.drain()
precondition(ArchiveProtectionPresentationFence.active == revision && commitCovers == 0)
precondition(archiveSettings.protectionPresentationRevision == revision && ArchivePasswordKeychain.stored == "delayed-password")
submit("", cancel: true); Queue.drain()
precondition(failedResult == false)
ArchivePasswordKeychain.storeSucceeds = true

// An initial dialog can become obsolete while open. A durable mirror remains
// authoritative even when Keychain is missing, and a duplicate Keychain item
// cannot be replaced by the additive-only enrollment operation.
func rejectedInitialSetup() {
    var result: Bool? = nil
    let previous = ArchiveProtectionPresentationFence.active
    let stored = ArchivePasswordKeychain.stored
    let previousRevision = archiveSettings.protectionPresentationRevision
    setArchivePassword(context: context, firstLockedPeer: EnginePeer.Id(812), expectedGeneration: mockSession.authorizationGeneration, unlockSession: false, present: { _ in }, completion: { result = $0 })
    submit("obsolete-setup"); Queue.drain(); submit("obsolete-setup"); Queue.drain()
    precondition(ArchiveProtectionPresentationFence.active == previous && commitCovers == 0)
    precondition(ArchivePasswordKeychain.stored == stored && archiveSettings.protectionPresentationRevision == previousRevision)
    submit("", cancel: true); Queue.drain()
    precondition(result == false)
}
ArchivePasswordKeychain.stored = nil
archiveSettings.isPasswordConfigured = true
archiveSettings.passwordVerifier = "old-verifier"
rejectedInitialSetup()
archiveSettings.isPasswordConfigured = false
archiveSettings.passwordVerifier = nil
ArchivePasswordKeychain.stored = "other-established-password"
rejectedInitialSetup()
ArchivePasswordKeychain.stored = nil
unreadableProtectionSettings = true
rejectedInitialSetup()
unreadableProtectionSettings = false
unavailableCommitCover = true
rejectedInitialSetup()
unavailableCommitCover = false
var preReadStale: Bool? = nil
delayProtectionSettings = true
let beforeReadFence = ArchiveProtectionPresentationFence.active
setArchivePassword(context: context, expectedGeneration: mockSession.authorizationGeneration, unlockSession: false, present: { _ in }, completion: { preReadStale = $0 })
submit("stale-read"); Queue.drain(); submit("stale-read"); Queue.drain()
precondition(preReadStale == nil && commitCovers == 1 && pendingProtectionReads.count == 1 && ArchivePasswordKeychain.stored == nil)
mockSession.accountId = 2
mockSession.authorizationGeneration += 1
pendingProtectionReads.removeFirst()()
precondition(preReadStale == false && commitCovers == 0 && ArchivePasswordKeychain.stored == nil)
precondition(ArchiveProtectionPresentationFence.active == beforeReadFence && activePasswordPrompts.isEmpty)
mockSession.accountId = 1
mockSession.authorizationGeneration += 1
delayProtectionSettings = false
// A root can retire before either asynchronous stage returns. Neither
// retirement nor the bounded mirror timeout may replay a credential write.
archiveSettings=ChatArchiveSettings(isPasswordConfigured:false,passwordVerifier:nil)
ArchivePasswordKeychain.stored=nil
ArchivePasswordKeychain.backup=nil
var preRetireResults:[Bool]=[]
delayProtectionSettings=true
setArchivePassword(context:context,expectedGeneration:mockSession.authorizationGeneration,unlockSession:false,present:{_ in},completion:{preRetireResults.append($0)})
submit("not-written");Queue.drain();submit("not-written");Queue.drain()
precondition(commitCovers == 1 && pendingProtectionReads.count == 1 && ArchivePasswordKeychain.stored == nil)
mockSession.accountId=2;mockSession.authorizationGeneration += 1
lastCommitCover?.simulateRetiredRoot()
precondition(commitCovers == 0 && preRetireResults == [false])
pendingProtectionReads.removeFirst()()
precondition(preRetireResults == [false] && ArchivePasswordKeychain.stored == nil)
mockSession.accountId=1;mockSession.authorizationGeneration += 1
delayProtectionSettings=false
delayArchiveWrites=true
var postRetireResults:[Bool]=[]
setArchivePassword(context:context,expectedGeneration:mockSession.authorizationGeneration,unlockSession:false,present:{_ in},completion:{postRetireResults.append($0)})
submit("write-once");Queue.drain();submit("write-once");Queue.drain()
precondition(commitCovers == 1 && pendingArchiveWrites.count == 1 && ArchivePasswordKeychain.stored == "write-once")
precondition(lastCommitCover?.hasRecovery == true && postRetireResults.isEmpty)
lastCommitCover?.simulateRetry()
precondition(commitCovers == 1 && pendingArchiveWrites.count == 1 && postRetireResults.isEmpty)
mockSession.accountId=2;mockSession.authorizationGeneration += 1
lastCommitCover?.simulateRetiredRoot()
precondition(commitCovers == 0 && postRetireResults == [false] && pendingArchiveWrites.count == 1)
pendingArchiveWrites.removeFirst()()
precondition(archiveSettings.isPasswordConfigured && ArchivePasswordKeychain.stored == "write-once" && postRetireResults == [false])
mockSession.accountId=1;mockSession.authorizationGeneration += 1
delayArchiveWrites=false
print("Pending read retirement cancels only before Keychain; pending mirror retry/retirement preserves one durable write and one terminal result: passed")
print("Credential confirmation waits for durable policy; exact presentation fence survives account switch and rolls back storage failure: passed")

// Start with the actual retained target flags left by removing the first
// individual-only lock (removal clears verifier/peers, not standard flags).
// The real native scenario separately drives authenticated removal, then
// generic enrollment; here exercise every prior target choice deterministically.
for (oldArchive, oldSaved, expectedArchive, expectedSaved) in [
    (false, false, true, false), (true, false, true, false),
    (false, true, false, true), (true, true, true, true)
] {
    archiveSettings = ChatArchiveSettings(isPasswordConfigured: false, passwordVerifier: nil, locksArchive: oldArchive, locksSavedMessages: oldSaved)
    ArchivePasswordKeychain.stored = nil
    ArchivePasswordKeychain.backup = nil
    var outcome: Bool? = nil
    setArchivePassword(context: context, expectedGeneration: mockSession.authorizationGeneration, unlockSession: false, present: { _ in }, completion: { outcome = $0 })
    submit("generic-password"); Queue.drain(); submit("generic-password"); Queue.drain()
    precondition(outcome == true && archiveSettings.isPasswordConfigured && archiveSettings.individuallyLockedPeers.isEmpty)
    precondition(archiveSettings.locksArchive == expectedArchive && archiveSettings.locksSavedMessages == expectedSaved, "Generic initial enrollment must protect Archive only when no prior target remains")
    precondition(archiveSettings.protectionPresentationRevision == ArchiveProtectionPresentationFence.active)
}
print("Fresh generic enrollment normalizes only an empty target set; valid prior scopes and existing individual/owner behavior preserved: passed")

// Actual recording repro: enroll from Archive settings while the existing
// protected destination still lives on the native navigation stack. The
// exact production default must not unlock; status success is durable, cover
// remains until the independently verified native close boundary completes.
archiveSettings = ChatArchiveSettings(isPasswordConfigured:false,passwordVerifier:nil)
ArchivePasswordKeychain.stored=nil
ArchivePasswordKeychain.backup=nil
let enrollmentUnlockCount=mockSession.unlockCount
delayProtectedClose=true
var settingsResult:Bool?=nil
setArchivePassword(context:context,unlockSession:false,requiresUnconfigured:true,closeProtectedScreensOnSuccess:true,present:{_ in},completion:{settingsResult=$0})
submit("settings-new");Queue.drain();submit("settings-new");Queue.drain()
precondition(settingsResult == true && archiveSettings.isPasswordConfigured && ArchivePasswordKeychain.stored == "settings-new")
precondition(mockSession.unlockCount == enrollmentUnlockCount, "Setting a password must not open Archive")
precondition(commitCovers == 1 && pendingProtectedCloses.count == 1)
precondition(protectedCloseReceipts.last! == archiveSettings.protectionPresentationRevision)
pendingProtectedCloses.removeFirst()()
precondition(commitCovers == 0)
delayProtectedClose=false

// A setting can only be closed/locked or authorized for recovery; inconsistent
// arguments must not present any password alert or write a credential.
var invalidClose:Bool?=nil
setArchivePassword(context:context,unlockSession:true,requiresUnconfigured:false,closeProtectedScreensOnSuccess:true,present:{_ in},completion:{invalidClose=$0})
precondition(invalidClose == false && presented.isEmpty && ArchivePasswordKeychain.stored == "settings-new")
var invalidEnrollment:Bool?=nil
setArchivePassword(context:context,unlockSession:true,requiresUnconfigured:true,present:{_ in},completion:{invalidEnrollment=$0})
precondition(invalidEnrollment == false && presented.isEmpty && ArchivePasswordKeychain.stored == "settings-new")


// Change uses exact same durable scoped verifier write only after proving the
// old password, leaves no old verifier valid, and does not unlock the Archive.
var changedResult:Bool?=nil
changeArchivePassword(context:context,present:{_ in},completion:{changedResult=$0})
submit("settings-new");Queue.drain()
submit("changed-new");Queue.drain();submit("changed-new");Queue.drain()
precondition(changedResult == true && ArchivePasswordKeychain.stored == "changed-new")
precondition(ArchivePasswordKeychain.backup == "changed-new" && !ArchivePasswordKeychain.matchesPassword("settings-new",peerId:1))
precondition(mockSession.unlockCount == enrollmentUnlockCount && commitCovers == 0)
var staleChange:Bool?=nil
changeArchivePassword(context:context,present:{_ in},completion:{staleChange=$0})
submit("changed-new")
mockSession.authorizationGeneration += 1
Queue.drain()
precondition(staleChange == false && presented.isEmpty && ArchivePasswordKeychain.stored == "changed-new")
print("Settings enrollment and authenticated change preserve locked session, exact receipt and cover; stale change denied: passed")

// Hold the reservation write before the Keychain side effect; its exact
// committed pending UUID is observable from another reader before install.
archiveSettings = ChatArchiveSettings(isPasswordConfigured:false,passwordVerifier:nil)
ArchivePasswordKeychain.stored = nil; ArchivePasswordKeychain.backup = nil
var pendingResult: Bool? = nil
delayCredentialReservation = true
setArchivePassword(context:context,expectedGeneration:mockSession.authorizationGeneration,unlockSession:false,present:{_ in},completion:{pendingResult=$0})
submit("reserved-only");Queue.drain();submit("reserved-only")
while pendingCredentialReservations.isEmpty && !Queue.callbacks.isEmpty { Queue.callbacks.removeFirst()() }
precondition(ArchivePasswordKeychain.stored == nil && pendingCredentialReservations.count == 1 && pendingResult == nil)
delayCredentialReservation = false
pendingCredentialReservations.removeFirst()()
Queue.drain()
precondition(ArchivePasswordKeychain.stored == "reserved-only" && archiveSettings.pendingCredentialRevision == nil && pendingResult == true)
print("Durable reservation precedes Keychain, exact mirror clears reservation: passed")

// Process-restart model: the registry is gone but durable intent and Keychain
// remain independently. Exact new fingerprint commits, exact old absence
// rolls back, and an unrelated verifier cannot clear the reservation.
var interrupted = ChatArchiveSettings(isPasswordConfigured:false,passwordVerifier:nil)
let interruptedPlan = ArchivePendingCredential(revision: UUID().uuidString, verifierFingerprint: archivePasswordHash("interrupted-new"), previousVerifierFingerprint:nil, previousKeychainAbsent:true, initialEnrollment:true, firstLockedPeerId:42, biometricsDomainState:nil)
interrupted.pendingCredential = interruptedPlan
archiveSettings = interrupted
ArchivePasswordKeychain.stored = "interrupted-new"
reconcileDurableArchiveCredential(context:context,settings:interrupted,generation:mockSession.authorizationGeneration,isCurrentRoot:{true})
precondition(archiveSettings.pendingCredentialRevision == nil && archiveSettings.isPasswordConfigured && archiveSettings.individuallyLockedPeers == [42])
precondition(!archiveSettings.locksArchive && !archiveSettings.locksSavedMessages)
archiveSettings = interrupted
ArchivePasswordKeychain.stored = nil
reconcileDurableArchiveCredential(context:context,settings:interrupted,generation:mockSession.authorizationGeneration,isCurrentRoot:{true})
precondition(archiveSettings.pendingCredentialRevision == nil && !archiveSettings.isPasswordConfigured)
archiveSettings = interrupted
ArchivePasswordKeychain.stored = "other-verifier"
reconcileDurableArchiveCredential(context:context,settings:interrupted,generation:mockSession.authorizationGeneration,isCurrentRoot:{true})
precondition(archiveSettings.pendingCredentialRevision == interruptedPlan.revision && !archiveSettings.isPasswordConfigured)
ArchivePasswordKeychain.stored = "interrupted-new"
reconcileDurableArchiveCredential(context:context,settings:interrupted,generation:mockSession.authorizationGeneration-1,isCurrentRoot:{true})
precondition(archiveSettings.pendingCredentialRevision == interruptedPlan.revision)
reconcileDurableArchiveCredential(context:context,settings:interrupted,generation:mockSession.authorizationGeneration,isCurrentRoot:{false})
precondition(archiveSettings.pendingCredentialRevision == interruptedPlan.revision)
print("Restart reconciliation: exact new/old, unknown, stale and detached owner gates passed")

// A failed OS return with neither the expected prepared verifier nor the
// provably unchanged prior item is ambiguous, not a safe marker rollback.
archiveSettings = ChatArchiveSettings(isPasswordConfigured:false,passwordVerifier:nil)
ArchivePasswordKeychain.stored = nil; ArchivePasswordKeychain.backup = nil
ArchivePasswordKeychain.indeterminatePreparedInstall = true
var unknownInstallResult: Bool?=nil
setArchivePassword(context:context,expectedGeneration:mockSession.authorizationGeneration,unlockSession:false,present:{_ in},completion:{unknownInstallResult=$0})
submit("unknown-install");Queue.drain();submit("unknown-install");Queue.drain()
precondition(archiveSettings.pendingCredentialRevision != nil && unknownInstallResult == nil)
precondition(commitCovers == 1 && lastCommitCover?.hasRecovery == true)
let uncertainRevision = archiveSettings.pendingCredentialRevision
lastCommitCover?.simulateRetry()
precondition(archiveSettings.pendingCredentialRevision == uncertainRevision && unknownInstallResult == nil && commitCovers == 1)
ArchivePasswordKeychain.indeterminatePreparedInstall = false
ArchivePasswordKeychain.stored = nil // actual old absence finally proven
lastCommitCover?.simulateRetry()
Queue.drain()
precondition(archiveSettings.pendingCredentialRevision == nil && !archiveSettings.isPasswordConfigured && commitCovers == 0 && unknownInstallResult != true)
print("Ambiguous failed Keychain result keeps exact marker and cover until proven old state: passed")

'''
with tempfile.TemporaryDirectory(prefix='archive-password-flow-') as tmp:
    path = pathlib.Path(tmp) / 'main.swift'
    path.write_text(fixtures + '\n' + source[start:end] + '\n' + source[replacement_start:replacement_end] + '\n' + source[change_start:change_end] + '\n' + tests, encoding='utf-8')
    subprocess.run(['swift', str(path)], check=True)

# Execute the exact durable CAS writer and the exact policy identity with a
# transaction/delivery fixture. A held main callback cannot delay either
# invalidation edge: the first precedes mutation and the second follows commit.
# This is a boundary-order witness, not SQLite or real Darwin IPC evidence.
writer_start = source.index("private func archiveProtectionIdentityMatches(")
writer_end = source.index("/// The credentials remain process-local", writer_start)
boundary_fixtures = r'''
import Foundation
typealias NoError = Never
typealias PeerId = Int64
struct ChatArchiveSettings: Equatable {
    var isPasswordConfigured = false
    var passwordVerifier: String? = nil
    var legacyLockPasswordHash: String? = nil
    var locksArchive = true
    var locksSavedMessages = true
    var individuallyLockedPeers: Set<Int64> = []
    var protectionPresentationRevision: String? = nil
    var pendingCredential: String? = nil
    var pendingCredentialRevision: String? { pendingCredential }
    static let `default` = ChatArchiveSettings()
}
var events: [String] = []
enum SharePresentationBoundary {
    static func invalidate() { events.append("invalidate") }
}
struct AuthorizedAccountState { let peerId: PeerId }
struct EnginePreferencesEntry {
    let value: ChatArchiveSettings?
    init(_ value: ChatArchiveSettings?) { self.value = value }
    func get<T>(_ type: T.Type) -> T? { value as? T }
}
enum ApplicationSpecificPreferencesKeys { static let chatArchiveSettings = 1 }
final class Transaction {
    var value: EnginePreferencesEntry?
    var state: Any = AuthorizedAccountState(peerId: 77)
    func getState() -> Any { state }
    func getPreferencesEntry(key: Int) -> EnginePreferencesEntry? { value }
    func updatePreferencesEntry(key: Int, _ f: (EnginePreferencesEntry?) -> EnginePreferencesEntry?) {
        events.append("mutate")
        value = f(value)
    }
}
struct Signal<T, E: Error> { let value: T }
infix operator |> : AdditionPrecedence
func |> <T, U>(value: T, f: (T) -> U) -> U { f(value) }
func map<T, U>(_ f: @escaping (T) -> U) -> (Signal<T, NoError>) -> Signal<U, NoError> {
    { signal in Signal(value: f(signal.value)) }
}
final class Postbox {
    let tx = Transaction()
    func transaction<T>(_ body: (Transaction) -> T) -> Signal<T, NoError> {
        events.append("begin")
        let result = body(tx)
        events.append("commit")
        return Signal(value: result)
    }
}
struct Account { let postbox = Postbox(); let peerId: PeerId = 77 }
final class AccountContext { let account = Account() }
'''
boundary_tests = r'''
let context2 = AccountContext()
var reserved2 = ChatArchiveSettings.default
reserved2.pendingCredential = "synthetic-uuid"
let result = writeArchiveCredentialMirror(context: context2, confirmed: .default) { _ in reserved2 }
var deliveredOnMain = false
let heldMain: () -> Void = { deliveredOnMain = result.value }
precondition(!deliveredOnMain)
precondition(events == ["begin", "invalidate", "mutate", "commit", "invalidate"])
precondition(context2.account.postbox.tx.value?.value?.pendingCredential == "synthetic-uuid")
heldMain()
precondition(deliveredOnMain)
events = []
let stale = writeArchiveCredentialMirror(context: context2, confirmed: .default) { _ in .default }
precondition(!stale.value && events == ["begin", "commit"])
precondition(context2.account.postbox.tx.value?.value?.pendingCredential == "synthetic-uuid")
events = []
context2.account.postbox.tx.state = AuthorizedAccountState(peerId: 88)
let wrongAccount = writeArchiveCredentialMirror(context: context2, confirmed: reserved2) { _ in .default }
precondition(!wrongAccount.value && events == ["begin", "commit"])
events = []
context2.account.postbox.tx.state = AuthorizedAccountState(peerId:77)
context2.account.postbox.tx.value = EnginePreferencesEntry(nil)
let malformed = writeArchiveCredentialMirror(context: context2, confirmed: .default) { _ in .default }
precondition(!malformed.value && events == ["begin", "commit"])
print("Exact CAS Share invalidation precedes mutate and follows commit, independent of held main callback; stale/wrong/malformed writer denied")
var lockedReceipt = ChatArchiveSettings.default
lockedReceipt.protectionPresentationRevision = "old"
precondition(lockedArchivePresentationRevisionMatches(lockedReceipt, expectedRevision: "old"))
precondition(!lockedArchivePresentationRevisionMatches(lockedReceipt, expectedRevision: "stale"))
lockedReceipt.pendingCredential = "new-reservation"
precondition(!lockedArchivePresentationRevisionMatches(lockedReceipt, expectedRevision: "old"))
print("Presentation-only receipt CAS refuses intervening durable credential reservation")
'''
with tempfile.TemporaryDirectory(prefix="archive-pending-boundary-") as directory:
    path = pathlib.Path(directory) / "main.swift"
    locked_match_start = source.index("private func lockedArchivePresentationRevisionMatches(")
    locked_match_end = source.index("/// Create a new opaque *presentation only* receipt", locked_match_start)
    path.write_text(boundary_fixtures + source[writer_start:writer_end] + source[locked_match_start:locked_match_end] + boundary_tests)
    subprocess.run(["swift", str(path)], check=True)

# Execute the exact root storage gate with controllable preference observation,
# fresh read completion and a retirement acknowledgement boundary. No UIKit or
# native mount is claimed; this catches premature lease release, default-on-
# corrupt, pre-read/old-root races, and missing pending recovery wiring.
gate_start = source.index("private func observeArchiveStorePresentationGate(")
gate_end = source.index("/// Retired windows may leave a durable-but-not-renderable receipt.", gate_start)
gate_fixtures = r'''
import Foundation
typealias NoError = Never
protocol Disposable { func dispose() }
final class ActionDisposable: Disposable {
    let action: () -> Void
    init(_ action: @escaping () -> Void) { self.action = action }
    func dispose() { action() }
}
infix operator |> : AdditionPrecedence
func |> <T,U>(value: T, f: (T)->U)->U { f(value) }
func deliverOnMainQueue<T>(_ stream: Stream<T>)->Stream<T> { stream }
final class Stream<T> {
    var value: T
    var subscriber: ((T)->Void)?
    init(_ value: T) { self.value = value }
    func startStrict(next: @escaping (T)->Void)->Disposable {
        self.subscriber=next
        next(value)
        return ActionDisposable { self.subscriber=nil }
    }
    func emit(_ value: T) { self.value=value; subscriber?(value) }
}
struct ChatArchiveSettings {
    var isPasswordConfigured=false
    var passwordVerifier: String?=nil
    var legacyLockPasswordHash: String?=nil
    var individuallyLockedPeers: Set<Int64>=[]
    var protectionPresentationRevision: String?=nil
    var pendingCredentialRevision: String?=nil
    static let `default`=ChatArchiveSettings()
}
struct Entry {
    let value: ChatArchiveSettings?
    init(_ value: ChatArchiveSettings?) { self.value=value }
    func get<T>(_ type: T.Type)->T? { value as? T }
}
enum ApplicationSpecificPreferencesKeys { static let chatArchiveSettings=1 }
enum TelegramEngine { enum EngineData { enum Item { enum Configuration {
    struct ApplicationSpecificPreference { let key: Int }
}}}}
final class EngineData {
    let stream=Stream<Entry?>(nil)
    func subscribe(_ value: TelegramEngine.EngineData.Item.Configuration.ApplicationSpecificPreference)->Stream<Entry?> { stream }
}
final class Engine { let data=EngineData() }
final class NavigationController {}
final class Window { var viewController: AnyObject?=NavigationController() }
final class SharedContext { let mainWindow: Window?=Window() }
struct RecordID { let int64:Int64=1 }
struct Account { let id=RecordID(); let peerId:Int64=7 }
final class AccountContext { let account=Account(); let sharedContext=SharedContext(); let engine=Engine() }
final class ArchiveLockSession {
    static let shared=ArchiveLockSession()
    func authorizationGeneration(accountId:Int64, accountPeerId:Int64)->UInt64? { 10 }
}
enum ArchivePasswordKeychain {
    static var absent=true
    static func definitelyAbsentForVisibleExport(peerId:Int64)->Bool { absent }
}
var archiveCredentialReservationsInFlight: [Int64:String]=[:]
var covers=0
var last: ArchiveProtectionCommitCover?
var closes=0
var reconciles=0
final class ArchiveProtectionCommitCover {
    private(set) var isHeld=true
    var retired=false
    var retirement:(()->Void)?
    var retry:(()->Void)?
    init(window:Window,root:NavigationController,context:AccountContext) { covers+=1; last=self }
    func release() { guard isHeld else{return}; isHeld=false; covers-=1; retirement=nil; retry=nil }
    func watchPendingRetirement(_ action:(()->Void)?) { retirement=action }
    func originalAccountRetired(accountId:Int64,accountPeerId:Int64)->Bool { retired }
    func waitForRecovery(_ action:@escaping ()->Void) { retry=action }
    func acknowledgeRetired() { retired=true; retirement?() }
    func retryNow() { let action=retry; retry=nil; action?() }
}
var reads:[(ChatArchiveSettings?)->Void]=[]
func readArchiveProtectionSettingsForConfirmation(context:AccountContext,completion:@escaping(ChatArchiveSettings?)->Void) { reads.append(completion) }
func reconcileDurableArchiveCredential(context:AccountContext,settings:ChatArchiveSettings,generation:UInt64,isCurrentRoot:@escaping()->Bool) { precondition(isCurrentRoot()); reconciles+=1 }
func closeArchiveProtectedPresentationAfterCommit(context:AccountContext,expectedRevision:String?,expectedGeneration:UInt64,cover:ArchiveProtectionCommitCover) {
    precondition(expectedGeneration == 10 && cover.isHeld)
    closes+=1
    cover.release()
}
'''
gate_tests = r'''
let gateContext=AccountContext()
var rootIsCurrent=true
let firstGate=observeArchiveStorePresentationGate(context:gateContext,isCurrentRoot:{rootIsCurrent})
precondition(covers==1 && reads.count==1) // cover exists before first authoritative read
reads.removeFirst()(.default)
precondition(covers==0)
gateContext.engine.data.stream.emit(Entry(nil)) // present but malformed
precondition(covers==1 && reads.count==1)
reads.removeFirst()(nil)
precondition(covers==1 && last?.retry != nil)
var repaired=ChatArchiveSettings.default
repaired.isPasswordConfigured=true
repaired.protectionPresentationRevision="repaired"
gateContext.engine.data.stream.emit(Entry(repaired))
reads.removeFirst()(repaired)
precondition(covers==0 && closes==1)
firstGate.dispose()

let coldPendingContext=AccountContext()
var pendingGate=ChatArchiveSettings.default
pendingGate.pendingCredentialRevision="pending"
coldPendingContext.engine.data.stream.value=Entry(pendingGate)
let cold=observeArchiveStorePresentationGate(context:coldPendingContext,isCurrentRoot:{true})
precondition(covers==1)
reads.removeFirst()(pendingGate)
precondition(covers==1 && reconciles==1)
coldPendingContext.engine.data.stream.emit(Entry(repaired))
reads.removeFirst()(repaired)
precondition(covers==0 && closes==2)
cold.dispose()

let lockedKeychainContext=AccountContext()
ArchivePasswordKeychain.absent=false
let locked=observeArchiveStorePresentationGate(context:lockedKeychainContext,isCurrentRoot:{true})
reads.removeFirst()(.default)
precondition(covers==1 && last?.retry != nil)
ArchivePasswordKeychain.absent=true
last?.retryNow()
reads.removeFirst()(.default)
precondition(covers==0)
locked.dispose()

let oldContext=AccountContext()
rootIsCurrent=true
let oldObserver=observeArchiveStorePresentationGate(context:oldContext,isCurrentRoot:{rootIsCurrent})
let oldCover=last!
rootIsCurrent=false
oldObserver.dispose()
precondition(oldCover.isHeld) // observer disposal is not retirement proof
oldCover.acknowledgeRetired()
precondition(covers==0)
let newContext=AccountContext()
let newGate=observeArchiveStorePresentationGate(context:newContext,isCurrentRoot:{true})
precondition(reads.count==2 && covers==1)
reads.removeFirst()(.default) // detached old transaction cannot release new gate
precondition(covers==1)
reads.removeFirst()(.default)
precondition(covers==0)
newGate.dispose()
print("Exact root storage gate: first frame, malformed repair, cold pending, inaccessible Keychain, retired root and stale reads passed")
'''
with tempfile.TemporaryDirectory(prefix="archive-root-storage-gate-") as directory:
    path=pathlib.Path(directory)/"main.swift"
    path.write_text(gate_fixtures+source[gate_start:gate_end]+gate_tests)
    subprocess.run(["swift",str(path)],check=True)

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
# Compile the real replacement and persistence code rather than an always-successful stub.
replacement_start = source.index('public func setArchivePassword(')
replacement_end = source.index('/// Recovery for a password', replacement_start)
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
precondition(delayedResult == false && commitCovers == 0)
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
'''
with tempfile.TemporaryDirectory(prefix='archive-password-flow-') as tmp:
    path = pathlib.Path(tmp) / 'main.swift'
    path.write_text(fixtures + '\n' + source[start:end] + '\n' + source[replacement_start:replacement_end] + '\n' + tests, encoding='utf-8')
    subprocess.run(['swift', str(path)], check=True)

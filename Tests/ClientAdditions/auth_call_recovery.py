"""Regression contracts for the authorization, call, and Share startup fixes.

The host Swift check compiles the actual call policy/value types and extracts
only AVFoundation-dependent formatting functions with simple system-type stubs.
UIKit/MTProto/CallKit runtime behavior is not a host test and still needs iOS QA.
"""

import pathlib
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
AUTH = "submodules/AuthorizationUI/Sources/"
CALL = "submodules/TelegramCallsUI/Sources/"
AUDIO = "submodules/TelegramAudio/Sources/"


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


def section(value, start, end):
    return value.split(start, 1)[1].split(end, 1)[0]


class AuthCallRecovery(unittest.TestCase):
    def test_phone_confirmation_and_pending_request_are_exact(self):
        phone = read(AUTH + "AuthorizationSequencePhoneEntryController.swift")
        sequence = read(AUTH + "AuthorizationSequenceController.swift")
        self.assertIn("let confirmedNumber = self.controllerNode.currentNumber", phone)
        self.assertIn("let confirmedSyncContacts = self.controllerNode.syncContacts", phone)
        self.assertEqual(phone.count("loginWithNumber?(confirmedNumber, confirmedSyncContacts)"), 2)
        login = section(sequence, "controller.loginWithNumber =", "controller.loginWithPasskey =")
        self.assertIn("!activeController.inProgress", login)
        self.assertIn("self.actionDisposable.set((authorizationPushConfiguration", login)
        self.assertIn("|> mapToSignal", login)
        self.assertIn("strongSelf.topViewController === controller, strongSelf.account === attemptAccount", login)
        self.assertIn("account: attemptAccount, phoneNumber: number", login)
        self.assertNotIn("authorizationPushConfiguration\n                |> deliverOnMainQueue).startStandalone", login)
        back = section(sequence, "private func phoneEntryController", "controller.accountUpdated =")
        self.assertLess(back.index("strongSelf.actionDisposable.set(nil)"), back.index("transaction.removeAuth()"))
        self.assertIn("phoneController.inProgress = false", back)
        for start, end in [("case .empty:\n", "case let .phoneEntry(countryCode, number):"),
                           ("case let .phoneEntry(countryCode, number):", "case let .confirmationCodeEntry")]:
            flow = section(section(sequence, "private func updateState", "override public func setViewControllers"), start, end)
            self.assertIn("self.currentEmail = nil", flow)
            self.assertIn("self.appleSignInAllowed = false", flow)

    def test_qr_lifetime_does_not_export_or_display_stale_tokens(self):
        phone = read(AUTH + "AuthorizationSequencePhoneEntryController.swift")
        qr = read(AUTH + "AuthorizationSequencePhoneEntryControllerNode.swift")
        refresh = section(qr, "private func refreshQrToken()", "final class PhoneConfirmationController")
        self.assertLess(refresh.index("guard self.qrOverlayView != nil"), refresh.index("exportAuthTransferToken"))
        self.assertIn("let syncContacts = self.syncContacts", refresh)
        self.assertIn("syncContacts: syncContacts)", refresh)
        self.assertNotIn("syncContacts: true)", refresh)
        self.assertGreaterEqual(refresh.count("qrGeneration == generation"), 4)
        self.assertIn("Date().timeIntervalSince1970 < Double(token.validUntil)", refresh)
        self.assertIn("guard timeout > 0 else", refresh)
        self.assertIn("timeout(20.0, queue: .mainQueue(), alternate: .fail(.generic))", refresh)
        hide = section(qr, "func hideQrLogin()", "@objc private func closeQrPressed")
        self.assertLess(hide.index("self.qrGeneration &+= 1"), hide.index("self.exportTokenDisposable.set(nil)"))
        self.assertIn("self.qrImageDisposable.set(nil)", hide)
        self.assertIn("self.qrRefreshTimerDisposable.set(nil)", hide)
        self.assertIn("self.qrNode?.image = nil", hide)
        self.assertIn("self.controllerNode.hideQrLogin()", phone)
        failure = section(qr, "private func showQrFailure", "private func updateQrOverlayLayout")
        self.assertIn("self.qrActivityIndicator?.stopAnimating()", failure)
        self.assertIn("self.qrRetryButton?.isHidden = false", failure)
        self.assertIn("Login_CodeFloodError", failure)
        self.assertIn("self.qrRetryButton?.isHidden = true", failure)

    def test_passkey_only_presents_from_current_visible_phone(self):
        phone = read(AUTH + "AuthorizationSequencePhoneEntryController.swift")
        passkey = section(phone, "private func loadAndPresentPasskey", "public func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization")
        self.assertLess(passkey.index("await engine.auth.requestPasskeyLoginData"), passkey.index("self.account === account"))
        self.assertIn("self.navigationController?.topViewController === self", passkey)
        self.assertIn("!self.controllerNode.isQrLoginVisible", passkey)
        self.assertIn("self.viewIfLoaded?.window != nil", passkey)
        self.assertIn("self.passkeyRequestGeneration == generation", passkey)
        callback = section(phone, "public func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization", "public func authorizationController(controller: ASAuthorizationController, didCompleteWithError")
        self.assertIn("attempt.controller === controller", callback)
        self.assertIn("attempt.account === account", callback)
        self.assertIn("self.passkeyAuthorization = nil", callback)
        self.assertNotIn("self.loadAndPresentPasskey(force: false)", section(phone, "override public func loadDisplayNode()", "private func loadAndPresentPasskey"))
        self.assertIn("self.loadAndPresentPasskey(force: false)", section(phone, "override public func viewDidAppear", "override public func viewWillDisappear"))

    def test_qr_layout_keeps_close_and_retry_reachable(self):
        phone = read(AUTH + "AuthorizationSequencePhoneEntryController.swift")
        qr = read(AUTH + "AuthorizationSequencePhoneEntryControllerNode.swift")
        self.assertIn('case "ru", "uk", "be": return "QR-вход"', phone)
        navigation = section(phone, "func updateNavigationItems()", "public func updateData")
        self.assertIn("layout.size.width < 360.0 && self.inProgress", navigation)
        self.assertLess(navigation.index("else if self.account != nil"), navigation.index("else if layout.size.width < 360.0"))
        self.assertIn("cardView.accessibilityViewIsModal = true", qr)
        self.assertIn("scrollView.addSubview(closeButton)", qr)
        self.assertIn("scrollView.isScrollEnabled = cardHeight > visibleHeight", qr)
        self.assertIn("self.updateQrOverlayLayout(size: layout.size)", qr)
        self.assertIn("self.view.safeAreaInsets.bottom", qr)
        self.assertIn("max(44.0, ceil(closeButton.sizeThatFits", qr)
        self.assertIn("UIAccessibility.isReduceMotionEnabled ? 0.0", qr)

    def test_share_startup_fails_closed_before_account_context(self):
        share = read("Telegram/Share/ShareRootController.swift")
        setup = section(share, "override func loadView()", "override func viewWillAppear")
        self.assertIn("cancelRequest(withError:", share)
        self.assertNotIn("Bundle.main.bundleIdentifier!", setup)
        self.assertNotIn("try! PasscodeEnvironment", setup)
        self.assertNotIn("salt: EngineValueBoxEncryptionParameters.Salt(data: encryptionParameters.1)!", setup)
        self.assertEqual(setup.count("self.cancelUnavailableShare()"), 4)
        pos = setup.index("self.impl = ShareRootControllerImpl")
        self.assertLess(setup.rindex("self.cancelUnavailableShare()"), pos)
        self.assertLess(setup.index("containerURL(forSecurityApplicationGroupIdentifier:"), setup.index("PasscodeEnvironment.shared.configure"))

    def test_call_logging_keeps_categories_and_counts_only(self):
        group = read(CALL + "PresentationGroupCall.swift")
        private = read(CALL + "PresentationCall.swift")
        manager = read(CALL + "PresentationCallManager.swift")
        self.assertIn('GroupCallEngineSelection.outgoingAudioBitrateKbit(appConfiguration.data?["voice_chat_send_bitrate"])', group)
        self.assertNotIn('"participant volume ssrc=', group)
        self.assertIn('streams=\\(ssrcs.count)', group)
        for line in group.splitlines():
            if 'Logger.shared.log("GroupCall", "participant volume' in line:
                self.assertNotIn('peerId', line)
                self.assertNotIn('\\(ssrc)', line)
                self.assertNotIn('\\(ssrcs)', line)
        self.assertIn('reportIncomingCall failed: code=\\(error.code)', private)
        self.assertNotIn('reportIncomingCall error \\(error)', private)
        self.assertIn("ForkPresentationLanguage.prefersRussianStrings", manager)
        self.assertIn("ForkPresentationLanguage.prefersRussianStrings", private)

    def test_host_call_values_redact_private_markers_and_reject_bad_bitrates(self):
        # Compile production pure value types and log formatters, with only
        # AVFoundation system enums stubbed for Linux. No fake UI verification.
        types = read(AUDIO + "ManagedAudioSessionTypes.swift")
        route = read(CALL + "CallVideoAudioOutput.swift").replace("import TelegramAudio\n", "")
        bitrate = read(CALL + "GroupCallEngineSelection.swift")
        backend = read(AUDIO + "AudioSessionBackend.swift")
        describe = "func describeAudioPort(" + section(backend, "func describeAudioPort(", "\n}\n") + "\n}\n"
        output = "public func audioSessionOutputStateDescription(" + section(backend, "public func audioSessionOutputStateDescription(", "\n}\n") + "\n}\n"
        fixture = r'''
import Foundation
public struct AVAudioSession {
    public struct Category { let rawValue: String }
    public struct Mode { let rawValue: String }
    public struct CategoryOptions { let rawValue: UInt }
    public struct Port { let rawValue: String }
}
struct AVAudioSessionPortDescription {
    let portName: String
    let portType: AVAudioSession.Port
    let uid: String
}
public struct AudioSessionRoutePort {
    let portType: AVAudioSession.Port
    let uid: String
    let name: String
}
'''
        assertions = r'''
let uid = "private-device-id"
let name = "Private Person's AirPods"
for (kind, expected) in [(AudioSessionPortType.generic, "port(generic)"), (.bluetooth, "port(bluetooth)"), (.wired, "port(wired)")] {
    let port = AudioSessionOutput.port(AudioSessionPort(uid: uid, name: name, type: kind))
    precondition(port.callLogDescription == expected)
    precondition(CallVideoAudioOutputDecision(hasVideo: true, currentOutput: port, availableOutputs: [port]).output == nil)
}
precondition(AudioSessionOutput.builtin.callLogDescription == "builtin")
precondition(AudioSessionOutput.speaker.callLogDescription == "speaker")
precondition(AudioSessionOutput.headphones.callLogDescription == "headphones")
precondition(CallVideoAudioOutputDecision(hasVideo: true, currentOutput: .builtin, availableOutputs: []).output == nil)
precondition(CallVideoAudioOutputDecision(hasVideo: true, currentOutput: .builtin, availableOutputs: [.builtin, .speaker]).output == .speaker)
let bluetooth = AVAudioSession.Port(rawValue: "BluetoothHFP")
let input = AVAudioSessionPortDescription(portName: name, portType: bluetooth, uid: uid)
let output = AudioSessionRoutePort(portType: bluetooth, uid: uid, name: name)
precondition(describeAudioPort(input) == "BluetoothHFP")
let line = audioSessionOutputStateDescription(category: .init(rawValue: "PlayAndRecord"), mode: .init(rawValue: "VoiceChat"), options: .init(rawValue: 0), outputs: [output], outputVolume: 0.5)
precondition(line.contains("route.outputs=[BluetoothHFP]"))
precondition(!line.contains(name) && !line.contains(uid))
precondition(GroupCallEngineSelection.outgoingAudioBitrateKbit(40.0) == 40)
precondition(GroupCallEngineSelection.outgoingAudioBitrateKbit(40.9) == 40)
precondition(GroupCallEngineSelection.outgoingAudioBitrateKbit(Double(Int32.max / 1000)) == Int32.max / 1000)
let invalid: [Any?] = [nil, "40", true, 0.0, -1.0, 0.01, Double.nan, Double.infinity, -Double.infinity, Double(Int32.max), 1.0e99, Double(Int32.max / 1000) + 1.0]
for value in invalid { precondition(GroupCallEngineSelection.outgoingAudioBitrateKbit(value) == nil) }
print("Production call route categories, output privacy and bounded bitrate checks passed")
'''
        with tempfile.TemporaryDirectory(prefix="auth-call-recovery-") as path:
            source = pathlib.Path(path) / "main.swift"
            source.write_text("\n".join([types, route, bitrate, fixture, describe, output, assertions]), encoding="utf-8")
            subprocess.run(["swift", "-module-cache-path", str(pathlib.Path(path) / "module-cache"), str(source)], check=True)


if __name__ == "__main__":
    unittest.main(verbosity=2)

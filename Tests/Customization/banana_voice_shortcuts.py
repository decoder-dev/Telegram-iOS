"""Production resume policy and native App Intents integration contract.

The latter is a source wiring check, not an Apple metadata extraction/runtime test.
"""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
src = ROOT / "submodules/TelegramUIPreferences/Sources/BananaVoiceResumePolicy.swift"
fixture = r"""
import Foundation
func d(_ duration: Double, _ timestamp: Double, _ rate: Double, _ minimum: Double = 90) -> BananaVoiceResumeDecision {
    BananaVoiceResumePolicy.decision(duration: duration, timestamp: timestamp, rate: rate, minimumDuration: minimum)
}
precondition(d(89, 45, 1.5) == .ignore)
precondition(d(90, 45, 1.5) == .checkpoint(timestamp: 45, rate: 1.5))
precondition(d(90, 45, 1.75) == .checkpoint(timestamp: 45, rate: 1.75))
precondition(d(90, 5, 1.0) == .clear)
precondition(d(90, 85, 2.0) == .clear)
precondition(d(90, 91, 2.0) == .ignore)
precondition(d(90, .nan, 2.0) == .ignore)
precondition(d(90, 45, .infinity) == .ignore)
precondition(d(90, 45, 0.0) == .ignore)
precondition(d(90, 45, 16.5) == .ignore)
precondition(d(299, 45, 1.5, 300) == .ignore)
precondition(d(300, 45, 0.5, 300) == .checkpoint(timestamp: 45, rate: 0.5))
precondition(BananaVoiceResumePolicy.resumeRate(savedTimestamp: 30, savedRate: 1.75, explicitSeek: false) == 1.75)
precondition(BananaVoiceResumePolicy.resumeRate(savedTimestamp: 30, savedRate: 1.75, explicitSeek: true) == nil)
precondition(BananaVoiceResumePolicy.resumeRate(savedTimestamp: .nan, savedRate: 1.75, explicitSeek: false) == nil)
precondition(BananaVoiceResumePolicy.resumeRate(savedTimestamp: 30, savedRate: 0, explicitSeek: false) == nil)
precondition(BananaVoiceResumePolicy.resumeRate(savedTimestamp: nil, savedRate: 1.75, explicitSeek: false) == nil)
precondition(BananaVoiceResumePolicy.isValidStoredCheckpoint(duration: 100, timestamp: 94, rate: 1.75))
precondition(!BananaVoiceResumePolicy.isValidStoredCheckpoint(duration: 100, timestamp: 95, rate: 1.75))
precondition(!BananaVoiceResumePolicy.isValidStoredCheckpoint(duration: 100, timestamp: 101, rate: 1.75))
precondition(!BananaVoiceResumePolicy.isValidStoredCheckpoint(duration: 100, timestamp: .nan, rate: 1.75))
precondition(!BananaVoiceResumePolicy.isValidStoredCheckpoint(duration: nil, timestamp: 50, rate: 1.75))
precondition(!BananaVoiceResumePolicy.isValidStoredCheckpoint(duration: 100, timestamp: 50, rate: 0))
print("Production bounded voice resume and exact playback rate policy passed.")
"""
with tempfile.TemporaryDirectory() as tmp:
    main = Path(tmp) / "main.swift"
    main.write_text(fixture)
    executable = Path(tmp) / "test"
    subprocess.run(["swiftc", str(src), str(main), "-o", str(executable)], check=True)
    subprocess.run([str(executable)], check=True)
build = (ROOT / "Telegram/BUILD").read_text()
assert 'app_intents = [":BananaAppIntents"]' in build
# Release framework exports are generated from the undefined symbols in every
# client archive. Debug/simulator keeps all symbols and cannot detect an omitted client.
release_exports = build.split('name = "TelegramUIFrameworkExportedSymbols",', 1)[1].split('\n\nios_framework(', 1)[0]
release_clients = release_exports.split("clients = [", 1)[1].split("]", 1)[0]
assert '":BananaAppIntents"' in release_clients, "AppIntents static library must be scanned for required TelegramUIFramework bridge exports"
ui_framework = build.split('name = "TelegramUIFramework",', 1)[1].split("\n)", 1)[0]
assert 'exported_symbols_lists = select({\n        ":debug": [],\n        "//conditions:default": [":TelegramUIFrameworkExportedSymbols"],\n    })' in ui_framework


assert '"-Wl,-weak_framework,AppIntents"' in build
intents = (ROOT / "Telegram/Telegram-iOS/BananaAppShortcuts.swift").read_text()
assert intents.count('.requiresLocalDeviceAuthentication') == 2
assert intents.count('openAppWhenRun: Bool = true') == 2
assert 'struct BananaAppShortcuts: AppShortcutsProvider' in intents
assert '@Parameter' not in intents and 'sendMessage(' not in intents
routes = (ROOT / "submodules/TelegramUI/Sources/AppDelegate.swift").read_text().split('func enqueueBananaAppShortcut(', 1)[1].split('func handleShortcutItem', 1)[0]
assert 'lock.isCurrentlyLocked' in routes and 'authorized.isReady.get()' in routes
assert 'self.contextValue === authorized' in routes
assert 'self.isActivePromise.get()' in routes and 'ready && !locked && active' in routes
assert 'current !== authorized' in routes and 'guard current === authorized else' in routes
assert routes.count('lock.isCurrentlyLocked') >= 2 and 'locked ? nil : authorized' in routes
assert 'UIApplication.shared.applicationState == .active' in routes
assert 'forkMessageBookmarksController(context: authorized.context)' in routes
assert 'authorized.openRootCompose()' in routes and 'sendMessage(' not in routes
print("Native App Intents metadata, device auth, generic foreground app-lock routing source contract passed (Apple runtime unverified).")

media = (ROOT / "submodules/TelegramUI/Sources/MediaManager.swift").read_text()
assert 'initialPlaybackRate: initialVoiceRate' in media
assert 'BananaVoiceResumePolicy.resumeRate(savedTimestamp: storedState?.timestamp' in media
assert 'playerType: type, minimumDuration: minimumStoreDuration' in media
common = media.split('private func persistResumeCheckpoint(', 1)[1].split('private let voiceMediaPlayerStateValue', 1)[0]
assert 'if case .voice = playerType' in common and 'self.canPersistVoiceCheckpoint(messageItem)' in common
print("Resume rate restored on the production construction path, voice checkpoint privacy gate shared by periodic and pause routes.")

resource = (ROOT / "submodules/MediaResources/Sources/MediaPlaybackStoredState.swift").read_text()
read = resource.split("public func mediaPlaybackStoredState(", 1)[1].split("public func updateMediaPlaybackStoredStateInteractively", 1)[0]
assert read.count("engine.data.get(") == 1 and "message._asMessage()" in read
assert "voiceCheckpointOnly: Bool = false" in read and "isValidStoredCheckpoint(duration: voiceFile?.duration" in read
assert "voiceCheckpointOnly: voiceCheckpointOnly" in media and "bananaVoiceCheckpointFile(messageItem.message)" in media
gate = resource.split("public func bananaVoiceCheckpointFile(", 1)[1].split("public func mediaPlaybackStoredState", 1)[0]
for required in ("Namespaces.Message.Cloud", "Namespaces.Peer.SecretChat", "minAutoremoveOrClearTimeout", "containsSecretMedia", ".CopyProtected", "group.flags.contains(.copyProtectionEnabled)", "channel.flags.contains(.copyProtectionEnabled)"):
    assert required in gate
assert "allowCopyProtectedMedia" not in gate and "message.isCopyProtected()" not in gate
assert "isVoice ? firstFile : nil" in gate and "flags.contains(.instantRoundVideo)" in gate
print("Same loaded-message eligibility rejects protected/expiring legacy voice checkpoints, one existing engine read; no music path change.")

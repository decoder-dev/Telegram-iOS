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
assert '"-Wl,-weak_framework,AppIntents"' in build
intents = (ROOT / "Telegram/Telegram-iOS/BananaAppShortcuts.swift").read_text()
assert intents.count('.requiresLocalDeviceAuthentication') == 2
assert intents.count('openAppWhenRun: Bool = true') == 2
assert 'struct BananaAppShortcuts: AppShortcutsProvider' in intents
assert '@Parameter' not in intents and 'sendMessage(' not in intents
routes = (ROOT / "submodules/TelegramUI/Sources/AppDelegate.swift").read_text().split('func enqueueBananaAppShortcut(', 1)[1].split('func handleShortcutItem', 1)[0]
assert 'lock.isCurrentlyLocked' in routes and 'authorized.isReady.get()' in routes
assert 'self.contextValue === authorized' in routes
assert 'UIApplication.shared.applicationState == .active' in routes
assert 'forkMessageBookmarksController(context: authorized.context)' in routes
assert 'authorized.openRootCompose()' in routes and 'sendMessage(' not in routes
print("Native App Intents metadata, device auth, generic foreground app-lock routing source contract passed (Apple runtime unverified).")

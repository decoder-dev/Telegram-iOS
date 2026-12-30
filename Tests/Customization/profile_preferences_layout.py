"""Run the production Profile v2 preference codec and Settings title layout on macOS or Linux."""
import pathlib
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]
PREFERENCES = ROOT / "submodules/TelegramUIPreferences/Sources/ExperimentalUISettings.swift"
STRING_KEY = ROOT / "submodules/TelegramCore/Sources/TelegramEngine/Utils/StringCodingKey.swift"
TITLE_WIDTH = ROOT / "submodules/TelegramUI/Components/PeerInfo/PeerInfoScreen/Sources/PeerInfoTitleWidth.swift"

# The account database transaction at EOF needs Postbox; this fixture only drives
# the real value type, initializer and encoder/decoder. Its unused reaction ID types
# are stand-ins (we leave those unrelated arrays empty). Native XCTest covers the
# preference module without stand-ins on an Apple test host.
settings = PREFERENCES.read_text(encoding="utf-8").split("public func updateExperimentalUISettingsInteractively(", 1)[0]
settings = settings.replace("import TelegramCore", "").replace("import SwiftSignalKit", "")
declarations = """
public enum EngineMessage { public typealias Id = Int64 }
public enum EngineMedia { public typealias Id = Int64 }
public enum MessageReaction { public typealias Reaction = String }
"""
cases = r"""
func exercise(_ json: String, choice: Bool, audio: Bool) throws {
    let prefs = try JSONDecoder().decode(ExperimentalUISettings.self, from: Data(json.utf8))
    precondition(prefs.profileV2 == choice)
    precondition(prefs.concurrentAudioSession == audio)
    let reloaded = try JSONDecoder().decode(ExperimentalUISettings.self, from: JSONEncoder().encode(prefs))
    precondition(reloaded == prefs)
}
precondition(ExperimentalUISettings.defaultSettings.profileV2)
try exercise("{}", choice: true, audio: true)
try exercise(#"{"concurrentAudioSession":false}"#, choice: true, audio: false)
try exercise(#"{"profileV2":false}"#, choice: false, audio: true)
try exercise(#"{"profileV2":true}"#, choice: true, audio: true)

for width in [320.0, 375, 390, 402, 430, 768, 1024] {
    let expanded = width - 72.0
    let collapsed = max(0, min(expanded, (width - 256) / 0.6))
    precondition(peerInfoTitleWidth(expanded: expanded, collapsed: collapsed, clearance: -5) == collapsed)
    precondition(peerInfoTitleWidth(expanded: expanded, collapsed: collapsed, clearance: 80) == expanded)
    var previous = collapsed
    for y in stride(from: 0.0, through: 32, by: 1) {
        let value = peerInfoTitleWidth(expanded: expanded, collapsed: collapsed, clearance: y)
        precondition(value >= previous && value <= expanded)
        previous = value
    }
}
print("Profile v2 preference round-trips and Settings title clearance at seven widths passed.")
"""
with tempfile.TemporaryDirectory() as tmp:
    directory = pathlib.Path(tmp)
    main = directory / "main.swift"
    main.write_text(declarations + settings + cases, encoding="utf-8")
    binary = directory / "profile-tests"
    subprocess.run(["swiftc", str(STRING_KEY), str(TITLE_WIDTH), str(main), "-o", str(binary)], check=True, timeout=120)
    subprocess.run([str(binary)], check=True, timeout=30)

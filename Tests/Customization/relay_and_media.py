"""Run production Swift helpers without UIKit, account state or network access."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2] / "submodules"


def extract(file, start):
    source = (root / file).read_text()
    begin = source.index(start)
    return source[begin:source.index("\n}", begin) + 2]


code = """
import Foundation
enum State { case nominal, fair, serious, critical }
struct EnergyUsageSettings: Equatable {
    var loopEmoji, loopStickers, autoplayGif, autoplayVideo, fullTranslucency: Bool
}
"""
code += extract("TelegramUI/Sources/SharedAccountContext.swift", "func thermalEnergySettings").replace("ProcessInfo.ThermalState", "State") + "\n"
code += extract("SettingsUI/Sources/BarkNotificationSettings.swift", "struct BarkSubscription") + "\n"
code += extract("SettingsUI/Sources/MessageSavingHistoryController.swift", "func historyAttachmentExtension") + "\n"
code += r'''
for mask in 0..<32 {
    let settings = EnergyUsageSettings(loopEmoji: mask & 1 != 0, loopStickers: mask & 2 != 0,
        autoplayGif: mask & 4 != 0, autoplayVideo: mask & 8 != 0, fullTranslucency: mask & 16 != 0)
    for state in [State.fair, .serious, .critical, .nominal] {
        let actual = thermalEnergySettings(settings, state: state)
        if state == .serious || state == .critical {
            precondition(!actual.loopEmoji && !actual.loopStickers && !actual.autoplayGif)
            precondition(actual.autoplayVideo == (state != .critical && settings.autoplayVideo))
            precondition(actual.fullTranslucency == (state != .critical && settings.fullTranslucency))
        } else {
            precondition(actual == settings)
        }
    }
}
for (header, expected) in [("OggS000OpusHead", "opus"), ("OggS", "bin"), ("GIF89a", "gif"),
                            ("0000ftypM4A ", "m4a"), ("0000ftypheic", "heic"), ("0000ftypisom", "mp4"), ("", "bin")] {
    precondition(historyAttachmentExtension(Data(header.utf8), fallback: "bin") == expected)
}
precondition(historyAttachmentExtension(Data([255,216,255]), fallback:"bin") == "jpg")
precondition(historyAttachmentExtension(Data([137,80,78,71,13,10,26,10]), fallback:"bin") == "png")
let endpoint = "https://relay.example/p/" + String(repeating:"a", count:32)
let point = Data([4] + Array(repeating:1, count:64)).base64EncodedString().replacingOccurrences(of:"=", with:"")
let sub = BarkSubscription(endpoint:endpoint, keys:.init(p256dh:point, auth:String(repeating:"A",count:22)))
let token = String(decoding: try JSONEncoder().encode(sub), as: UTF8.self)
precondition(BarkSubscription.parse(token)?.endpoint == endpoint)
let padded = token.replacingOccurrences(of:point,with:point+"=").replacingOccurrences(of:sub.keys.auth,with:sub.keys.auth+"==")
precondition(BarkSubscription.parse(padded)?.keys.auth == sub.keys.auth)
precondition(BarkSubscription.parse(padded)?.keys.p256dh == point)
for bad in ["https://api.day.app/device", "deviceKey", token.replacingOccurrences(of:point,with:point+"=="), token + "x", token.replacingOccurrences(of:"https",with:"http"), token.replacingOccurrences(of:point,with:"a"), token.replacingOccurrences(of:"relay.example",with:"user@relay.example"), token.replacingOccurrences(of:sub.keys.auth,with:"A")] {
    precondition(BarkSubscription.parse(bad) == nil)
}
print("128 thermal transitions, 9 media signatures and 10 pairing inputs passed")
'''
with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp) / "main.swift"
    path.write_text(code)
    subprocess.run(["swiftc", "-warnings-as-errors", str(path), "-o", tmp + "/check"], check=True)
    subprocess.run([tmp + "/check"], check=True)

"""Execute production policies for donor features without a camera or UIKit."""
import pathlib
import shutil
import subprocess
import tempfile

ROOT = pathlib.Path(__file__).resolve().parents[2]


def read(path):
    return (ROOT / path).read_text()


def declaration(source, marker):
    start = source.index(marker)
    return source[start:source.index('\n}', start) + 2]


def block(source, marker):
    start = source.index(marker)
    return source[start:source.index('\n}\n', start) + 2]


camera = 'submodules/Camera/'
editor = 'submodules/TelegramUI/Components/MediaEditor/Sources/'
capture = read(camera + 'CameraNeo/Sources/NeoCameraImpl.swift')
settings = read('submodules/TelegramUIPreferences/Sources/ForkExtrasSettings.swift')
settings = settings[:settings.index('/// Last opened chat-list folder.')]
for module in ['TelegramCore', 'SwiftSignalKit', 'Postbox']:
    settings = settings.replace('import ' + module + '\n', '')
fixture = '''
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
enum AVCaptureDevice { enum Position { case front, back } }
let roundVideoCaptureFrameRate: Double = 30.0
enum ForkPresentationLanguage { static let prefersRussianStrings = false }
public struct StringCodingKey: CodingKey, ExpressibleByStringLiteral {
 public var stringValue: String; public var intValue: Int? { nil }
 public init(stringValue: String) { self.stringValue = stringValue }
 public init?(intValue: Int) { return nil }
 public init(stringLiteral value: String) { self.stringValue = value }
}
public enum MessageSavingBridge { public static let defaultDeletedMark = "deleted" }
'''
fixture += '\n'.join([
    block(read(editor + 'MediaEditorValues.swift'), 'public enum MediaQualityPreset:'),
    declaration(capture, 'enum RoundVideoCaptureProfile:'),
    declaration(capture, 'struct RoundVideoCaptureFormatCandidate'),
    declaration(capture, 'private func selectRoundVideoCaptureFormat('),
    declaration(read(editor + 'MediaEditorValues.swift'), 'func targetSize('),
    declaration(read(editor + 'MediaEditorValues.swift'), 'func videoMessageSquareSize('),
    block(read(editor + 'MediaEditorValues.swift'), 'private struct VideoMessageExportSettings'),
    declaration(read('submodules/SettingsUI/Sources/AccountOrderController.swift'), 'private func accountIdsApplyingOrder'),
    settings,
])
checks = r'''
precondition(MediaQualityPreset.videoMessage.maximumDimensions == VideoMessageExportSettings.maximumDimension)
// Defaults preserve existing installations and settings survive a round trip.
var preferences = try JSONDecoder().decode(ForkExtrasSettings.self, from: Data("{}".utf8))
precondition(!preferences.parallelDownloads && !preferences.hideAIButton && !preferences.hideRichTextEditor)
precondition(preferences.hideProxySponsor && preferences.localVerificationBadges.isEmpty)
// Fixed defaults: a stored value from an older build is ignored.
let legacy = try JSONDecoder().decode(ForkExtrasSettings.self, from: Data(#"{"hideAds":false,"hideProxySponsor":false,"stripTrackingParameters":false,"sendTelegramStatistics":true}"#.utf8))
precondition(legacy.hideAds && legacy.hideProxySponsor && legacy.stripTrackingParameters && !legacy.sendTelegramStatistics)
precondition(!preferences.roundVideoCountdown && !preferences.roundVideoRecordAt60FPS && !preferences.roundVideoMaximumQuality)
precondition(!preferences.roundVideoFocusOnTap && !preferences.roundVideoAlwaysResetZoom)
preferences.parallelDownloads = true
preferences.hideAIButton = true
preferences.hideRichTextEditor = true
preferences.hideProxySponsor = true
preferences.localVerificationBadges[123] = 2
preferences.roundVideoCountdown = true
preferences.roundVideoRecordAt60FPS = true
preferences.roundVideoMaximumQuality = true
preferences.roundVideoFocusOnTap = true
preferences.roundVideoAlwaysResetZoom = true
let decodedPreferences = try JSONDecoder().decode(ForkExtrasSettings.self, from: JSONEncoder().encode(preferences))
precondition(decodedPreferences == preferences)

// A drag races safely with deleting, adding, hiding or re-emitting an account.
precondition(accountIdsApplyingOrder(existing: [1, 2, 3], requested: [3, 1]) == [3, 1, 2])
precondition(accountIdsApplyingOrder(existing: [1, 2, 3, 4], requested: [3, 99, 3, 1]) == [3, 1, 2, 4])
precondition(accountIdsApplyingOrder(existing: [Int](), requested: [1]).isEmpty)

private let output = VideoMessageExportSettings(sourceSize: CGSize(width: 1920, height: 1080), cropSize: CGSize(width: 1080, height: 1080), rotateSideward: false)
precondition(output.dimensions.width == 480 && output.dimensions.height == 480)
precondition(output.bitrateKbps == 1200)
private let small = VideoMessageExportSettings(sourceSize: CGSize(width: 240, height: 240), cropSize: CGSize(width: 240, height: 240), rotateSideward: false)
precondition(small.dimensions.width == small.dimensions.height)
precondition(small.bitrateKbps == 1000)

// Official 13.5 records at 30 FPS; a 60 FPS-only format is not selected.
func format(_ profile: RoundVideoCaptureProfile, rates: [ClosedRange<Double>], multi: Bool = true) -> RoundVideoCaptureFormatCandidate {
    RoundVideoCaptureFormatCandidate(profile: profile, isNV12: true, frameRateRanges: rates, supportsMultiCam: multi, supportsStandardStabilization: false)
}
let formats = [format(.high, rates: [24...30]), format(.medium, rates: [30...60], multi: false), format(.vga, rates: [30...30])]
precondition(selectRoundVideoCaptureFormat(formats, requiresMultiCam: false, preferStabilization: false, preferMediumProfile: false) == 0)
precondition(selectRoundVideoCaptureFormat(formats, requiresMultiCam: true, preferStabilization: false, preferMediumProfile: false) == 0)
precondition(RoundVideoCaptureProfile(width: 1920, height: 1080, position: .front) == nil)
precondition(RoundVideoCaptureProfile(width: 1920, height: 1080, position: .back) == .high)
print("Donor policies passed: defaults, persistence, account churn, capture formats and official export limits")
'''
if shutil.which('swiftc') is None:
    print('Swift unavailable locally; donor policy fixture executes in macOS/Linux CI with Swift')
    raise SystemExit(0)
with tempfile.TemporaryDirectory(prefix='donor-updates-') as directory:
    path = pathlib.Path(directory) / 'main.swift'
    binary = pathlib.Path(directory) / 'checks'
    path.write_text(fixture + '\n' + checks)
    subprocess.run(['swiftc', '-warnings-as-errors', str(path), '-o', str(binary)], check=True, timeout=120)
    subprocess.run([str(binary)], check=True, timeout=30)

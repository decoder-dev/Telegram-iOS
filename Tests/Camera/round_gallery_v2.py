"""Run actual gallery event builder + official receiving validator on Foundation Swift (no AVFoundation on Linux)."""
from pathlib import Path
import os, shutil, subprocess, tempfile
root = Path(__file__).resolve().parents[2]
model = Path(os.environ.get("DUAL_ROUND_VIDEO_MODEL_SOURCES", str(root / "submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoModel/Sources")))
read = lambda name: (model / (name + ".swift")).read_text()
events = read("DualRoundVideoDisplayEvents").split("public extension DualRoundVideoCorner")[0]
shape = read("DualRoundVideoShape").split("public enum DualRoundVideoShape:", 1)[1].split("    ///", 1)[0]
layout = read("DualRoundVideoLayout").split("    public static let canvasInset:", 1)[1].split("    public static var pipCenter:", 1)[0]
dec = read("DualRoundVideoDisplayDecoding")
check = dec.split("    enum Check:", 1)[1].split("    /// The timed layout", 1)[0]
reading = dec.split("    private struct Problem:", 1)[1].split("/// Events back to the inputs", 1)[0]
pixels = dec.split("    static func pixels(", 1)[1].split("    ///", 1)[0]
budget = read("DualRoundVideoDisplayEncoding").split("    public static let maxEvents = ", 1)[1].splitlines()[0]
geo = read("DualRoundVideoFrameGeometry").replace("import CoreGraphics\n", "")
builder = (root / "submodules/MediaPickerUI/Sources/BananaGalleryVideoShape.swift").read_text().replace("import DualRoundVideoModel\n","")
# Names required by the actual validator. No validator logic is stubbed.
source = (events + "\npublic enum DualRoundVideoShape:" + shape + "}\n"
    + "public enum DualRoundVideoLayout { public static let canvasInset:" + layout + "}\n"
    + "enum DualRoundVideoDisplayDecoding { static func pixels(" + pixels + "}\n"
    + "enum DualRoundVideoDisplayEncoding { static let maxEvents = " + budget + " }\n"
    + "public enum DualCameraPosition { case front, back }\n" + geo
    + "public extension DualRoundVideoDisplayEvents { enum Check:" + check
    + "private struct Problem:" + reading + "\n" + builder + r"""
func build(_ shape: DualRoundVideoShape, _ w: Int32, _ h: Int32, _ n: Int = 1, _ ts: Int32 = 600, _ duration: Double = 4) -> [DualRoundVideoDisplayEvent]? {
    BananaGalleryVideoShape.events(shape: shape, width: w, height: h, tracks: n, timescale: ts, duration: duration)
}
var accepted = 0
for side: Int32 in 16 ... 480 {
    for shape in [DualRoundVideoShape.heart, .hexagon, .squircle] {
        guard let events = build(shape, side, side), events.count == 4,
              events.allSatisfy({ $0.pts == 0 && $0.isInstant }),
              case let .trackMap(p, nil) = events[0].data,
              p.x == p.y, p.w == p.h, p.w > 0,
              case .layout(false, false) = events[1].data,
              case let .shape(actual) = events[2].data, actual == shape,
              case .pipCorner(false, false) = events[3].data,
              case let .valid(frame) = DualRoundVideoDisplayEvents(events: events, frameWidth: Int(side), frameHeight: Int(side), duration: 4).check(),
              frame.main == CGRect(x: 0, y: 0, width: CGFloat(side), height: CGFloat(side)), frame.secondary == frame.main
        else { fatalError("wrong single track at \(side) / \(shape)") }
        accepted += 1
    }
}
var rejected = 0
for bad in [build(.circle, 320, 320), build(.heart, 320, 318), build(.heart, 0, 0), build(.heart, 15, 15), build(.heart, 481, 481),
            build(.heart, 320, 320, 0), build(.heart, 320, 320, 2), build(.heart, 320, 320, 1, 0), build(.heart, 320, 320, 1, -1),
            build(.heart, 320, 320, 1, 600, .nan), build(.heart, 320, 320, 1, 600, .infinity),
            build(.heart, 320, 320, 1, 600, 0), build(.heart, 320, 320, 1, 600, 60.001)] {
    precondition(bad == nil); rejected += 1
}
let baseline = build(.heart, 480, 480, 1, 1, 60)!
typealias E = DualRoundVideoDisplayEvent
for corrupt in [[E](), Array(baseline.dropFirst()), [E(pts: 0, isInstant: true, data: .shape(.heart))],
                [E(pts: 0, isInstant: true, data: .trackMap(primary: .init(x: 0, y: 0, w: 4800, h: 4800), secondary: nil))],
                [E(pts: 1, isInstant: true, data: baseline[0].data)],
                baseline + [E(pts: -1, isInstant: true, data: .shape(.squircle))],
                baseline + [E(pts: 3, isInstant: true, data: .shape(.squircle)), E(pts: 1, isInstant: true, data: .shape(.hexagon))]] {
    guard case .invalid = DualRoundVideoDisplayEvents(events: corrupt, frameWidth: 480, frameHeight: 480, duration: 4).check() else { fatalError("invalid mapping accepted") }
    rejected += 1
}
print("\(accepted) valid dimensions/shapes, \(rejected) refused cases including official receiving-validator negatives")
""")
with tempfile.TemporaryDirectory() as td:
    td = Path(td)
    (td / "main.swift").write_text(source)
    subprocess.run([os.environ.get("SWIFTC") or shutil.which("swiftc") or "swiftc", "-warnings-as-errors", str(td/"main.swift"), "-o", str(td/"qa")], check=True)
    subprocess.run([str(td / "qa")], check=True)
# Both gallery UIs open this same modal. Neither selecting a shape nor thumb
# generation may commit. Authorization must be checked again after export.
preview = (root/"submodules/MediaPickerUI/Sources/BananaRoundVideoPreview.swift").read_text()
picker = (root/"submodules/MediaPickerUI/Sources/MediaPickerScreen.swift").read_text()
chat = (root/"submodules/TelegramUI/Sources/ChatControllerOpenAttachmentMenu.swift").read_text()
menu = preview.split("private func setUpShapeMenu()", 1)[1].split("public init(presentationData", 1)[0]
assert "self.commit(" not in menu and "sendPressed" not in menu and "exportAsynchronously" not in menu
assert "self.canChooseShape()" in menu and "self.shapeButton.accessibilityValue = name" in menu
assert "let selectedShape = self.playerView.shape" in preview and preview.count("guard selectedShape == .circle || self.canChooseShape()") == 2
assert "TelegramMediaVideoDisplayMetadata.supportsOutgoingShapes && canChooseShape()" in preview
assert "self.shapeButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)" in preview
assert "self.shapeButton.titleLabel?.adjustsFontForContentSizeCategory = true" in preview
assert "CATransaction.setDisableActions(true)" in preview and "self.previousShape != self.shape" in preview
gates = chat.split("controller.configureRoundVideo(canSend: canSend, canChooseShape:", 1)[1].split("}, commit:", 1)[0]
for term in ("canSend()", "DualVideoMessageAvailability.isRecordingEnabled", "configuration.data?[DualVideoMessageFeatures.killswitchKey]", "isPremium: self.context.isPremium", "isDualSupported: false", ").shapes == .open"):
    assert term in gates, term
assert "canChooseShape: controller.roundVideoCanChooseShape" in picker
assert "canChooseShape: strongSelf.roundVideoCanChooseShape" in picker

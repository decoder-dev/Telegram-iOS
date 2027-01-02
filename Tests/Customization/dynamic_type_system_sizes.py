"""Portable checks of the actual Dynamic Type mapping and geometry policy.

UIKit TextKit isn't available on Linux. Compile the production enum, body and
list size extensions, slider accessors, resolver and composer metrics with a
minimal deterministic TextKit stand-in. Native SystemTextSizeTests and
ChatTextInputFontMetricsTests compare the real UIKit fonts and measurements.
"""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
preferences = (ROOT / "submodules/TelegramUIPreferences/Sources/PresentationThemeSettings.swift").read_text()
presentation = (ROOT / "submodules/TelegramPresentationData/Sources/PresentationData.swift").read_text()
themes = (ROOT / "submodules/TelegramPresentationData/Sources/ComponentsThemes.swift").read_text()
rows = (ROOT / "submodules/ItemListUI/Sources/ItemListItem.swift").read_text()
slider = (ROOT / "submodules/SettingsUI/Sources/Themes/ThemeSettingsFontSizeItem.swift").read_text()
preview = (ROOT / "submodules/SettingsUI/Sources/Text Size/TextSizeSelectionController.swift").read_text()
composer = (ROOT / "submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources/ChatTextInputFontMetrics.swift").read_text()

def section(source, begin, end):
    return source[source.index(begin):source.index(end)]

font_enum = section(preferences, "public enum PresentationFontSize:", "public enum AutomaticThemeSwitchTimeBasedSetting:")
body = section(themes, "public extension PresentationFontSize {", "public extension ToolbarTheme")
list_sizes = section(rows, "public extension PresentationFontSize {", "public extension ItemListPresentationData {")
slider_accessors = section(slider, "private func fontSizeSliderValue(", "class ThemeSettingsFontSizeItem:")
font_resolver = section(presentation, "private func resolveFontSize(", "public func defaultPresentationData(")
composer_metrics = "\n".join(line for line in composer.splitlines() if not line.startswith("import "))

# The persisted raw values and manual picker must not silently expand with system-only steps.
assert preferences.count("PresentationFontSize(manualRawValue: try container.decodeIfPresent") == 2
assert 'try container.encode(self.fontSize.manualSelection.rawValue, forKey: "f")' in preferences
assert 'try container.encode(self.listsFontSize.manualSelection.rawValue, forKey: "lf")' in preferences
assert "valueCount: PresentationFontSize.manualSizes.count" in slider
assert "fontSize = PresentationFontSize(systemFontSize: pointSize)" in preview
assert "fontSize = presentationThemeSettings.fontSize.manualSelection" in preview
assert "listsFontSize = presentationThemeSettings.listsFontSize.manualSelection" in preview
assert "self.systemFontSizeDisposable = (systemBodyFontSize()" in preview
assert "self.systemFontSizeDisposable?.dispose()" in preview
assert "let pointSize = self.systemFontSize ?? UIFont.preferredFont(forTextStyle: .body).pointSize" in preview
assert "func updatePresentationData(presentationData: PresentationData) {\n        self.presentationData = presentationData" in preview

# Only this stand-in's line heights are synthetic. All enum/mapping/geometry
# policy below is the compiled production Swift; the UIKit-specific result
# is asserted independently by native XCTest.
fixture = r'''
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

struct PresentationThemeSettings {
    var useSystemFont: Bool
    var fontSize: PresentationFontSize
    var listsFontSize: PresentationFontSize
}
struct UIFont {
    let pointSize: CGFloat
    enum TextStyle { case body }
    static func preferredFont(forTextStyle: TextStyle) -> UIFont { return UIFont(pointSize: 53.0) }
}
struct Font {
    static func regular(_ size: CGFloat) -> UIFont { return UIFont(pointSize: size) }
}
enum WritingDirection { case natural }
class NSMutableParagraphStyle {
    var baseWritingDirection: WritingDirection = .natural
}
extension NSAttributedString.Key {
    static let font = NSAttributedString.Key("font")
    static let paragraphStyle = NSAttributedString.Key("paragraphStyle")
}
class NSTextStorage {
    private let pointSize: CGFloat
    init(string: String, attributes: [NSAttributedString.Key: Any]) {
        precondition(string == "A")
        pointSize = (attributes[.font] as! UIFont).pointSize
    }
    func addLayoutManager(_ layout: NSLayoutManager) { layout.pointSize = pointSize }
}
class NSTextContainer {
    init(size: CGSize) { precondition(size.width >= 300.0) }
}
class NSLayoutManager {
    var pointSize: CGFloat = 0.0
    func addTextContainer(_ container: NSTextContainer) {}
    func ensureLayout(for container: NSTextContainer) {}
    func usedRect(for container: NSTextContainer) -> CGRect {
        // Deliberately fractional mock line-height to exercise production rounding.
        return CGRect(x: 0.0, y: 0.0, width: 30.0, height: pointSize * 1.19)
    }
}
public struct UIEdgeInsets: Equatable {
    let top: CGFloat
    let left: CGFloat
    let bottom: CGFloat
    let right: CGFloat
}
let chatTextInputMinFontSize: CGFloat = 5.0
'''

tests = r'''
let manual: [(PresentationFontSize, Int32, CGFloat, CGFloat)] = [
    (.extraSmall, 0, 14, 31), (.small, 1, 15, 31), (.medium, 6, 16, 31),
    (.regular, 2, 17, 31), (.large, 3, 19, 33), (.extraLarge, 4, 23, 38), (.extraLargeX2, 5, 26, 42)
]
precondition(PresentationFontSize.manualSizes == manual.map { $0.0 })
for (index, step) in manual.enumerated() {
    let (size, raw, points, stock) = step
    precondition(size.rawValue == raw && !size.isSystemOnly)
    precondition(PresentationFontSize(manualRawValue: raw) == size)
    precondition(size.manualSelection == size)
    precondition(size.baseDisplaySize == points && size.itemListBaseFontSize == points)
    precondition(size.itemListBaseLabelFontSize == points - 3.0)
    precondition(fontSizeForSliderValue(index) == size && fontSizeSliderValue(size) == index)
    precondition(chatTextInputBaseFontSize(for: size) == points)
    precondition(chatTextInputFieldStockHeight(for: size) == stock)
    precondition(chatTextInputFieldMinHeight(for: size) == stock + 5.0)
}
precondition(fontSizeForSliderValue(-1) == .regular)
precondition(fontSizeForSliderValue(7) == .regular)

let system: [(CGFloat, PresentationFontSize)] = [
    (14, .extraSmall), (15, .small), (16, .medium), (17, .regular), (19, .large),
    (21, .systemExtraExtraLarge), (23, .extraLarge), (28, .accessibilityMedium),
    (33, .accessibilityLarge), (40, .accessibilityExtraLarge), (47, .accessibilityExtraExtraLarge),
    (53, .accessibilityExtraExtraExtraLarge)
]
for (points, expected) in system {
    let size = PresentationFontSize(systemFontSize: points)
    precondition(size == expected && size.baseDisplaySize == points)
    precondition(size.itemListBaseFontSize == points && size.itemListBaseLabelFontSize == points - 3.0)
    precondition(chatTextInputBaseFontSize(for: size) == points)
    if size.isSystemOnly {
        precondition(PresentationFontSize(manualRawValue: size.rawValue) == nil)
        precondition(PresentationFontSize.manualSizes.contains(size.manualSelection))
        precondition(fontSizeSliderValue(size) == (points == 21 ? 4 : 6))
        precondition(chatTextInputFieldStockHeight(for: size) == ceil(points * 1.19 + 10.0))
        precondition(chatTextInputFieldVerticalInsets(for: size) == UIEdgeInsets(top: 7.0, left: 0, bottom: 8.0, right: 0))
    }
    let settings = PresentationThemeSettings(useSystemFont: true, fontSize: .small, listsFontSize: .large)
    let resolved = resolveFontSize(settings: settings, systemFontSize: points)
    precondition(resolved.chat == size && resolved.lists == size)
}
let maximum = PresentationFontSize.accessibilityExtraExtraExtraLarge
precondition(maximum.baseDisplaySize == 53)
precondition(maximum.itemListBaseHeaderFontSize >= 40)
precondition(maximum.itemListBaseLabelFontSize == 50)
precondition(chatTextInputFieldMinHeight(for: maximum) >= 75)
precondition(chatInputHeightLimit(minimum: chatTextInputFieldMinHeight(for: maximum), available: 20, lineHeight: 63) == chatTextInputFieldMinHeight(for: maximum))
precondition(PresentationFontSize(manualRawValue: -1) == nil && PresentationFontSize(manualRawValue: Int32.max) == nil)
for invalid: CGFloat in [.nan, .infinity, -.infinity, 0, -1] {
    precondition(PresentationFontSize(systemFontSize: invalid) == .regular)
}
precondition(PresentationFontSize(systemFontSize: 90) == maximum)
precondition(PresentationFontSize(systemFontSize: 3) == .extraSmall)
let manualSettings = PresentationThemeSettings(useSystemFont: false, fontSize: .systemExtraExtraLarge, listsFontSize: maximum)
let safeManual = resolveFontSize(settings: manualSettings, systemFontSize: 53)
precondition(safeManual.chat == .large && safeManual.lists == .extraLargeX2)
let fallback = resolveFontSize(settings: PresentationThemeSettings(useSystemFont: true, fontSize: .regular, listsFontSize: .regular))
precondition(fallback.chat == maximum && fallback.lists == maximum)
// Cached synthetic measurements must grow through the newly admitted accessibility sizes.
var previous: CGFloat = 0.0
for (_, size) in system where size.isSystemOnly {
    let height = chatTextInputFieldMinHeight(for: size)
    precondition(height > previous)
    previous = height
}
print("Dynamic Type: 12 system point sizes, 7 unchanged manual steps and raw values, resolver, row sizes, and composer policy passed.")
'''
with tempfile.TemporaryDirectory(prefix="banana-dynamic-type-") as tmp:
    path = Path(tmp) / "main.swift"
    path.write_text("\n".join([fixture, font_enum, body, list_sizes, slider_accessors, font_resolver, composer_metrics, tests]), encoding="utf-8")
    binary = Path(tmp) / "checks"
    subprocess.run(["swiftc", "-module-cache-path", str(Path(tmp) / "modules"), str(path), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)

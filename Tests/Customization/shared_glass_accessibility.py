"""Portable exercises of the shared glass controls' production Swift.

UIKit is unavailable on Linux. Compile the exact action target bodies and
reading-order function with small structural stubs; source checks pin the
view's UIKit wiring. These tests complement (not replace) ComponentFlowTests
and GlassBackgroundComponentTests on iOS.
"""
from pathlib import Path
import subprocess
import tempfile

ROOT = Path(__file__).resolve().parents[2]
COMPONENTS = ROOT / "submodules/TelegramUI/Components"
bar = (COMPONENTS / "GlassBarButtonComponent/Sources/GlassBarButtonComponent.swift").read_text()
glass = (COMPONENTS / "GlassBackgroundComponent/Sources/GlassBackgroundComponent.swift").read_text()

# All three activation paths must share the same current-state decision.
targets = bar[bar.index("        @objc private func pressed()"):bar.index("        override public func hitTest(")]
targets = targets.replace("@objc private func pressed()", "func pressed()")
targets = targets.replace("override public func accessibilityActivate()", "func accessibilityActivate()")
targets = targets.replace("@objc private func onTapGesture(", "func onTapGesture(")
order = glass[glass.index("private func glassAccessibilityElements("):glass.index("public class GlassBackgroundView:")]

# These are source guards only, not claims about UIKit rendering.
assert "guard self.component?.isVisible != false else" in bar
assert "self.containerView.isEnabled = component.isEnabled && component.isVisible" in bar
assert "if !component.isVisible {\n                self.isAccessibilityElement = false\n                self.accessibilityElementsHidden = true" in bar
assert bar.count("isInteractive: component.isEnabled && component.isVisible, isVisible: component.isVisible") == 2
assert "guard !UIAccessibility.isReduceMotionEnabled else {\n                    self.containerView.layer.removeAnimation(forKey: \"transform.scale\")" in bar
assert "let transition: ComponentTransition = UIAccessibility.isReduceMotionEnabled ? .immediate : transition" in bar
assert "name: UIAccessibility.reduceMotionStatusDidChangeNotification" in bar
assert glass.count("layoutDirection: self.effectiveUserInterfaceLayoutDirection") == 2
assert glass.count("if self.alpha < 0.01 {") == 3

fixture = r'''
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

enum UIUserInterfaceLayoutDirection {
    case leftToRight, rightToLeft
}
class UIView {
    let name: String
    var frame: CGRect
    var isHidden: Bool = false
    var alpha: CGFloat = 1
    var accessibilityElementsHidden: Bool = false
    var isAccessibilityElement: Bool = true
    var clipsToBounds: Bool = false

    init(_ name: String, _ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat) {
        self.name = name
        self.frame = CGRect(x: x, y: y, width: width, height: height)
    }
}
enum GestureState {
    case possible, ended
}
struct UITapGestureRecognizer {
    let state: GestureState
}
struct Component {
    let isEnabled: Bool
    let isVisible: Bool
    let action: ((Button) -> Void)?
}
class Button {
    var component: Component?
    var isAccessibilityElement = true
    var accessibilityElementsHidden = false
'''
checks = r'''
let button = Button()
for mask in 0..<32 {
    let enabled = (mask & 1) != 0
    let visible = (mask & 2) != 0
    let hasAction = (mask & 4) != 0
    let axElement = (mask & 8) != 0
    let axHidden = (mask & 16) != 0
    var calls = 0
    button.component = Component(isEnabled: enabled, isVisible: visible,
        action: hasAction ? { _ in calls += 1 } : nil)
    button.isAccessibilityElement = axElement
    button.accessibilityElementsHidden = axHidden
    let canActivate = enabled && visible && hasAction
    button.pressed()
    precondition(calls == (canActivate ? 1 : 0))
    button.onTapGesture(UITapGestureRecognizer(state: .possible))
    precondition(calls == (canActivate ? 1 : 0))
    button.onTapGesture(UITapGestureRecognizer(state: .ended))
    precondition(calls == (canActivate ? 2 : 0))
    let canAccess = canActivate && axElement && !axHidden
    precondition(button.accessibilityActivate() == canAccess)
    precondition(calls == (canActivate ? 2 : 0) + (canAccess ? 1 : 0))
}
button.component = nil
button.pressed()
button.onTapGesture(UITapGestureRecognizer(state: .ended))
precondition(!button.accessibilityActivate())
print("32 actual action-target state combinations + missing component passed")

func labels(_ values: [Any]) -> [String] {
    return values.map { ($0 as! UIView).name }
}
let left = UIView("left", 10, 10, 40, 40)
let top = UIView("top", 90, 10, 230, 20)
let bottom = UIView("bottom", 190, 30, 130, 20)
let right = UIView("right", 340, 10, 40, 40)
let next = UIView("next", 340, 100, 40, 40)
let hidden = UIView("hidden", 30, 10, 20, 40)
hidden.isHidden = true
let transparent = UIView("transparent", 50, 10, 20, 40)
transparent.alpha = 0
let excluded = UIView("excluded", 80, 10, 20, 40)
excluded.accessibilityElementsHidden = true
let scaledOut = UIView("scaledOut", 330, 10, 0.1, 0.1)
let views = [next, bottom, left, right, hidden, transparent, scaledOut, top, excluded]
precondition(labels(glassAccessibilityElements(views, layoutDirection: .leftToRight)) ==
    ["left", "top", "bottom", "right", "next"])
precondition(labels(glassAccessibilityElements(views, layoutDirection: .rightToLeft)) ==
    ["right", "top", "bottom", "left", "next"])
print("Actual glass reading order, RTL/LTR and hidden/scaled items passed")
'''
with tempfile.TemporaryDirectory(prefix="banana-glass-accessibility-") as tmp:
    path = Path(tmp) / "main.swift"
    # Close Button before inserting the global reading-order function so both
    # the fixture and the production method bodies have their original scope.
    path.write_text(fixture + targets + "\n}\n" + order + checks, encoding="utf-8")
    binary = Path(tmp) / "checks"
    subprocess.run(["swiftc", "-module-cache-path", str(Path(tmp) / "modules"), str(path), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)

"""Run actual row-touch and drag callback bodies with minimal host substitutes."""
from pathlib import Path
import tempfile, subprocess
ROOT = Path(__file__).resolve().parents[2]
source = (ROOT / "submodules/ItemListUI/Sources/Items/ItemListSwitchItem.swift").read_text()
def member(start):
    i = source.index(start)
    j = source.index("\n    }", i) + len("\n    }")
    return source[i:j].replace("@objc private ", "").replace("override public ", "")
fixture = """
import Foundation
enum UIAccessibility { static var isReduceMotionEnabled = false }
enum Direction { case leftToRight, rightToLeft }
class View { var effectiveUserInterfaceLayoutDirection = Direction.leftToRight }
class UISwitch: View { var isOn = false }
enum GestureState { case ended, changed }
class UITapGestureRecognizer { var state = GestureState.ended }
class UIPanGestureRecognizer: UITapGestureRecognizer {
    var dx: CGFloat = 0
    func translation(in view: View) -> CGPoint { CGPoint(x: dx, y: 0) }
}
final class SwitchNode {
    let view: View = UISwitch()
    var isOn: Bool { (view as! UISwitch).isOn }
    func setOn(_ value: Bool, animated: Bool) { (view as! UISwitch).isOn = value }
}
final class Item {
    var rowWideToggle = true
    var action: (() -> Void)?
    var enableInteractiveChanges = true
    var enabled = true
    var displayLocked = false
    var calls: [Bool] = []
    var disabledCalls = 0
    func updated(_ value: Bool) { calls.append(value) }
    func activatedWhileDisabled() { disabledCalls += 1 }
}
final class Node {
    let view = View()
    let switchNode = SwitchNode()
    var item: Item?
"""
fixture += member("    override public func accessibilityActivate()") + "\n"
fixture += member("    @objc private func rowWideSwitchDragged(") + "\n"
fixture += member("    @objc private func tapGesture(") + "\n}\n"
fixture += """
let node = Node(), item = Item()
node.item = item
let tap = UITapGestureRecognizer()
node.tapGesture(tap)
precondition(item.calls == [true] && node.switchNode.isOn)
node.tapGesture(tap)
precondition(item.calls == [true, false] && !node.switchNode.isOn)
let pan = UIPanGestureRecognizer()
pan.dx = 20
node.rowWideSwitchDragged(pan)
node.rowWideSwitchDragged(pan)
precondition(item.calls == [true, false, true] && node.switchNode.isOn)
pan.dx = -20
node.rowWideSwitchDragged(pan)
precondition(item.calls == [true, false, true, false] && !node.switchNode.isOn)
item.enabled = false
node.tapGesture(tap)
node.rowWideSwitchDragged(pan)
precondition(item.calls.count == 4 && item.disabledCalls == 1 && !node.switchNode.isOn)
item.enabled = true; item.displayLocked = true
node.tapGesture(tap)
precondition(item.calls.count == 4 && item.disabledCalls == 2)
item.displayLocked = false
item.action = {}
node.tapGesture(tap)
precondition(item.calls.count == 5) // original native-overlay behavior, not opt-in
print("Actual row/tap/drag callback bodies: exactly once, disabled/locked unchanged.")
"""
with tempfile.TemporaryDirectory() as tmp:
    p = Path(tmp)
    main = p / "main.swift"
    main.write_text(fixture)
    binary = p / "run"
    subprocess.run(["swiftc", str(main), "-o", str(binary)], check=True)
    subprocess.run([str(binary)], check=True)
assert "rowWideToggle: Bool = false" in source
assert "item.rowWideToggle && item.action == nil" in source
assert "switchView.isUserInteractionEnabled = false" in source and "switchTapRecognizer?.require(toFail: pan)" in source
assert "abs(velocity.x) > abs(velocity.y)" in source
assert "override public func gestureRecognizerShouldBegin(" in source
assert "return super.gestureRecognizerShouldBegin(gestureRecognizer)" in source
assert "switchGestureNode.frame = rowWideToggle ? CGRect" in source
extras = (ROOT / "submodules/SettingsUI/Sources/ForkExtrasController.swift").read_text()
assert "rowWideToggle: id == 1827" in extras
assert "updated: arguments.updateSimpleMode, rowWideToggle: true" in extras
print("Scoped opt-in, one tap overlay, track-only drag, default unchanged.")

"""Exercise production row activation paths; UIKit rendering has separate native tests."""
import pathlib
import subprocess
import sys
import tempfile

root = pathlib.Path(__file__).resolve().parents[2]
action = (root / 'submodules/ItemListUI/Sources/Items/ItemListActionItem.swift').read_text()
choice = (root / 'submodules/ItemListUI/Sources/Items/ItemListCheckboxItem.swift').read_text()


toggle = (root / 'submodules/ItemListUI/Sources/Items/ItemListSwitchItem.swift').read_text(encoding='utf8')


expandable = (root / 'submodules/ItemListUI/Sources/Items/ItemListExpandableSwitchItem.swift').read_text(encoding='utf8')


def member(source, start):
    begin = source.index(start)
    end = source.index('\n    }', begin) + len('\n    }')
    return source[begin:end].replace('override ', '')


def activation(source):
    begin = source.index('        self.activateArea.activate = ')
    end = source.index('\n        }', begin) + len('\n        }')
    return source[begin:end]


assert activation(toggle) == activation(expandable)
for method in ('    override public func accessibilityActivate()', '    @objc private func switchValueChanged('):
    assert member(toggle, method) == member(expandable, method)
for row in (toggle, expandable):
    assert 'strongSelf.switchNode.setOn(item.value' in row
    assert 'switchView.isUserInteractionEnabled = item.enableInteractiveChanges && item.enabled && !item.displayLocked' in row

fixture = '''
enum ItemListActionKind { case generic, destructive, neutral, disabled }
final class ListView {
    var clears = 0
    func clearHighlightAnimated(_ animated: Bool) { clears += 1 }
}
final class Area { var activate: (() -> Bool)? }
final class ActionItem {
    var kind = ItemListActionKind.generic
    var clearHighlightAutomatically = true
    var action: () -> Void = {}
    var longTapAction: (() -> Void)?
'''
fixture += member(action, '    public var selectable: Bool') + '\n'
fixture += member(action, '    public func selected(listView: ListView)')
fixture += '''
}
final class ChoiceItem {
    var enabled = true
    var action: () -> Void = {}
'''
fixture += member(choice, '    public var selectable: Bool') + '\n'
fixture += member(choice, '    public func selected(listView: ListView)')
fixture += '\n}\nfinal class ActionNode {\n    var item: ActionItem?\n    let activateArea = Area()\n    init() {\n'
fixture += activation(action) + '\n    }\n'
fixture += member(action, '    override public func longTapped()') + '\n'
fixture += member(action, '    override public var canBeLongTapped: Bool')
fixture += '\n}\nfinal class ChoiceNode {\n    var item: ChoiceItem?\n    let activateArea = Area()\n    init() {\n'
fixture += activation(choice) + '\n    }\n}\n'
fixture += '''
enum UIAccessibility { static var isReduceMotionEnabled = false }
final class ToggleItem {
    var enabled = true
    var displayLocked = false
    var enableInteractiveChanges = true
    var explanations = 0
    var updates: [Bool] = []
    func activatedWhileDisabled() { explanations += 1 }
    func updated(_ value: Bool) { updates.append(value) }
}
final class Toggle {
    var isOn = false
    var animated = false
    func setOn(_ value: Bool, animated: Bool) {
        self.isOn = value
        self.animated = animated
    }
}
final class ToggleNode {
    let switchNode = Toggle()
    var item: ToggleItem?
    let activateArea = Area()
    init() {
'''
fixture += activation(toggle) + '\n    }\n'
fixture += member(toggle, '    override public func accessibilityActivate()')
fixture += '''
}
for flags in 0..<32 {
    let node = ToggleNode()
    precondition(node.activateArea.activate?() == false)
    let item = ToggleItem()
    item.enabled = flags & 1 != 0
    item.displayLocked = flags & 2 != 0
    item.enableInteractiveChanges = flags & 4 != 0
    UIAccessibility.isReduceMotionEnabled = flags & 8 != 0
    let initial = flags & 16 != 0
    node.switchNode.isOn = initial
    node.item = item
    precondition(node.activateArea.activate?() == true)
    let allowed = item.enabled && !item.displayLocked
    precondition(item.explanations == (allowed ? 0 : 1))
    precondition(item.updates == (allowed ? [!initial] : []))
    let immediate = allowed && item.enableInteractiveChanges
    precondition(node.switchNode.isOn == (immediate ? !initial : initial))
    precondition(node.switchNode.animated == (immediate && !UIAccessibility.isReduceMotionEnabled))
}
let list = ListView()
let actionNode = ActionNode()
precondition(actionNode.activateArea.activate?() == false)
let actionItem = ActionItem()
actionNode.item = actionItem
var taps = 0
var holds = 0
actionItem.action = { taps += 1 }
actionItem.longTapAction = { holds += 1 }
for kind: ItemListActionKind in [.generic, .disabled, .destructive, .neutral, .disabled] {
    actionItem.kind = kind
    let active = kind != .disabled
    let previousTaps = taps
    let previousHolds = holds
    precondition(actionItem.selectable == active)
    actionItem.selected(listView: list)
    precondition(actionNode.activateArea.activate?() == active)
    precondition(actionNode.canBeLongTapped == active)
    actionNode.longTapped()
    precondition(taps == previousTaps + (active ? 2 : 0))
    precondition(holds == previousHolds + (active ? 1 : 0))
}
let choiceNode = ChoiceNode()
precondition(choiceNode.activateArea.activate?() == false)
let choiceItem = ChoiceItem()
choiceNode.item = choiceItem
choiceItem.action = { taps += 1 }
for enabled in [true, false, true, false] {
    choiceItem.enabled = enabled
    let previous = taps
    precondition(choiceItem.selectable == enabled)
    choiceItem.selected(listView: list)
    precondition(choiceNode.activateArea.activate?() == enabled)
    precondition(taps == previous + (enabled ? 2 : 0))
}
print("Settings actions: touch, VoiceOver, long press and reuse respect disabled state")
'''
with tempfile.TemporaryDirectory(prefix='liquid-settings-actions-') as directory:
    path = pathlib.Path(directory) / 'main.swift'
    path.write_text(fixture)
    executable = path.with_name('settings.exe' if sys.platform == 'win32' else 'settings')
    subprocess.run(['swiftc', str(path), '-o', str(executable)], check=True, cwd=root)
    subprocess.run([str(executable)], check=True, cwd=root)

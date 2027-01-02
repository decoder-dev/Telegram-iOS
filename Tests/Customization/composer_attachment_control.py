"""Exercise the actual composer attachment state policy and its action wiring."""
from pathlib import Path
import subprocess
import tempfile

root = Path(__file__).resolve().parents[2]
base = root / 'submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode/Sources'
policy = base / 'ChatInputAttachmentControlPolicy.swift'
fixture = r'''
var checked = 0
let bools = [false, true]
for display in bools {
    for media in bools {
        for recording in bools {
            for dictating in bools {
                for draft in bools {
                    for custom in bools {
                        let state = ChatInputAttachmentControlPolicy(displayMediaButton: display, isMediaEnabled: media, isRecording: recording, isDictating: dictating, hasMediaDraft: draft, hasCustomLeftAction: custom)
                        let shown = display && !recording
                        let enabled = shown && media
                        let discards = dictating || (draft && !custom)
                        precondition(state.isVisible == shown)
                        precondition(state.isEnabled == enabled)
                        precondition(state.discardsInput == discards)
                        precondition(state.allowsSecondaryActions == (enabled && !discards))
                        checked += 1
                    }
                }
            }
        }
    }
}
print("Composer attachment: \(checked) executed production policy combinations passed.")
'''
with tempfile.TemporaryDirectory(prefix='banana-composer-attachment-') as tmp:
    main = Path(tmp) / 'main.swift'
    executable = Path(tmp) / 'composer-attachment'
    main.write_text(fixture, encoding='utf-8')
    subprocess.run(['swiftc', '-warnings-as-errors', '-module-cache-path', str(Path(tmp) / 'swift-cache'), str(policy), str(main), '-o', str(executable)], check=True)
    subprocess.run([str(executable)], check=True)

source = (base / 'ChatTextInputPanelNode.swift').read_text(encoding='utf-8')
dictation = (base / 'ChatTextInputPanelDictation.swift').read_text(encoding='utf-8')
assert 'let isDictating = self.dictationStorage?.isDictating ?? false\n        let attachmentControl = ChatInputAttachmentControlPolicy(' in source
assert 'self.attachmentButton.isEnabled = attachmentControl.isEnabled' in source
assert 'self.attachmentButton.accessibilityTraits = attachmentControl.isEnabled ? [.button] : [.button, .notEnabled]' in source
assert 'self.attachmentButton.isAccessibilityElement = attachmentControl.isVisible' in source
assert 'self.attachmentButton.accessibilityElementsHidden = !attachmentControl.isVisible' in source
assert 'if attachmentControl.discardsInput {\n            self.attachmentButton.accessibilityLabel = interfaceState.strings.VoiceOver_MessageContextDelete' in source
assert 'self.attachmentAllowsSecondaryActions = attachmentControl.allowsSecondaryActions\n            self.updateDictationAccessibilityAction()' in source
assert 'guard self.attachmentAllowsSecondaryActions, let strings = self.strings else {' in source
for action in ('accessibilityOpenAICompose()', 'accessibilityOpenOfflineDictation()', 'attachmentButtonHeld(_ recognizer: UILongPressGestureRecognizer)'):
    body = source.split('private func ' + action, 1)[1].split('\n    }', 1)[0]
    assert 'guard self.attachmentAllowsSecondaryActions,' in body
assert 'if self.dictationStorage?.attachmentTapped() == true' in source
assert 'return self.current?.showsListeningControls ?? false' in dictation
assert 'guard let current = self.current, current.showsListeningControls else {\n            return false\n        }\n        self.discard()' in dictation
print('Composer source wiring: visible/disabled role and discard label match the real control action; contextual secondary actions are guarded.')

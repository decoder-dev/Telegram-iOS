"""Run the production camera geometry against compact and keyboard-transition layouts."""
import pathlib
import subprocess
import tempfile

root = pathlib.Path(__file__).resolve().parents[2]
source = (root / 'submodules/TelegramUI/Components/VideoMessageCameraScreen/Sources/VideoMessageCameraLayout.swift').read_text()
# The geometry type is Foundation-only. The rest of the file uses UIKit and Display.
touch_start = source.index('func videoMessageCameraPassesTouchToInputPanel(')
touch_end = source.index('\n}', touch_start) + 2
source = 'import Foundation\nimport CoreGraphics\n' + source[touch_start:touch_end] + '\n' + source[source.index('struct VideoMessageCameraLayout {'):]
fixture = source + r'''
var cases = 0
for width: CGFloat in [320, 375, 393, 402, 430, 768, 1024] {
    for height: CGFloat in [568, 667, 852, 874, 932, 1366] {
        for keyboard: CGFloat in [0, 216, 336, 380] {
            let contentHeight = height - max(34, keyboard) - 48 - 8
            let topInset: CGFloat = 79
            // Below this size even a 1 pt preview cannot fit; these are not supported
            // portrait recording layouts. All screenshot and compact phone sizes fit.
            if contentHeight < topInset + 123 { continue }
            let side = min(369, width - 24)
            let preferredX: CGFloat = (width - side) / 2.0
            let centerY: CGFloat = (height - keyboard) * 0.4
            let preferredY: CGFloat = max(55.0, centerY - side / 2.0)
            let preferred = CGRect(x: preferredX, y: preferredY, width: side, height: side)
            let layout = VideoMessageCameraLayout(preferredPreviewFrame: preferred, containerSize: CGSize(width: width, height: contentHeight), topInset: topInset)
            let cameraButtons = CGRect(x: 8, y: contentHeight - 48, width: 91, height: 40)
            precondition(layout.previewFrame.minY >= topInset)
            precondition(layout.previewFrame.width > 0 && layout.previewFrame.width == layout.previewFrame.height)
            precondition(layout.previewFrame.minX >= 0 && layout.previewFrame.maxX <= width)
            precondition(layout.zoomFrame.minY >= layout.previewFrame.maxY + 10 - 0.001)
            precondition(layout.zoomFrame.maxY <= cameraButtons.minY - 8 + 0.001)
            precondition(!layout.zoomFrame.intersects(cameraButtons))
            precondition(abs(layout.zoomFrame.midX - width / 2) < 0.001)
            cases += 1
        }
    }
}
// A tall screen retains its full-size circle and its preferred placement.
let preferred = CGRect(x: 16.5, y: 155.5, width: 369, height: 369)
let tall = VideoMessageCameraLayout(preferredPreviewFrame: preferred, containerSize: CGSize(width: 402, height: 784), topInset: 79)
precondition(tall.previewFrame == preferred)
// Asymmetric safe-area placement must keep the circle on its original axis.
let asymmetric = CGRect(x: 12, y: 79, width: 300, height: 300)
let compact = VideoMessageCameraLayout(preferredPreviewFrame: asymmetric, containerSize: CGSize(width: 402, height: 420), topInset: 79)
precondition(compact.previewFrame.midX == asymmetric.midX)
let panel = CGRect(x: 0, y: 400, width: 400, height: 48)
precondition(videoMessageCameraPassesTouchToInputPanel(y: 420, layoutHeight: 700, bottomInset: 0, inputPanelFrame: panel, hasInputNode: true))
precondition(!videoMessageCameraPassesTouchToInputPanel(y: 500, layoutHeight: 700, bottomInset: 0, inputPanelFrame: panel, hasInputNode: true))
precondition(videoMessageCameraPassesTouchToInputPanel(y: 680, layoutHeight: 700, bottomInset: 0, inputPanelFrame: panel, hasInputNode: false))
print("Round-video geometry passed: \(cases) layouts, keyboard transitions, compact and asymmetric screens")
'''

with tempfile.TemporaryDirectory() as directory:
    path = pathlib.Path(directory) / 'main.swift'
    path.write_text(fixture)
    subprocess.run(['swift', str(path)], check=True, timeout=120)

controller = (root / 'submodules/TelegramUI/Sources/ChatController.swift').read_text()
recording = controller[controller.index('self.videoRecorderDisposable = (self.videoRecorder.get()'):]
assert recording.index('strongSelf.chatDisplayNode.dismissInput()') < recording.index('strongSelf.updateChatPresentationInterfaceState(')

screen = (root / 'submodules/TelegramUI/Components/VideoMessageCameraScreen/Sources/VideoMessageCameraScreen.swift').read_text()
node_start = screen.index('public class VideoMessageCameraScreen:')
hit_test = screen[screen.index('override func hitTest(', node_start):screen.index('fileprivate func maybePresentTooltips()')]
assert hit_test.index('self.zoomControlsView.hitTest(') < hit_test.index('videoMessageCameraPreviewClaimsTouch(')
assert '!self.isComponentControl(result)' in hit_test
assert 'videoMessageCameraPassesTouchToInputPanel(' in hit_test
assert 'inputPanelFrame: controller.inputPanelFrame.0' in hit_test
assert 'hasInputNode: controller.inputPanelFrame.1' in hit_test
assert 'overInputPanel: passesToInputPanel' in hit_test
assert 'if passesToInputPanel, let layout = self.validLayout' in hit_test
zoom_control = screen[screen.index('private final class RoundVideoZoomControl:'):screen.index('// Keep useful zoom reachable')]
assert 'self.layer.contents = generateImage(' in zoom_control
assert 'return result is UIButton ? result : self' in zoom_control
print('Keyboard dismissal ordering and zoom touch routing passed')

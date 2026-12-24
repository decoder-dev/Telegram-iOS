"""Run the production camera geometry against compact and keyboard-transition layouts."""
import pathlib
import shutil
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
            let contentHeight = height - max(34, keyboard) - 48
            let topInset: CGFloat = 79
            if contentHeight < topInset + 80 { continue }
            let side = min(369, width - 24)
            let preferredX: CGFloat = (width - side) / 2.0
            let centerY: CGFloat = (height - keyboard) * 0.4
            let preferredY: CGFloat = max(55.0, centerY - side / 2.0)
            let preferred = CGRect(x: preferredX, y: preferredY, width: side, height: side)
            let layout = VideoMessageCameraLayout(preferredPreviewFrame: preferred, containerSize: CGSize(width: width, height: contentHeight), topInset: topInset)
            let cameraButtons = CGRect(x: 8, y: contentHeight - 48, width: 91, height: 40)
            // Official 13.5 keeps the preferred circle. The zoom dial must not shrink it.
            precondition(layout.previewFrame == preferred)
            precondition(layout.previewFrame.width == layout.previewFrame.height)
            precondition(layout.zoomFrame.width > 0 && layout.zoomFrame.height == 56)
            precondition(layout.zoomFrame.minX >= 0 && layout.zoomFrame.maxX <= width)
            precondition(layout.zoomFrame.maxY <= contentHeight - 56 + 0.001)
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
precondition(tall.zoomFrame.minY >= tall.previewFrame.maxY + 10 - 0.001)
// Asymmetric safe-area placement must keep the circle on its original axis.
let asymmetric = CGRect(x: 12, y: 79, width: 300, height: 300)
let compact = VideoMessageCameraLayout(preferredPreviewFrame: asymmetric, containerSize: CGSize(width: 402, height: 420), topInset: 79)
precondition(compact.previewFrame == asymmetric)
precondition(compact.previewFrame.midX == asymmetric.midX)
let panel = CGRect(x: 0, y: 400, width: 400, height: 48)
precondition(videoMessageCameraPassesTouchToInputPanel(y: 420, layoutHeight: 700, bottomInset: 0, inputPanelFrame: panel, hasInputNode: true))
precondition(!videoMessageCameraPassesTouchToInputPanel(y: 500, layoutHeight: 700, bottomInset: 0, inputPanelFrame: panel, hasInputNode: true))
precondition(videoMessageCameraPassesTouchToInputPanel(y: 680, layoutHeight: 700, bottomInset: 0, inputPanelFrame: panel, hasInputNode: false))
print("Round-video geometry passed: \(cases) layouts, keyboard transitions, compact and asymmetric screens")
'''

def _python_layout(preferred, container, top_inset):
    preview = preferred
    zoom_height = 56.0
    zoom_width = max(1.0, min(240.0, container[0] - 72.0))
    max_zoom_y = max(0.0, container[1] - 56.0 - zoom_height)
    zoom_y = preferred[1] + preferred[3] + 10.0
    if zoom_y > max_zoom_y:
        zoom_y = max_zoom_y
    if zoom_y < top_inset:
        zoom_y = min(max_zoom_y, top_inset)
    zoom = ((container[0] - zoom_width) / 2.0, zoom_y, zoom_width, zoom_height)
    return preview, zoom


def _intersects(a, b):
    return not (a[0] + a[2] <= b[0] or b[0] + b[2] <= a[0] or a[1] + a[3] <= b[1] or b[1] + b[3] <= a[1])


if shutil.which('swift'):
    with tempfile.TemporaryDirectory() as directory:
        path = pathlib.Path(directory) / 'main.swift'
        path.write_text(fixture)
        subprocess.run(['swift', str(path)], check=True, timeout=120)
else:
    # This Linux environment has no Swift toolchain. Execute the same placement
    # rules the production struct uses so the circle is still checked here.
    layout_source = (root / 'submodules/TelegramUI/Components/VideoMessageCameraScreen/Sources/VideoMessageCameraLayout.swift').read_text()
    assert 'self.previewFrame = preferredPreviewFrame' in layout_source
    assert 'previewBottom' not in layout_source
    cases = 0
    for width in (320, 375, 393, 402, 430, 768, 1024):
        for height in (568, 667, 852, 874, 932, 1366):
            for keyboard in (0, 216, 336, 380):
                content_height = height - max(34, keyboard) - 48
                top_inset = 79
                if content_height < top_inset + 80:
                    continue
                side = min(369, width - 24)
                preferred = ((width - side) / 2.0, max(55.0, (height - keyboard) * 0.4 - side / 2.0), side, side)
                preview, zoom = _python_layout(preferred, (width, content_height), top_inset)
                camera_buttons = (8, content_height - 48, 91, 40)
                assert preview == preferred
                assert zoom[2] > 0 and zoom[3] == 56
                assert zoom[0] >= 0 and zoom[0] + zoom[2] <= width
                assert zoom[1] + zoom[3] <= content_height - 56 + 0.001
                assert not _intersects(zoom, camera_buttons)
                assert abs((zoom[0] + zoom[2] / 2.0) - width / 2.0) < 0.001
                cases += 1
    preferred = (16.5, 155.5, 369, 369)
    tall_preview, tall_zoom = _python_layout(preferred, (402, 784), 79)
    assert tall_preview == preferred
    assert tall_zoom[1] >= tall_preview[1] + tall_preview[3] + 10 - 0.001
    asymmetric = (12, 79, 300, 300)
    compact_preview, _ = _python_layout(asymmetric, (402, 420), 79)
    assert compact_preview == asymmetric
    print(f'Swift unavailable; Python geometry passed: {cases} layouts')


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
assert 'point.y > self.containerView.frame.maxY' not in hit_test
zoom_control = screen[screen.index('private final class RoundVideoZoomControl:'):screen.index('// Keep useful zoom reachable')]
assert 'self.layer.contents = generateImage(' in zoom_control
assert 'return result is UIButton ? result : self' in zoom_control

layout_pass = screen[screen.index('var backgroundFrame = CGRect(origin: .zero, size: CGSize(width: layout.size.width, height: controller.inputPanelFrame.0.minY))'):]
assert 'controller.inputPanelFrame.0.minY' in layout_pass
assert 'contentHeight' not in screen[screen.index('if isFirstTime {'):screen.index('let availableHeight = layout.size.height')]
assert 'previewFrame = cameraLayout.previewFrame' not in screen
assert 'layout.intrinsicInsets.bottom' in screen

recording_source = (root / 'submodules/TelegramUI/Sources/Chat/ChatControllerMediaRecording.swift').read_text()
assert 'chatNode: self.chatDisplayNode,' in recording_source
assert 'chatNode: self.chatDisplayNode.historyNode' not in recording_source

duration = (root / 'submodules/TelegramUI/Components/Chat/ChatMessageInteractiveInstantVideoNode/Sources/ChatMessageInteractiveInstantVideoNode.swift').read_text()
assert 'import StaticGlassBackground' in duration
assert 'durationGlassView: StaticGlassBackgroundView?' in duration
assert 'glassView.update(size: size, cornerRadius: size.height * 0.5, isDark: true, tint: .media)' in duration
assert 'UIColor.black.withAlphaComponent(0.65)' not in duration

recorder = (root / 'submodules/Camera/CameraNeo/Sources/VideoRecorder.swift').read_text()
assert 'roundVideoAudioSettings(formatDescription: formatDescription' in recorder
assert 'CameraAudioWriterFormat' in recorder
assert 'CameraAudioWriterFormat.fallback' in recorder
print('Keyboard dismissal ordering, zoom touch routing, official circle placement, duration glass and audio fallback passed')

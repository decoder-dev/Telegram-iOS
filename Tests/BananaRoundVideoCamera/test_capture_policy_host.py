"""Host Swift policy tests + structural checks. Native camera, audio, and rendering require an iPhone."""
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
CAM = ROOT / 'submodules/TelegramUI/Components/DualVideoMessage/DualVideoMessageCamera/Sources'
def swift(name):
    return (CAM / (name + '.swift')).read_text()

class CameraHost(unittest.TestCase):
    def test_production_policy_and_gesture_routes(self):
        features = swift('Premium/DualVideoMessageFeatures').split('/// The recording screen',1)[1].split('extension DualVideoMessageFeatures {',1)[0]
        panel = (ROOT / 'submodules/ChatPresentationInterfaceState/Sources/ChatPanelInterfaceInteraction.swift').read_text()
        route = panel[panel.index('public enum ChatFinishMediaRecordingAction'):panel.index('public final class ChatPanelInterfaceInteractionStatuses')]
        availability = swift('DualVideoMessageAvailability')
        predicate = availability[availability.index('    public static func isRecordingEnabled(isSwitchOn:'):availability.index('    public static func isRecordingEnabled(context:')]
        code = swift('Capture/BananaDualVideoCapturePolicy') + '\n' + route + '\n'
        code += 'public enum DualRoundVideoShape: Equatable { case circle, heart, hexagon, squircle }\n'
        code += '/// The recording screen' + features + '\nenum Availability {\n' + predicate + '}\n'
        code += """
var n = 0
func check(_ p: Bool) { n += 1; precondition(p) }
check(!BananaDualVideoCapturePolicy.rawAtlasDeliveryVerified)
let bs = [false, true]
for primary in bs { for dual in bs {
    check(BananaDualVideoCapturePolicy.permitsLens(isPrimary: primary, explicitlyDual: dual) == (primary || dual))
} }
for enabled in bs { for kill in bs { for os in bs {
    check(Availability.isRecordingEnabled(isSwitchOn: enabled, killswitchValue: kill ? false : nil, isIOS17OrLater: os) == (enabled && !kill && os))
} } }
for grant in bs { for premium in bs { for purchaseBlocked in bs { for supported in bs {
    let f = DualVideoMessageFeatures.resolve(killswitchValue: grant ? false : nil, isPremium: premium, isPurchaseBlocked: purchaseBlocked, isDualSupported: supported)
    let wanted: DualVideoMessageFeatures.State = grant || premium ? .open : purchaseBlocked ? .absent : .locked
    check(f.shapes == wanted); check(f.effects == wanted); check(f.dual == (supported ? wanted : .absent))
    check(f.startShape(remembered: .heart) == (wanted == .open ? .heart : .circle))
} } } }
for voiceActive in bs { for dualScreen in bs {
    for (action, expected): (ChatFinishMediaRecordingAction, ChatDualRecorderRoute) in [
        (.send(viewOnce:false), .sendHeldRecording), (.preview, .stopHeldRecording), (.dismiss, .cancelHeldRecording), (.pause,.ignore), (.dictate,.ignore)
    ] { check(action.dualRecorderRoute(hasAudioRecorder: voiceActive, hasDualScreen: dualScreen) == (!voiceActive && dualScreen ? expected : .notDual)) }
} }
print("policy assertions: \\(n)")
"""
        with tempfile.TemporaryDirectory() as d:
            source = Path(d) / 'main.swift'
            exe = Path(d) / 'test'
            source.write_text(code)
            subprocess.run([os.environ.get('SWIFTC', 'swiftc'), str(source), '-o', str(exe)], check=True)
            self.assertEqual(subprocess.check_output([str(exe)], text=True).strip(), 'policy assertions: 97')

    def test_admission_before_av_input_and_resource_store(self):
        capture = swift('Capture/AVDualCameraSource')
        self.assertIn('self.session.removeInput(input)', capture)
        self.assertIn('self.allowedOutputIDs.removeAll()', capture)
        self.assertIn('self.appliedGeneration == self.requestGeneration', capture)
        self.assertIn('guard self.hasCapturePermission() else', capture)
        pipeline = swift('Rendering/DualRoundVideoPipeline')
        self.assertIn('self.images.removeValue(forKey: hidden)', pipeline)
        self.assertIn('self.frames.removeValue(forKey: hidden)', pipeline)
        example = pipeline.split('private func process(_ sampleBuffer:', 1)[1]
        self.assertLess(example.index('guard BananaDualVideoCapturePolicy.permitsLens'), example.index('CMSampleBufferGetImageBuffer'))
        send = swift('DualVideoMessageEnqueue')
        self.assertLess(send.index('guard let sides, let timescale'),send.index('resources.moveResourceData(id: EngineMediaResource.Id(resource.id)'))
        self.assertIn('!audio.isEmpty',send)
        self.assertNotIn('fromTempPath: fileURL.path',send)
        self.assertNotIn('DVMDebugPremium',swift('Premium/DualVideoMessageFeatures'))

if __name__ == '__main__':
    unittest.main()

from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


class AudioStartup(unittest.TestCase):
    def test_round_loop_drains_on_media_queue_before_end_action(self):
        root = Path(__file__).resolve().parents[2]
        source = (root / "submodules/MediaPlayer/Sources/ChunkMediaPlayerV2.swift").read_text()
        drain = source.split("if finishingRound,", 1)[1].split("if reachedEnd {", 1)[0]
        self.assertLess(drain.index("self.dataQueue.async"), drain.index("renderer.stopRequestingMediaData()"))
        self.assertLess(drain.index("renderer.stopRequestingMediaData()"), drain.index("Queue.mainQueue().async"))
        self.assertIn("self.seekId == seekId, self.audioRenderer === renderer", drain)
        # The custom-frame paused-seek path passes audio:false. Both the original
        # drain/duplicate guards AND this additional opt-out must precede arming audio.
        self.assertIn("if audio, !self.drainingRoundAudio, !self.audioIsRequestingMediaData, now >= self.audioRearmNotBefore, let audioRenderer = self.audioRenderer", source)
        self.assertEqual(source.count("if singleSample { break outer }"), 2)

    @unittest.skipUnless(shutil.which("swiftc"), "requires Swift")
    def test_custom_frame_requests_preserve_round_end_and_audio_guards(self):
        root = Path(__file__).resolve().parents[2]
        source = (root / "submodules/MediaPlayer/Sources/ChunkMediaPlayerV2.swift").read_text()

        # Check every invocation: ordinary running/preroll path and custom paused
        # seek path only. Execute the exact product dispatch block in a Swift fixture.
        self.assertEqual(source.count("self.triggerRequestMediaData("), 2)
        self.assertIn("private func triggerRequestMediaData(now: Double, audio: Bool = true)", source)
        start = source.index("let finishingRound =")
        end = source.index("if isBuffering || waitingForAudio", start)
        dispatch = source[start:end]
        guard_start = source.index("if audio, !self.drainingRoundAudio, !self.audioIsRequestingMediaData,")
        guard_end = source.index("\n", guard_start)
        audio_guard = source[guard_start:guard_end]
        fixture = """
struct Output {
    var needsFrameForStandingClock: Bool
}
struct Player {
    var isRoundVideo = true
    var isPlaying = false
    var frameOutput: Output?
    var calls: [Bool] = []
    mutating func triggerRequestMediaData(now: Double, audio: Bool = true) {
        calls.append(audio)
    }
    mutating func dispatch(reachedEnd: Bool, isTooShortToPlay: Bool, effectiveRate: Double, needsAudioPrimer: Bool) {
        let now = 42.0
""" + dispatch + """
    }
    var drainingRoundAudio = false
    var audioIsRequestingMediaData = false
    var audioRearmNotBefore = 42.0
    var audioRenderer: Int?
    mutating func requestAudio(now: Double, audio: Bool) {
""" + audio_guard + """
            _ = audioRenderer
            self.audioIsRequestingMediaData = true
        }
    }
}

let bools = [false, true]
let outputs: [Output?] = [nil, Output(needsFrameForStandingClock: false), Output(needsFrameForStandingClock: true)]
var dispatchChecks = 0
for round in bools { for reachedEnd in bools { for tooShort in bools {
    for playing in bools { for moving in bools { for primer in bools {
        for output in outputs {
            var player = Player(isRoundVideo: round, isPlaying: playing, frameOutput: output)
            player.dispatch(reachedEnd: reachedEnd, isTooShortToPlay: tooShort, effectiveRate: moving ? 1.0 : 0.0, needsAudioPrimer: primer)
            // Existing path: no UI-only revision may change the legacy full request.
            let finishing = round && reachedEnd && !tooShort
            let full = !finishing && (moving || primer || (tooShort && playing))
            let standing = !finishing && !full && output?.needsFrameForStandingClock == true
            let expected: [Bool] = full ? [true] : (standing ? [false] : [])
            precondition(player.calls == expected, "request-dispatch mismatch")
            dispatchChecks += 1
        }
    } } }
} } }
precondition(dispatchChecks == 192)
var guardChecks = 0
for enabled in bools { for draining in bools { for alreadyArmed in bools {
    for due in bools { for rendererPresent in bools {
        var player = Player(drainingRoundAudio: draining, audioIsRequestingMediaData: alreadyArmed, audioRenderer: rendererPresent ? 1 : nil)
        player.requestAudio(now: due ? 42.0 : 41.0, audio: enabled)
        let expected = alreadyArmed || (enabled && !draining && due && rendererPresent)
        precondition(player.audioIsRequestingMediaData == expected, "audio guard mismatch")
        guardChecks += 1
    } }
} } }
precondition(guardChecks == 32)
print("192 media dispatch combinations and 32 audio-arm combinations passed")
"""
        with tempfile.TemporaryDirectory() as directory:
            main = Path(directory) / "main.swift"
            main.write_text(fixture)
            executable = main.with_name("check")
            subprocess.run(["swiftc", "-warnings-as-errors", str(main), "-o", str(executable)], check=True)
            subprocess.run([str(executable)], check=True)

    @unittest.skipUnless(shutil.which("swiftc"), "requires Swift")
    def test_only_audible_round_video_waits_for_output(self):
        root = Path(__file__).resolve().parents[2]
        source = (root / "submodules/MediaPlayer/Sources/ChunkMediaPlayerV2.swift").read_text()
        start = source.index("let waitingForAudio =")
        end = source.index("var effectiveRate:", start)
        fixture = """
struct Player {
    var isPlaying = true
    var videoEnabled = true
    var isRoundVideo = true
    var isSoundEnabled = true
    var hasSound = true
    var audioRenderer: Int? = nil
    var primingRoundAudio = false
    var waiting: Bool {
""" + source[start:end] + """
        return waitingForAudio
    }
}
precondition(Player().waiting)
precondition(!Player(isPlaying: false).waiting)
precondition(!Player(isRoundVideo: false).waiting)
precondition(!Player(isSoundEnabled: false).waiting)
precondition(!Player(hasSound: false).waiting)
precondition(Player(audioRenderer: 1, primingRoundAudio: true).waiting)
precondition(!Player(isPlaying: false, audioRenderer: 1, primingRoundAudio: true).waiting)
precondition(!Player(isSoundEnabled: false, audioRenderer: 1, primingRoundAudio: true).waiting)
precondition(!Player(audioRenderer: 1).waiting)
precondition(Player(videoEnabled: false, isRoundVideo: false).waiting)
"""
        with tempfile.TemporaryDirectory() as directory:
            main = Path(directory) / "main.swift"
            main.write_text(fixture)
            executable = main.with_name("check")
            subprocess.run(["swiftc", "-warnings-as-errors", str(main), "-o", str(executable)], check=True)
            subprocess.run([str(executable)], check=True)

    @unittest.skipUnless(shutil.which("swiftc"), "Requires Swift")
    def test_only_stalled_active_startup_rebuilds_once(self):
        root = Path(__file__).resolve().parents[2]
        source = (root / "submodules/MediaPlayer/Sources/ChunkMediaPlayerV2.swift").read_text()
        start = source.index("private struct SimulatorAudioStartup")
        end = source.index("\n#endif", start)
        fixture = source[start:end] + """
private var stalled = SimulatorAudioStartup()
precondition(!stalled.shouldRebuild(now: 0, position: 0.000256125, active: true))
precondition(!stalled.shouldRebuild(now: 2.49, position: 0.000256125, active: true))
precondition(stalled.shouldRebuild(now: 2.5, position: 0.000256125, active: true))
precondition(!stalled.shouldRebuild(now: 12, position: 0, active: true))
private var normal = SimulatorAudioStartup()
for n in 0...100 {
    precondition(!normal.shouldRebuild(now: Double(n), position: Double(n) / 100, active: true))
}
precondition(!normal.shouldRebuild(now: 102, position: 0, active: true))
precondition(!normal.shouldRebuild(now: 109, position: 0, active: true))
private var paused = SimulatorAudioStartup()
precondition(!paused.shouldRebuild(now: 0, position: 0, active: true))
precondition(!paused.shouldRebuild(now: 2, position: 0, active: false))
precondition(!paused.shouldRebuild(now: 7, position: 0, active: true))
precondition(!paused.shouldRebuild(now: 11, position: .nan, active: true))
precondition(!paused.shouldRebuild(now: 16, position: 0, active: true))
"""
        with tempfile.TemporaryDirectory() as directory:
            main = Path(directory) / "main.swift"
            main.write_text(fixture)
            executable = main.with_name("check")
            subprocess.run(["swiftc", "-warnings-as-errors", str(main), "-o", str(executable)], check=True)
            subprocess.run([str(executable)], check=True)

    @unittest.skipUnless(shutil.which("swiftc"), "requires Swift")
    def test_session_policy_on_round_preview_upgrade(self):
        root = Path(__file__).resolve().parents[2]
        source = (root / "submodules/MediaPlayer/Sources/ChunkMediaPlayerV2.swift").read_text()
        start = source.index("private var managedAudioSessionType:")
        end = source.index("\n    }", start) + 6
        fixture = """
enum ManagedAudioSessionType: Equatable {
    case ambient, play(mixWithOthers: Bool)
    case playWithPossiblePortOverride, playWithPossiblePortOverrideAndMixWithOthers
}
struct Player {
    var isAmbientMode = false
    var playAndRecord = false
    var mixWithOthers = false
""" + source[start:end] + """
    mutating func verify() {
        precondition(managedAudioSessionType == .play(mixWithOthers: mixWithOthers))
        playAndRecord = true
        precondition(managedAudioSessionType == (mixWithOthers ? .playWithPossiblePortOverrideAndMixWithOthers : .playWithPossiblePortOverride))
        isAmbientMode = true
        precondition(managedAudioSessionType == .ambient)
    }
}
for mix in [false, true] {
    var player = Player(mixWithOthers: mix)
    player.verify()
}
"""
        with tempfile.TemporaryDirectory() as directory:
            main = Path(directory) / "main.swift"
            main.write_text(fixture)
            executable = main.with_name("check")
            subprocess.run(["swiftc", "-warnings-as-errors", str(main), "-o", str(executable)], check=True)
            subprocess.run([str(executable)], check=True)

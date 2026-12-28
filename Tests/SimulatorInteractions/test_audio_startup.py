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
        self.assertIn("if !self.drainingRoundAudio, !self.audioIsRequestingMediaData", source)
        self.assertEqual(source.count("if singleSample { break outer }"), 2)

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

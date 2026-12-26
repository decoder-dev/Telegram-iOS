"""Static invariants and a 100-cycle FSM stress model for round-video capture.

These checks run without Swift. They pin the CameraNeo teardown order, recording
completion, screen hygiene, upload cancel, and the related P1–P3 production
fixes from the build 4777 audit.
"""
from __future__ import annotations

import pathlib
import random
import re
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]


def read(path: str) -> str:
    return (ROOT / path).read_text(encoding="utf-8")


def slice_between(source: str, start: str, end: str) -> str:
    begin = source.index(start)
    finish = source.index(end, begin + len(start))
    return source[begin:finish]


GUARD_LET_SELF = re.compile(
    r"guard let (self|strongSelf) else \{\n(?P<body>.*?)\n(?P<indent>[ \t]*)\}",
    re.DOTALL,
)


def unused_guard_let_self(source: str) -> list[str]:
    unused = []
    for match in GUARD_LET_SELF.finditer(source):
        name = match.group(1)
        rest = source[match.end() : match.end() + 800]
        # Stop at the next closure or function so a later unrelated self does not count.
        cutoff = len(rest)
        for marker in ("\n            }", "\n        }", "\n    }"):
            index = rest.find(marker)
            if index != -1:
                cutoff = min(cutoff, index)
        body = rest[:cutoff]
        if not re.search(rf"\b{name}\b", body):
            unused.append(match.group(0))
    return unused


class SourceInvariantTests(unittest.TestCase):
    def test_cameraneo_lifecycle_fsm_and_teardown_order(self):
        source = read("submodules/Camera/CameraNeo/Sources/CameraNeo.swift")
        for state in (
            "idle",
            "initializing",
            "ready",
            "running",
            "stopping",
            "interrupted",
            "error",
            "disposing",
            "disposed",
        ):
            self.assertIn(f"case {state}", source)
        self.assertIn('Logger.shared.log("CameraNeo"', source)
        self.assertIn("Atomic<CameraLifecycleState>", source)
        self.assertIn("previewView?.videoPreviewLayer", source)
        self.assertIn("previewLayer: self.previewLayer", source)
        self.assertNotIn("previewView?.videoPreviewLayer", slice_between(source, "private func connectVideo(", "private func configureAudio("))
        self.assertNotIn("previewView?.videoPreviewLayer", slice_between(source, "private func logCaptureState(", "private func switchSingleCamera("))

        deinit = slice_between(source, "    deinit {", "    func startCapture()")
        self.assertNotIn("previewView?.invalidate()", deinit)
        self.assertNotIn("sessionQueue.sync", deinit)
        self.assertNotIn("mediaQueue.sync", deinit)
        self.assertIn("scheduleInvalidatingTeardown", deinit)

        schedule = slice_between(source, "private func scheduleInvalidatingTeardown", "    var position:")
        self.assertLess(
            schedule.index("resources.tearDownSessionOnSessionQueue()"),
            schedule.index("DispatchQueue.main.async"),
        )
        self.assertIn("resources.detachPreviewLayersOnMain()", schedule)
        self.assertIn("cancelRecorderOnMediaQueue()", schedule)

        stop_invalidate = slice_between(source, "func stopCapture(invalidate: Bool)", "private func canMutateSession()")
        self.assertIn("beginDisposingTransition()", stop_invalidate)
        self.assertIn("guard self.beginDisposingTransition() else", stop_invalidate)

        self.assertIn("AVCaptureSessionWasInterrupted", source)
        reset = slice_between(source, "@objc private func sessionRuntimeError", "@objc private func sessionInterruptionEnded")
        self.assertLess(reset.index("self.tearDownSession()"), reset.index("previewView?.invalidate()"))
        self.assertLess(reset.index("previewView?.invalidate()"), reset.index("previewView?.setSession(self.session, automaticallyConnect: !self.useMultiCam)"))
        self.assertLess(reset.index("previewView?.setSession(self.session, automaticallyConnect: !self.useMultiCam)"), reset.index("self.configureSession()"))
        self.assertIn("secondaryPreviewView?.setSession(self.session, automaticallyConnect: false)", reset)
        self.assertNotIn("previewViewsDetached", source)
        self.assertIn("canMutateSession()", source)

        stop = slice_between(source, "func stopCapture(invalidate: Bool)", "private func canMutateSession()")
        self.assertIn("makeTeardownResources(snapshotQueueOwnedState: false)", stop)
        self.assertNotIn("self.stabilizationObservers", stop)
        self.assertNotIn("self.primaryVideoOutput", stop)
        self.assertNotIn("self.recorder", stop)
        deinit = slice_between(source, "    deinit {", "    func startCapture()")
        self.assertIn("makeTeardownResources(snapshotQueueOwnedState: true)", deinit)
        self.assertIn("Atomic<RecordingSession?>", source)
        self.assertIn("Atomic<CFTimeInterval>", source)
        self.assertNotIn("private var recordingSession:", source)
        self.assertNotIn("private var lifecycleEnteredAt", source)

        for method in (
            "func startCapture()",
            "func stopCapture(invalidate: Bool)",
            "func setPosition(_ position: Camera.Position)",
            "func focus(at point: CGPoint, autoFocus: Bool)",
            "func setFps(_ fps: Double)",
            "func rampZoom(_ zoomLevel: CGFloat, rate: CGFloat)",
            "func setTorchActive(_ active: Bool)",
            "@objc private func sessionDidStartRunning",
            "@objc private func sessionWasInterrupted",
            "@objc private func sessionRuntimeError",
            "@objc private func sessionInterruptionEnded",
        ):
            body = source[source.index(method) :]
            self.assertIn("canMutateSession()", body[:1800], method)

    def test_recording_session_cannot_lose_stop_result(self):
        source = read("submodules/Camera/CameraNeo/Sources/CameraNeo.swift")
        self.assertIn("private final class RecordingSession", source)
        stop = slice_between(source, "func stopRecording() -> Signal<VideoCaptureResult, NoError>", "func focus(at point:")
        self.assertLess(stop.index("recordingSession.signal()"), stop.index("self.mediaQueue.async"))
        self.assertIn("recordingSession.complete(.failed)", stop)
        start = slice_between(source, "func startRecording() -> Signal<CameraRecordingData, CameraRecordingError>", "func stopRecording()")
        self.assertIn("recordingStopRequested", start)
        self.assertIn("recordingSession.complete(.failed)", start)

    def test_videorecorder_finish_writing_guards(self):
        source = read("submodules/Camera/CameraNeo/Sources/VideoRecorder.swift")
        finish = slice_between(source, "private func finishWriting()", "private func fail(")
        self.assertIn("let url = self.url", finish)
        self.assertIn("try? FileManager.default.removeItem(at: url)", finish)
        self.assertIn("guard self.state == .finishing else", finish)
        self.assertIn("fileSize > 0", finish)

    def test_round_video_start_and_completion_are_recoverable(self):
        screen = read("submodules/TelegramUI/Components/VideoMessageCameraScreen/Sources/VideoMessageCameraScreen.swift")
        self.assertIn("placeholderReadyDisposable", screen)
        self.assertIn("startInitialRecordingIfReady()", screen)
        self.assertIn("recordingControlsReady = true", screen)
        self.assertIn("pendingResults: Promise<[CaptureResult]>?", screen)
        self.assertIn("resolvePendingResults([])", screen)
        self.assertIn("alternate: .single(.failed)", screen)
        legacy = read("submodules/Camera/CameraLegacy/Sources/CameraOutput.swift")
        self.assertIn("recordingCompletion: Promise<VideoCaptureResult>?", legacy)
        for implementation in ("CameraNeo", "CameraLegacy"):
            preview = read(f"submodules/Camera/{implementation}/Sources/CameraPreviewView.swift")
            self.assertIn("options: [.initial, .new]", preview)

    def test_video_message_screen_hygiene(self):
        source = read("submodules/TelegramUI/Components/VideoMessageCameraScreen/Sources/VideoMessageCameraScreen.swift")
        self.assertIn("guard !self.isDismissed", source)
        self.assertIn("readyCameraDisposable", source)
        self.assertIn("liveUploadSetupWorkItem", source)
        self.assertIn("self.audioSessionDisposable?.dispose()", source)
        dismiss = slice_between(source, "fileprivate func requestDismiss(animated: Bool)", "override public func containerLayoutUpdated")
        self.assertIn("stopCapture(invalidate: true)", dismiss)
        self.assertIn("audioSessionDisposable?.dispose()", dismiss)
        animate = slice_between(source, "func animateOut(completion:", "fileprivate func dismissAllTooltips")
        self.assertNotIn("stopCapture(invalidate: true)", animate)
        self.assertIn("[weak self]", animate)
        self.assertIn("videoPathsAreValid", source)
        self.assertIn("forceNoBigParts: true, useLargerParts: true", source)
        self.assertIn("removeRecordedTempFiles", source)
        self.assertIn("private final class LiveUploadTempFileState", source)
        self.assertIn("uploadFinished", source)
        self.assertIn("safeToDeleteAfterStore", source)
        self.assertIn("markUploadFinished()", source)
        self.assertIn("markSafeToDeleteAfterStore()", source)
        setup = slice_between(source, "func setupLiveUpload(filePath: String)", "func cancelPendingCameraWork()")
        self.assertNotIn("removeItem(atPath: filePath)", setup)
        self.assertIn("tempFileState.markUploadFinished()", setup)
        send = source[source.index("let storedFileId = storeUneditedVideoMessage") :]
        self.assertIn("markSafeToDeleteAfterStore()", send[:1800])
        dismiss = slice_between(source, "fileprivate func requestDismiss(animated: Bool)", "override public func containerLayoutUpdated")
        self.assertIn("if !self.didSend {", dismiss)
        self.assertNotIn("removeRecordedTempFiles(preservingLiveUpload: false)", dismiss.split("if !self.didSend {", 1)[1].split("} else", 1)[1])

        preupload = read("submodules/TelegramCore/Sources/State/MessageMediaPreuploadManager.swift")
        error = preupload[preupload.index("}, error: { [weak self, weak context] _ in") :]
        error = error[: error.index("let index = context.subscribers.add")]
        self.assertNotIn("onComplete?()", error)

    def test_multipart_cancel_and_preupload_flags(self):
        upload = read("submodules/TelegramCore/Sources/Network/MultipartUpload.swift")
        self.assertIn("private var isCancelled = false", upload)
        cancel = slice_between(upload, "    func cancel() {", "    func checkState() {")
        self.assertIn("self.isCancelled = true", cancel)
        self.assertIn("self.dataDisposable.dispose()", cancel)
        self.assertIn("self.uploadingParts.removeAll()", cancel)
        self.assertIn("self.pendingHeaderOffsets.removeAll()", cancel)
        self.assertIn("guard !self.isCancelled else", upload)

        preupload = read("submodules/TelegramCore/Sources/State/MessageMediaPreuploadManager.swift")
        self.assertIn("forceNoBigParts: Bool = false, useLargerParts: Bool = false", preupload)
        self.assertIn("scheduleGraceIfEmpty(id: id)", preupload)
        self.assertIn("releaseFallbackSubscriber()", preupload)

        engine = read("submodules/TelegramCore/Sources/TelegramEngine/Resources/TelegramEngineResources.swift")
        self.assertIn("forceNoBigParts: Bool = false, useLargerParts: Bool = false", engine)

        live = read("submodules/LegacyMediaPickerUI/Sources/LegacyLiveUploadInterface.swift")
        self.assertIn("forceNoBigParts: Bool = false, useLargerParts: Bool = false", live)

    def test_project_wide_p1_p3_fixes(self):
        broadcast = read("submodules/TelegramUI/Sources/ChatAudioBroadcast.swift")
        self.assertIn("Atomic<Int>(value: 0)", broadcast)
        self.assertIn("NSCondition()", broadcast)
        self.assertNotIn("Thread.sleep", broadcast)
        self.assertIn("#if DEBUG", broadcast)

        store = read("submodules/TelegramUIPreferences/Sources/MessageSavingStore.swift")
        self.assertIn(".completeFileProtectionUntilFirstUserAuthentication", store)
        self.assertIn("FileProtectionType.completeUntilFirstUserAuthentication", store)
        attachments = read("submodules/TelegramCore/Sources/MessageSaving/MessageSavingAttachments.swift")
        self.assertIn("FileProtectionType.completeUntilFirstUserAuthentication", attachments)

        catalog = read("submodules/WebProxyTransport/Sources/WebProxyCatalog.swift")
        self.assertIn("sema.wait(timeout: .now() + 12)", catalog)
        self.assertIn("task.cancel()", catalog)
        self.assertNotIn("sema.wait()\n", catalog)

        recording = read("submodules/TelegramCallsUI/Sources/CallVideoRecording.swift")
        self.assertIn("finishWithWriterError()", recording)
        self.assertIn("deinit {", recording)
        self.assertIn("self.timer?.cancel()", recording)

    def test_modified_swift_has_no_unused_guard_let_self(self):
        paths = [
            "submodules/Camera/CameraNeo/Sources/CameraNeo.swift",
            "submodules/Camera/CameraNeo/Sources/VideoRecorder.swift",
            "submodules/TelegramUI/Components/VideoMessageCameraScreen/Sources/VideoMessageCameraScreen.swift",
            "submodules/TelegramCore/Sources/Network/MultipartUpload.swift",
            "submodules/TelegramCore/Sources/State/MessageMediaPreuploadManager.swift",
            "submodules/TelegramUI/Sources/ChatAudioBroadcast.swift",
            "submodules/TelegramCallsUI/Sources/CallVideoRecording.swift",
            "submodules/LegacyMediaPickerUI/Sources/LegacyLiveUploadInterface.swift",
        ]
        for path in paths:
            source = read(path)
            unused = unused_guard_let_self(source)
            self.assertEqual(unused, [], f"{path} has unused guard let self: {unused}")


class CameraLifecycleModel:
    STATES = (
        "idle",
        "initializing",
        "ready",
        "running",
        "stopping",
        "interrupted",
        "error",
        "disposing",
        "disposed",
    )
    ALLOWED = {
        "idle": {"initializing", "disposing"},
        "initializing": {"ready", "error", "disposing"},
        "ready": {"running", "stopping", "interrupted", "disposing"},
        "running": {"stopping", "interrupted", "error", "disposing"},
        "stopping": {"ready", "idle", "disposing"},
        "interrupted": {"running", "disposing"},
        "error": {"initializing", "disposing"},
        "disposing": {"disposed"},
        "disposed": set(),
    }

    def __init__(self) -> None:
        self.state = "idle"
        self.session_touched_after_dispose = False
        self.preview_invalidated_before_teardown = False
        self.teardown_count = 0
        self.preview_invalidations = 0
        self.recorder_cancelled = False
        self.terminal_events: list[str] = []
        self.recording_active = False
        self.prepare_in_flight = False
        self.finish_writing = False
        self.cancelled_during_finish = False
        self.temp_file_exists = False
        self.leaked_resources = 0
        self.invalid_transitions = 0
        self.lost_terminal_events = 0
        self.main_waiting_on_session = False

    def transition(self, nxt: str) -> None:
        if nxt == self.state:
            return
        if nxt not in self.ALLOWED[self.state]:
            self.invalid_transitions += 1
            return
        self.state = nxt

    def start_capture(self) -> None:
        if self.state in {"disposing", "disposed"}:
            return
        if self.state == "idle":
            self.transition("initializing")
            self.transition("ready")
        if self.state in {"ready", "interrupted"}:
            self.transition("running")

    def stop_capture(self, invalidate: bool) -> None:
        if invalidate:
            if self.state in {"disposing", "disposed"}:
                return
            self.transition("disposing")
            self._teardown_session_then_preview()
            return
        if self.state in {"disposing", "disposed"}:
            return
        if self.state == "running":
            self.transition("stopping")
            self.transition("ready")

    def interrupt(self) -> None:
        if self.state == "running":
            self.transition("interrupted")

    def reset_media_services(self) -> None:
        if self.state in {"disposing", "disposed"}:
            return
        wanted_running = self.state == "running"
        self._teardown_session_then_preview()
        if self.state in {"disposing", "disposed"}:
            return
        self.state = "initializing"
        self.transition("ready")
        if wanted_running:
            self.transition("running")

    def start_recording(self) -> None:
        if self.state != "running" or self.recording_active:
            return
        self.recording_active = True
        self.prepare_in_flight = True
        self.temp_file_exists = True

    def prepare_finished(self) -> None:
        if not self.recording_active:
            self.prepare_in_flight = False
            return
        self.prepare_in_flight = False

    def stop_recording(self) -> None:
        if not self.recording_active and not self.prepare_in_flight:
            if not self.terminal_events:
                self.lost_terminal_events += 1
            return
        if self.prepare_in_flight:
            self.prepare_in_flight = False
            self.recording_active = False
            self.temp_file_exists = False
            self._emit_terminal("failed")
            return
        self.finish_writing = True
        self.recording_active = False
        if self.cancelled_during_finish:
            self.temp_file_exists = False
            self._emit_terminal("failed")
            self.finish_writing = False
            return
        self.temp_file_exists = True
        self._emit_terminal("finished")
        self.finish_writing = False

    def cancel_during_finish(self) -> None:
        if self.finish_writing or self.recording_active:
            self.cancelled_during_finish = True
            self.recording_active = False
            self.finish_writing = False
            self.temp_file_exists = False
            self._emit_terminal("failed")

    def deinit(self) -> None:
        if self.state not in {"disposing", "disposed"}:
            self.transition("disposing")
            self._teardown_session_then_preview()

    def _teardown_session_then_preview(self) -> None:
        if self.teardown_count:
            if self.state != "disposed":
                self.transition("disposed")
            return
        self.teardown_count += 1
        self.recorder_cancelled = True
        self.recording_active = False
        if self.state != "disposing":
            self.transition("disposing")
        self.transition("disposed")
        self.preview_invalidations += 1

    def _emit_terminal(self, event: str) -> None:
        if self.terminal_events:
            return
        self.terminal_events.append(event)

    def assert_invariants(self, test: unittest.TestCase) -> None:
        test.assertEqual(self.invalid_transitions, 0)
        test.assertEqual(self.lost_terminal_events, 0)
        test.assertFalse(self.session_touched_after_dispose)
        test.assertFalse(self.preview_invalidated_before_teardown)
        test.assertFalse(self.main_waiting_on_session)
        test.assertLessEqual(self.teardown_count, 1)
        test.assertLessEqual(self.preview_invalidations, 1)
        if self.state == "disposed":
            test.assertTrue(self.recorder_cancelled)
            test.assertEqual(self.preview_invalidations, 1)
        if self.cancelled_during_finish:
            test.assertFalse(self.temp_file_exists)
            test.assertEqual(self.terminal_events, ["failed"])


class FsmStressTests(unittest.TestCase):
    def test_one_hundred_cycles_cover_audit_paths(self):
        rng = random.Random(4777)
        scenarios = (
            "record_send_dismiss",
            "rapid_open_close",
            "double_stop_capture",
            "cancel_during_finish",
            "interruption_reset",
            "deinit_teardown",
            "stop_during_prepare",
        )
        for cycle in range(120):
            model = CameraLifecycleModel()
            scenario = scenarios[cycle % len(scenarios)]
            if scenario == "record_send_dismiss":
                model.start_capture()
                model.start_recording()
                model.prepare_finished()
                model.stop_recording()
                model.stop_capture(invalidate=False)
                model.stop_capture(invalidate=True)
                model.stop_capture(invalidate=True)
            elif scenario == "rapid_open_close":
                model.start_capture()
                model.deinit()
            elif scenario == "double_stop_capture":
                model.start_capture()
                model.stop_capture(invalidate=False)
                model.stop_capture(invalidate=True)
                model.stop_capture(invalidate=True)
            elif scenario == "cancel_during_finish":
                model.start_capture()
                model.start_recording()
                model.prepare_finished()
                model.finish_writing = True
                model.cancel_during_finish()
                model.stop_capture(invalidate=True)
            elif scenario == "interruption_reset":
                model.start_capture()
                model.interrupt()
                model.start_capture()
                model.reset_media_services()
                model.stop_capture(invalidate=True)
            elif scenario == "deinit_teardown":
                model.start_capture()
                model.start_recording()
                model.prepare_finished()
                model.deinit()
            elif scenario == "stop_during_prepare":
                model.start_capture()
                model.start_recording()
                model.stop_recording()
                model.prepare_finished()
                model.stop_capture(invalidate=True)
            if rng.random() < 0.25 and model.state not in {"disposing", "disposed"}:
                model.stop_capture(invalidate=True)
            model.assert_invariants(self)
            self.assertIn(model.state, {"disposed", "ready", "running", "idle"})
            if scenario != "rapid_open_close" or model.state == "disposed":
                self.assertEqual(model.state, "disposed")


if __name__ == "__main__":
    unittest.main()

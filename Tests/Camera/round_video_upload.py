"""Pin the official 13.5 round-video send path and the PR #86 upload fix.

Telegram servers silently drop the round-video flag and deliver a regular video
when the uploaded file is treated as `inputFileBig`. These checks run without
Swift: they read the production sources.
"""
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


class RoundVideoUploadTests(unittest.TestCase):
    def test_official_pipeline_selection_and_send_flags(self):
        settings = read("submodules/TelegramUIPreferences/Sources/ExperimentalUISettings.swift")
        self.assertIn("public var useModernVideoMessagePipeline: Bool?", settings)

        screen = read("submodules/TelegramUI/Components/VideoMessageCameraScreen/Sources/VideoMessageCameraScreen.swift")
        self.assertIn('let useModernVideoMessagePipeline = experimentalSettings.useModernVideoMessagePipeline ?? (self.context.getAppConfigValue("ios_killswitch_disable_neo_round_camera_v2") == nil)', screen)
        self.assertIn("flags: [.instantRoundVideo]", screen)
        self.assertIn("var hasAdjustments = results.count > 1", screen)

        debug = read("submodules/DebugSettingsUI/Sources/DebugController.swift")
        self.assertIn('(experimentalSettings.useModernVideoMessagePipeline ?? (context?.getAppConfigValue("ios_killswitch_disable_neo_round_camera_v2") == nil)) && experimentalSettings.videoMessageCameraMode != .legacy', debug)

        export = read("submodules/TelegramUI/Components/MediaEditor/Sources/MediaEditorValues.swift")
        self.assertIn("static let maximumDimension: CGFloat = 480.0", export)
        self.assertIn("let settings = VideoMessageExportSettings(sourceSize: sourceSize, cropSize: cropSize, rotateSideward: rotateSideward)", export)
        video_message = export[export.index("if qualityPreset == .videoMessage"):]
        self.assertIn("useHEVC = false", video_message)

        picker = read("submodules/LegacyMediaPickerUI/Sources/LegacyMediaPickers.swift")
        self.assertIn("isRoundVideo ? [.instantRoundVideo] : [.supportsStreaming]", picker)
        self.assertIn("finalDuration = min(finalDuration, 60.0)", picker)
        self.assertIn("videoMessageDimensions(for: adjustments.cropRect.size)", picker)

        legacy = read("submodules/TelegramUI/Components/LegacyInstantVideoController/Sources/LegacyInstantVideoController.swift")
        self.assertIn("flags: [.instantRoundVideo]", legacy)

        converter = read("submodules/LegacyComponents/Sources/TGMediaVideoConverter.m")
        self.assertIn("_squareVideoMessageSize", converter)

    def test_upload_sets_round_message_and_rejects_unreadable_adjustments(self):
        upload = read("submodules/TelegramCore/Sources/PendingMessages/PendingMessageUploadedContent.swift")
        self.assertIn("if videoFlags.contains(.instantRoundVideo)", upload)
        self.assertIn("flags |= (1 << 0)", upload)

        fetch = read("submodules/TelegramUI/Components/Resources/FetchVideoMediaResource/Sources/FetchVideoMediaResource.swift")
        self.assertIn("func videoMediaResourceAdjustmentsAreRoundVideo(", fetch)
        self.assertIn("mediaEditorValues == nil, adjustments == nil, videoMediaResourceAdjustmentsAreRoundVideo(adjustments: videoAdjustments, decoded: (mediaEditorValues, adjustments))", fetch)
        self.assertIn("mediaEditorValues == nil, adjustments == nil, videoMediaResourceAdjustmentsAreRoundVideo(adjustments: adjustmentsValue, decoded: (mediaEditorValues, adjustments))", fetch)
        self.assertIn("Local round video has invalid adjustments", fetch)
        self.assertIn("Library round video has invalid adjustments", fetch)
        self.assertNotIn("if resource.adjustments != nil && mediaEditorValues == nil && adjustments == nil", fetch)
        self.assertNotIn("if isStory && mediaEditorValues == nil", fetch)
        self.assertIn("configuration.useStreamingWriter = isStory ? useStreamingStoryVideoWriter : useStreamingChatVideoWriter", fetch)

    def test_live_preupload_does_not_force_big_parts_or_reuse_input_file_big(self):
        # Live upload of a recording longer than 1.5 s starts MessageMediaPreuploadManager.add.
        # hintFileIsLarge: true makes MultipartUpload emit inputFileBig even for a 200 KB clip,
        # and Telegram then drops round_message. Official 13.5 keeps hintFileIsLarge: false and
        # lets MultipartUpload upgrade only after the file actually exceeds 10 MB.
        preupload = read("submodules/TelegramCore/Sources/State/MessageMediaPreuploadManager.swift")
        add = preupload[preupload.index("func add(network: Network, postbox: Postbox, id: Int64"):]
        add = add[:add.index("func upload(network: Network, postbox: Postbox, source: MultipartUploadSource")]
        self.assertIn("hintFileIsLarge: false, forceNoBigParts: forceNoBigParts, useLargerParts: useLargerParts", add)
        self.assertNotIn("hintFileIsLarge: !encrypt", add)
        self.assertIn("forceNoBigParts: Bool = false, useLargerParts: Bool = false", add)

        upload = preupload[preupload.index("func upload(network: Network, postbox: Postbox, source: MultipartUploadSource"):]
        self.assertIn("preuploadResultCanBeReused(result, forceNoBigParts: forceNoBigParts)", upload)
        self.assertIn("preuploadResultCanBeReused(next, forceNoBigParts: forceNoBigParts)", upload)
        self.assertIn("return startDirectUpload()", upload)

        send = read("submodules/TelegramCore/Sources/PendingMessages/PendingMessageUploadedContent.swift")
        self.assertIn("forceNoBigParts: forceNoBigParts || isCloudRoundVideo", send)

        cloud = read("submodules/TelegramCore/Sources/PendingMessages/UploadMediaToCloud.swift")
        self.assertIn("forceNoBigParts: isCloudRoundVideo", cloud)
        self.assertIn("let isCloudRoundVideo = file.isInstantVideo", cloud)

        multipart = read("submodules/TelegramCore/Sources/Network/MultipartUpload.swift")
        self.assertIn("} else if hintFileIsLarge, !forceNoBigParts {", multipart)
        self.assertIn("if resourceData.size > 10 * 1024 * 1024, !self.forceNoBigParts {", multipart)
        self.assertIn("Api.InputFile.inputFileBig", multipart)

    def test_cameraneo_tears_down_session_before_preview_invalidate(self):
        source = read("submodules/Camera/CameraNeo/Sources/CameraNeo.swift")
        stop = source[source.index("func stopCapture(invalidate: Bool)"):source.index("private func canMutateSession()")]
        self.assertIn("beginDisposingTransition()", stop)
        self.assertIn("scheduleInvalidatingTeardown", stop)
        self.assertNotIn("previewView?.invalidate()", stop)
        self.assertNotIn("DispatchQueue.main.sync {", stop)
        self.assertNotIn("DispatchQueue.main.sync(", stop)

        teardown = source[source.index("func tearDownSessionOnSessionQueue()"):source.index("func detachPreviewLayersOnMain()")]
        self.assertIn("session.stopRunning()", teardown)
        self.assertIn("setSampleBufferDelegate(nil, queue: nil)", teardown)

        detach = source[source.index("func detachPreviewLayersOnMain()"):source.index("func cancelRecorderOnMediaQueue()")]
        self.assertIn("dispatchPrecondition(condition: .onQueue(.main))", detach)
        self.assertIn("self.previewView?.invalidate()", detach)
        self.assertIn("self.secondaryPreviewView?.invalidate()", detach)

        schedule = source[source.index("private func scheduleInvalidatingTeardown"):source.index("var position:")]
        self.assertLess(schedule.index("resources.tearDownSessionOnSessionQueue()"), schedule.index("DispatchQueue.main.async"))
        self.assertIn("resources.detachPreviewLayersOnMain()", schedule)

        session_teardown = source[source.index("private func tearDownSession()"):source.index("@objc private func sessionDidStartRunning")]
        self.assertIn("guard !self.didTearDownSession else", session_teardown)

        deinit = source[source.index("deinit {"):source.index("func startCapture()")]
        self.assertNotIn("previewView?.invalidate()", deinit)
        self.assertNotIn("sessionQueue.sync", deinit)
        self.assertNotIn("mediaQueue.sync", deinit)
        self.assertNotIn("DispatchQueue.main.sync {", deinit)
        self.assertNotIn("DispatchQueue.main.sync(", deinit)
        self.assertIn("scheduleInvalidatingTeardown", deinit)

        screen = read("submodules/TelegramUI/Components/VideoMessageCameraScreen/Sources/VideoMessageCameraScreen.swift")
        self.assertGreaterEqual(screen.count("stopCapture(invalidate: true)"), 1)
        self.assertIn("forceNoBigParts: true, useLargerParts: true", screen)


if __name__ == "__main__":
    unittest.main()

"""Pin the round-video send path so Telegram keeps `round_message`.

Telegram servers silently drop the round-video flag and deliver a regular video
when the uploaded file is not square, larger than 480 px, or longer than 60 s.
These checks run without Swift: they read the production sources and replay the
square-size rule the exporter uses.
"""
import math
import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


def square_side(width, height, maximum_side=480.0, block=16.0):
    side = min(width, height, maximum_side)
    return max(block, math.floor(side / block) * block)


class RoundVideoUploadTests(unittest.TestCase):
    def test_recording_profile_stays_at_official_480(self):
        source = read("submodules/Camera/Sources/RoundVideoRecordingProfile.swift")
        self.assertIn("public static let maximumOutputSide = 480", source)
        self.assertIn("self.outputSide = Self.maximumOutputSide", source)
        self.assertNotIn("maximumQuality && !limitToVga ? 640 : 480", source)
        self.assertIn("maximumQuality ? (recordAt60FPS ? 7_500_000 : 5_000_000)", source)

    def test_encoding_profile_clamps_stored_640(self):
        source = read("submodules/TelegramUI/Components/MediaEditor/Sources/VideoMessageEncodingProfile.swift")
        self.assertIn("self.maximumDimension = 480", source)
        self.assertNotIn("maximumDimension > 480 ? 640 : 480", source)

    def test_export_dimensions_are_square(self):
        source = read("submodules/TelegramUI/Components/MediaEditor/Sources/MediaEditorValues.swift")
        self.assertIn("func videoMessageSquareSize(_ size: CGSize, maximumSide: CGFloat) -> CGSize", source)
        self.assertIn("return videoMessageSquareSize(cropSize.aspectFitted(CGSize(width: maxSide, height: maxSide)), maximumSide: maxSide)", source)
        self.assertIn("self.dimensions = videoMessageSquareSize(oriented, maximumSide: CGFloat(profile.maximumDimension))", source)
        self.assertNotIn("self.dimensions = targetSize(\n            cropSize: CGSize(width: cropSize.width * scale, height: cropSize.height * scale)", source)

        # Official targetSize turns 401×400 into 400×399. The square rule keeps 400×400.
        self.assertEqual(square_side(401, 400), 400)
        self.assertEqual(square_side(400, 400), 400)
        self.assertEqual(square_side(480, 480), 480)
        self.assertEqual(square_side(640, 640), 480)
        self.assertEqual(square_side(240, 240), 240)
        self.assertEqual(square_side(399, 399), 384)
        for width, height in ((401, 400), (402, 400), (640, 640), (1080, 1920), (1920, 1080), (399, 401)):
            side = square_side(width, height)
            self.assertLessEqual(side, min(width, height, 480))
            self.assertEqual(side % 16, 0)

    def test_legacy_camera_does_not_append_raw_frames(self):
        source = read("submodules/Camera/CameraLegacy/Sources/CameraOutput.swift")
        exclusive = source[source.index("let processedSampleBuffer = self.processRoundVideoSampleBuffer(sampleBuffer, additional: additional, transitionFactor: transitionFactor)"):]
        exclusive = exclusive[:exclusive.index("} else {")]
        self.assertIn("videoRecorder.appendSampleBuffer(processedSampleBuffer)", exclusive)
        self.assertNotIn("videoRecorder.appendSampleBuffer(sampleBuffer)", exclusive)
        self.assertIn("AVVideoCodecKey: AVVideoCodecType.h264", source)

    def test_camera_send_reencodes_unsafe_files(self):
        source = read("submodules/TelegramUI/Components/VideoMessageCameraScreen/Sources/VideoMessageCameraScreen.swift")
        self.assertIn("flags: [.instantRoundVideo]", source)
        self.assertIn("roundVideoRecordingNeedsExport(path: video.videoPath, dimensions: video.dimensions, duration: finalDuration)", source)
        self.assertIn("if finalDuration > RoundVideoRecordingProfile.maximumDuration", source)
        self.assertIn("guard let resourceAdjustments else", source)
        self.assertIn("let exportSide = min(exportWidth, exportHeight, RoundVideoRecordingProfile.maximumOutputSide)", source)
        self.assertIn("qualityPreset: .videoMessage", source)
        helper = source[source.index("private func roundVideoTrackSizeIsServerSafe"):source.index("struct CameraState")]
        self.assertIn("dimensions.width != dimensions.height", helper)
        self.assertIn("dimensions.width > maximumSide", helper)
        self.assertIn("duration > RoundVideoRecordingProfile.maximumDuration", helper)
        self.assertIn("asset.tracks(withMediaType: .video)", helper)
        self.assertIn("width < 1.0 || height < 1.0", helper)
        self.assertIn("CMVideoFormatDescriptionGetDimensions", helper)
        self.assertIn("if !sawFormatSize", helper)
        self.assertIn("if hasAdjustments {", source)
        self.assertIn("liveUploadData = nil", source)

        def track_safe(width, height, maximum_side=480.0):
            if width < 1.0 or height < 1.0:
                return False
            if abs(width - height) > 1.0:
                return False
            if max(width, height) > maximum_side + 0.5:
                return False
            return True

        # An unread AVAsset track reports 0×0. The old check treated that as square
        # (`abs(0 - 0) > 1` is false) and uploaded the unverified file.
        self.assertFalse(track_safe(0, 0))
        self.assertFalse(track_safe(1920, 1080))
        self.assertFalse(track_safe(1920, 1440))
        self.assertFalse(track_safe(640, 640))
        self.assertTrue(track_safe(400, 400))
        self.assertTrue(track_safe(480, 480))

    def test_gallery_and_legacy_paths_clamp_duration_and_square(self):
        picker = read("submodules/LegacyMediaPickerUI/Sources/LegacyMediaPickers.swift")
        self.assertIn("isRoundVideo ? [.instantRoundVideo] : [.supportsStreaming]", picker)
        self.assertIn("finalDuration = min(finalDuration, 60.0)", picker)
        self.assertIn("videoMessageDimensions(for: adjustments.cropRect.size)", picker)

        legacy = read("submodules/TelegramUI/Components/LegacyInstantVideoController/Sources/LegacyInstantVideoController.swift")
        self.assertIn("finalDuration = min(finalDuration, 60.0)", legacy)
        self.assertIn("flags: [.instantRoundVideo]", legacy)
        self.assertIn("sourceIsServerSafe", legacy)

        converter = read("submodules/LegacyComponents/Sources/TGMediaVideoConverter.m")
        self.assertIn("_squareVideoMessageSize", converter)
        self.assertIn("preset == TGMediaVideoConversionPresetVideoMessage && CMTimeGetSeconds(timeRange.duration) > 60.0", converter)

        export = read("submodules/TelegramUI/Components/VideoMessageCameraScreen/Sources/RoundVideoFromExistingVideo.swift")
        self.assertIn("public static let maximumSide: CGFloat = 480.0", export)
        self.assertIn("public static let maximumDuration: Double = 60.0", export)

        screen = read("submodules/TelegramUI/Components/VideoMessageCameraScreen/Sources/VideoMessageCameraScreen.swift")
        self.assertIn("var hasAdjustments = results.count > 1 || self.existingVideo != nil", screen)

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
        # Regular videos and stories with unreadable adjustments fall back to the legacy converter, as in 13.5.
        self.assertNotIn("if resource.adjustments != nil && mediaEditorValues == nil && adjustments == nil", fetch)
        self.assertNotIn("if isStory && mediaEditorValues == nil", fetch)
        self.assertIn("configuration.useStreamingWriter = isStory ? useStreamingStoryVideoWriter : useStreamingChatVideoWriter", fetch)

        export = read("submodules/TelegramUI/Components/MediaEditor/Sources/MediaEditorValues.swift")
        video_message = export[export.index("if qualityPreset == .videoMessage"):]
        self.assertIn("useHEVC = false", video_message)

    def test_send_as_round_video_opens_the_camera_screen(self):
        recording = read("submodules/TelegramUI/Sources/Chat/ChatControllerMediaRecording.swift")
        self.assertIn("func presentRoundVideoPreview(_ request: MediaPickerRoundVideoRequest)", recording)
        self.assertIn("guard let videoRecorder = self.requestVideoRecorder(existingVideo: video) else {", recording)
        self.assertIn("self.sendMessages(transformedMessages)", recording)

    def test_live_preupload_does_not_force_big_parts_or_reuse_input_file_big(self):
        # Live upload of a recording longer than 1.5 s starts MessageMediaPreuploadManager.add.
        # hintFileIsLarge: true makes MultipartUpload emit inputFileBig even for a 200 KB clip,
        # and Telegram then drops round_message. Official 13.5 keeps hintFileIsLarge: false and
        # lets MultipartUpload upgrade only after the file actually exceeds 10 MB.
        preupload = read("submodules/TelegramCore/Sources/State/MessageMediaPreuploadManager.swift")
        add = preupload[preupload.index("func add(network: Network, postbox: Postbox, id: Int64"):]
        add = add[:add.index("func upload(network: Network, postbox: Postbox, source: MultipartUploadSource")]
        self.assertIn("hintFileIsLarge: false, forceNoBigParts: false", add)
        self.assertNotIn("hintFileIsLarge: !encrypt", add)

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


if __name__ == "__main__":
    unittest.main()

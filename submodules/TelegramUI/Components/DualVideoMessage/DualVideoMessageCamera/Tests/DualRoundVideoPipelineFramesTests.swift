import XCTest
import CoreImage
import CoreVideo
import TelegramCore
import DualRoundVideoModel
import DualRoundVideoRendering
@testable import DualVideoMessageCamera

/// The preview draws a camera's picture in one pass from its buffer while the picture is the frame's own
/// (`DualRoundVideoDirectRenderer`): the pipeline keeps each camera's frame beside its picture for that.
final class DualRoundVideoPipelineFramesTests: XCTestCase {
    /// A test process has no shared logger otherwise (`Logger.shared` asserts).
    private static let loggerInstalled: Bool = {
        let path = NSTemporaryDirectory() + "DualRoundVideoPipelineFramesTests-logs"
        try? FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true)
        let logger = Logger(rootPath: path, basePath: path)
        logger.logToFile = false
        logger.logToConsole = false
        Logger.setSharedLogger(logger)
        return true
    }()

    override func setUp() {
        super.setUp()
        XCTAssertTrue(Self.loggerInstalled)
    }

    func testEachCamerasFrameIsKeptBesideItsOwnPicture() throws {
        let pipeline = DualRoundVideoPipeline(source: SyntheticDualCameraSource(), state: DualRoundVideoState(mainCamera: .front, isDualEnabled: true), audio: false)
        self.addTeardownBlock {
            pipeline.stopCapture()
        }
        pipeline.startCapture()
        let settle = self.expectation(description: "frames")
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
            settle.fulfill()
        }
        self.wait(for: [settle], timeout: 6.0)

        // Read together: a frame that lands between two reads would leave a picture beside another frame's buffer.
        let pictures = pipeline.latestPictures()
        let images = pictures.images
        let frames = pictures.frames
        XCTAssertFalse(images.isEmpty)
        for (camera, image) in images {
            let frame = try XCTUnwrap(frames[camera], "\(camera)")
            XCTAssertTrue(frame.image === image, "\(camera)")
            XCTAssertEqual(CVPixelBufferGetPixelFormatType(frame.pixelBuffer), kCVPixelFormatType_32BGRA)
            // The orientation takes the buffer's picture onto the camera's.
            let buffer = CGRect(x: 0.0, y: 0.0, width: CGFloat(CVPixelBufferGetWidth(frame.pixelBuffer)), height: CGFloat(CVPixelBufferGetHeight(frame.pixelBuffer)))
            XCTAssertEqual(buffer.applying(frame.orientation), image.extent, "\(camera)")
        }
    }

    /// Both synthetic inputs continually emit distinct frames, even when AVFoundation would
    /// have removed a physical input. Revocation must clear CI and direct Metal paths.
    func testOnlyExplicitlySelectedLensesReachPreviewAndWriterInput() throws {
        let pipeline = DualRoundVideoPipeline(source: SyntheticDualCameraSource(), state: DualRoundVideoState(mainCamera: .front, isDualEnabled: false), audio: false)
        defer { pipeline.stopCapture() }
        pipeline.startCapture()
        func settle(_ label: String) {
            let done = self.expectation(description: label)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { done.fulfill() }
            self.wait(for: [done], timeout: 6.0)
        }
        settle("front only")
        XCTAssertNotNil(pipeline.latestPictures().images[.front])
        XCTAssertNil(pipeline.latestPictures().images[.back])
        XCTAssertNil(pipeline.latestPictures().frames[.back])
        _ = pipeline.setState(DualRoundVideoState(mainCamera: .front, isDualEnabled: true), animated: false)
        settle("explicitly dual")
        XCTAssertNotNil(pipeline.latestPictures().images[.front])
        XCTAssertNotNil(pipeline.latestPictures().images[.back])
        _ = pipeline.setState(DualRoundVideoState(mainCamera: .back, isDualEnabled: false), animated: false)
        XCTAssertNil(pipeline.latestPictures().images[.front])
        XCTAssertNil(pipeline.latestPictures().frames[.front])
        settle("old callbacks rejected")
        XCTAssertNil(pipeline.latestPictures().images[.front])
        XCTAssertNil(pipeline.latestPictures().frames[.front])
        XCTAssertNotNil(pipeline.latestPictures().images[.back])
    }
}

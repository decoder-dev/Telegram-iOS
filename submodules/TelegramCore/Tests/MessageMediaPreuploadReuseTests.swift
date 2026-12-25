import XCTest
import TelegramApi
@testable import TelegramCore

final class MessageMediaPreuploadReuseTests: XCTestCase {
    func testForceNoBigPartsRefusesABigFilePreuploadResult() {
        let small = MultipartUploadResult.inputFile(.inputFile(.init(id: 1, parts: 2, name: "file.jpg", md5Checksum: "abc")))
        let big = MultipartUploadResult.inputFile(.inputFileBig(.init(id: 1, parts: 2, name: "file.jpg")))

        XCTAssertFalse(multipartUploadResultUsesBigFile(small))
        XCTAssertTrue(multipartUploadResultUsesBigFile(big))
        XCTAssertFalse(multipartUploadResultUsesBigFile(.progress(0.4)))

        XCTAssertTrue(preuploadResultCanBeReused(small, forceNoBigParts: true))
        XCTAssertFalse(preuploadResultCanBeReused(big, forceNoBigParts: true), "a round video must not reuse inputFileBig")
        XCTAssertTrue(preuploadResultCanBeReused(big, forceNoBigParts: false), "a regular video may reuse a big-file upload")
        XCTAssertTrue(preuploadResultCanBeReused(.progress(1.0), forceNoBigParts: true))
    }
}

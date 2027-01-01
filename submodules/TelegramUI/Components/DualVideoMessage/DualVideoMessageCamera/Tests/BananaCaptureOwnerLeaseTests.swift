import XCTest
@testable import DualVideoMessageCamera

final class BananaCaptureOwnerLeaseTests: XCTestCase {
    func testNoImplicitOwnerNoResumeAfterAnyAccountOrSceneLoss() {
        for mask in 0 ..< 256 {
            var lease = BananaCaptureOwnerLease()
            XCTAssertFalse(lease.admitted)
            var lost = false
            for bit in 0 ..< 8 {
                let current = mask & (1 << bit) != 0
                lost = lost || !current
                lease.observe(ownerAndSceneMatch: current)
                XCTAssertEqual(lease.admitted, !lost)
                XCTAssertEqual(lease.revoked, lost)
            }
        }
    }
}

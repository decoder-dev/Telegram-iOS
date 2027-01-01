import XCTest
import DualRoundVideoModel
@testable import DualVideoMessageCamera

final class DualVideoMessageFeaturesTests: XCTestCase {
    func testAccessibleCornerActionEncodesAllFourCornersAsInstantWhenMotionIsReduced() throws {
        let state = DualRoundVideoState(mainCamera: .front, isDualEnabled: true)
        let corners: [DualRoundVideoCorner] = [.bottomLeft, .topRight, .bottomRight, .topLeft]
        let inputs = corners.enumerated().map { i, corner in
            DualRoundVideoTimedInput(time: Double(i + 1) / 4.0, input: .settlePip(corner: corner, velocity: .zero, animated: false))
        }
        let m = DualRoundVideoMetadata(hadDual: true, frame: .standard, duration: 2, initialState: state, inputs: inputs, reactions: [], flips: [])
        let sides = DualRoundVideoSideTimeline(samples: [.init(time: 0, left: .front)])
        let events = try XCTUnwrap(DualRoundVideoDisplayEncoding.events(of: m, sides: sides, timescale: 600))
        for (i, corner) in corners.enumerated() {
            let pts = Int64((i + 1) * 150)
            XCTAssertTrue(events.contains { e in
                guard e.pts == pts, e.isInstant, case let .pipCorner(left, bottom) = e.data else { return false }
                return left == (corner == .topLeft || corner == .bottomLeft) && bottom == (corner == .bottomLeft || corner == .bottomRight)
            })
        }
    }

    private func resolve(key: Any? = nil, premium: Bool, blocked: Bool = false, twoCameras: Bool = true) -> DualVideoMessageFeatures {
        return DualVideoMessageFeatures.resolve(killswitchValue: key, isPremium: premium, isPurchaseBlocked: blocked, isDualSupported: twoCameras)
    }

    /// The server's key wins over everything, then Premium, then the purchase block; Dual needs two cameras.
    func testResolve() {
        XCTAssertEqual(DualVideoMessageFeatures.killswitchKey, "ios_killswitch_disable_dual_video_premium")
        for key in [nil, false, 1.0] as [Any?] {
            for premium in [false, true] {
                for blocked in [false, true] {
                    for twoCameras in [false, true] {
                        let expected: DualVideoMessageFeatures.State
                        switch (key != nil, premium, blocked) {
                        case (true, _, _), (false, true, _):
                            expected = .open
                        case (false, false, false):
                            expected = .locked
                        case (false, false, true):
                            expected = .absent
                        }
                        let features = self.resolve(key: key, premium: premium, blocked: blocked, twoCameras: twoCameras)
                        let name = "key \(String(describing: key)), premium \(premium), blocked \(blocked), two cameras \(twoCameras)"
                        XCTAssertEqual(features.dual, twoCameras ? expected : .absent, name)
                        XCTAssertEqual(features.shapes, expected, name)
                        XCTAssertEqual(features.effects, expected, name)
                        XCTAssertEqual(features.isPremium, premium, name)
                        for feature in DualVideoMessageFeature.allCases {
                            let state: DualVideoMessageFeatures.State
                            switch feature {
                            case .dual:
                                state = features.dual
                            case .shapes:
                                state = features.shapes
                            case .effects:
                                state = features.effects
                            }
                            XCTAssertEqual(features[feature], state, name)
                        }
                    }
                }
            }
        }
    }

    func testFreshPermissionAfterRecordingAndRestrictedDestinationNeverPublish() {
        let free = self.resolve(premium: false)
        let paid = self.resolve(premium: true)
        let serverOpened = self.resolve(key: false, premium: false)
        let mono = DualRoundVideoState(mainCamera: .front, isDualEnabled: false)
        let dual = DualRoundVideoState(mainCamera: .back, isDualEnabled: true)
        var metadata = DualRoundVideoMetadata(hadDual: false, frame: .standard, duration: 1, initialState: mono, inputs: [], reactions: [], flips: [])
        XCTAssertTrue(free.permitsRecording(metadata))
        let protectedInputs: [DualRoundVideoLayoutInput] = [.setShape(.heart, animated: false), .reset(mono, shape: .hexagon, corner: .topLeft), .setState(dual, animated: true, flipDirection: nil), .reset(dual, shape: .circle, corner: .topRight), .beginPipDrag, .endPipDrag(velocity: .zero), .updatePipDrag(center: .zero), .settlePip(corner: .bottomRight, velocity: .zero, animated: false)]
        for step in protectedInputs {
            metadata.inputs = [.init(time: 0, input: step), .init(time: 0.9, input: .reset(mono, shape: .circle, corner: .topRight))]
            XCTAssertTrue(paid.permitsRecording(metadata))
            XCTAssertTrue(serverOpened.permitsRecording(metadata))
            XCTAssertFalse(free.permitsRecording(metadata))
            for owner in [false, true] {
                for destination in [false, true] {
                    for current in [paid, free] {
                        var stagedWrites = 0
                        let expected = owner && destination && current == paid
                        let result = BananaCaptureOwnerLease.publishIfAllowed(owner: owner, destination: destination, content: current.permitsRecording(metadata)) { stagedWrites += 1 }
                        XCTAssertEqual(result, expected)
                        XCTAssertEqual(stagedWrites, expected ? 1 : 0)
                    }
                }
            }
        }
        metadata.inputs = []
        metadata.hadDual = true
        XCTAssertFalse(free.permitsRecording(metadata))
        metadata.hadDual = false
        metadata.reactions = [.init(kind: .like, time: 0.3, position: .zero)]
        XCTAssertFalse(free.permitsRecording(metadata))
    }

    func testFeaturesOnlyOpen() {
        let locked = self.resolve(premium: false)
        let open = self.resolve(premium: true)
        let absent = self.resolve(premium: false, blocked: true)
        XCTAssertEqual(locked.following(open), open)
        XCTAssertEqual(open.following(locked).locked, [])
        XCTAssertEqual(open.following(absent).shapes, .open)
        XCTAssertEqual(locked.following(absent).locked, [.dual, .shapes, .effects])
        // (A lock doesn't come up where there was nothing; the feature itself does, with Premium.)
        XCTAssertEqual(absent.following(locked).shapes, .absent)
        XCTAssertEqual(absent.following(open), open)
        // (Premium itself is followed as it is.)
        XCTAssertFalse(open.following(locked).isPremium)
    }

    /// The server's key opens the features without Premium.
    func testServerKeyIsNotPremium() {
        let opened = self.resolve(premium: false).following(self.resolve(key: true, premium: false))
        XCTAssertEqual(opened.locked, [])
        XCTAssertFalse(opened.isPremium)
    }

    func testPagesAreTheLockedFeatures() {
        XCTAssertEqual(self.resolve(premium: false).locked, [.dual, .shapes, .effects])
        XCTAssertEqual(self.resolve(premium: false, twoCameras: false).locked, [.shapes, .effects])
        XCTAssertEqual(self.resolve(premium: false, blocked: true).locked, [])
        XCTAssertEqual(self.resolve(premium: true).locked, [])
    }

    func testRememberedChoicesWaitForPremium() {
        XCTAssertEqual(self.resolve(premium: false).startShape(remembered: .heart), .circle)
        XCTAssertEqual(self.resolve(premium: false, blocked: true).startShape(remembered: .heart), .circle)
        XCTAssertEqual(self.resolve(premium: true).startShape(remembered: .heart), .heart)
        XCTAssertFalse(self.resolve(premium: false).startsWithEffects(remembered: true))
        XCTAssertTrue(self.resolve(premium: true).startsWithEffects(remembered: true))
        XCTAssertFalse(self.resolve(premium: true).startsWithEffects(remembered: false))
    }
}

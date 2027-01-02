import Foundation
import XCTest
import SwiftSignalKit
import TgVoipWebrtc
@testable import TelegramVoip

// The 1:1 call versions the app advertises. The legacy engine (2.7.7, 5.0.0) is gone: a peer that speaks only those
// can no longer call us.
final class CallVersionsTests: XCTestCase {
    func testLegacyVersionsAreNotAdvertised() {
        let versions = OngoingCallContext.versions(includeExperimental: true, includeReference: true).map { $0.version }
        XCTAssertFalse(versions.contains("2.7.7"))
        XCTAssertFalse(versions.contains("5.0.0"))
        XCTAssertTrue(versions.contains("11.0.0"))
        XCTAssertTrue(versions.contains("13.0.0"))
    }

    func testManagedProxyCompatibilityIsRestrictedToAuditedEngines() {
        let supported = Set(["7.0.0", "8.0.0", "9.0.0", "12.0.0", "13.0.0"])
        let advertised = Set(OngoingCallContext.versions(includeExperimental: true, includeReference: true).map { $0.version })
        XCTAssertTrue(supported.isSubset(of: advertised))
        for version in advertised.union(["5.0.0", "99.0.0", "unknown"]) {
            XCTAssertEqual(OngoingCallThreadLocalContextWebrtc.supportsManagedProxy(version: version), supported.contains(version), version)
        }
    }

    func testUnsupportedManagedProxyEnginesFailWithoutStartingOrSendingMediaSignaling() {
        for version in ["10.0.0", "11.0.0", "14.0.0", "18.0.0", "19.0.0", "99.0.0"] {
            let proxy = VoipProxyServerWebrtc(host: "127.0.0.1", port: 1, username: "fixture", password: "fixture")
            proxy.managed = true
            let failed = self.expectation(description: "managed engine rejects \(version)")
            failed.assertForOverFulfill = true
            let context = self.makeContextWithoutEngine(version: version, proxy: proxy, onSignal: { _ in
                XCTFail("Unsupported managed engine must never send media signaling")
            })
            context.stateChanged = { state, _, _, _, _, _ in
                if state == .failed {
                    failed.fulfill()
                } else if state == .connected || state == .reconnecting {
                    XCTFail("Unsupported managed engine must not connect")
                }
            }
            self.wait(for: [failed], timeout: 2.0)
            let stopped = self.expectation(description: "managed rejection returns empty traffic \(version)")
            context.stop { debugLog, wifiSent, wifiReceived, mobileSent, mobileReceived in
                XCTAssertEqual(debugLog, "")
                XCTAssertEqual(wifiSent + wifiReceived + mobileSent + mobileReceived, 0)
                stopped.fulfill()
            }
            self.wait(for: [stopped], timeout: 2.0)
        }
    }

    // A version no engine is registered for (a legacy one, say) gets no engine: the call must end as failed rather
    // than wait for state updates that never come, or crash on the missing engine.
    func testUnknownVersionFailsInsteadOfCrashing() {
        let failed = self.expectation(description: "the call reports failed")
        let context = OngoingCallThreadLocalContextWebrtc(
            version: "5.0.0",
            customParameters: nil,
            opusDnnWeights: nil,
            queue: ContextQueueImpl(queue: Queue.mainQueue()),
            proxy: nil,
            networkType: .wifi,
            dataSaving: .never,
            derivedState: Data(),
            key: Data(count: 256),
            isOutgoing: true,
            connections: [],
            maxLayer: 92,
            allowP2P: false,
            allowTCP: false,
            enableStunMarking: false,
            logPath: "",
            statsLogPath: "",
            sendSignalingData: { _ in },
            videoCapturer: nil,
            preferredVideoCodec: nil,
            audioInputDeviceId: "",
            audioDevice: nil,
            directConnection: nil
        )
        context.stateChanged = { state, _, _, _, _, _ in
            if state == .failed {
                failed.fulfill()
            }
        }
        self.wait(for: [failed], timeout: 2.0)
        context.stop(nil)
    }

    // A context without an engine still answers stop, once: the call's end waits for that result (its debug log and
    // traffic). A second stop gets nothing, as after an engine's stop: answering it would upload the call's log again.
    func testStopWithoutAnEngineCompletesOnce() {
        let context = self.makeContextWithoutEngine()

        let stopped = self.expectation(description: "the first stop completes")
        stopped.assertForOverFulfill = true
        context.stop { debugLog, bytesSentWifi, bytesReceivedWifi, bytesSentMobile, bytesReceivedMobile in
            XCTAssertEqual(debugLog, "")
            XCTAssertEqual(bytesSentWifi + bytesReceivedWifi + bytesSentMobile + bytesReceivedMobile, 0)
            stopped.fulfill()
        }
        self.wait(for: [stopped], timeout: 2.0)

        let stoppedAgain = self.expectation(description: "a second stop does not complete")
        stoppedAgain.isInverted = true
        context.stop { _, _, _, _, _ in
            stoppedAgain.fulfill()
        }
        self.wait(for: [stoppedAgain], timeout: 0.5)
    }

    // A version no engine is registered for: the context has no engine.
    private func makeContextWithoutEngine(version: String = "5.0.0", proxy: VoipProxyServerWebrtc? = nil, onSignal: @escaping (Data) -> Void = { _ in }) -> OngoingCallThreadLocalContextWebrtc {
        return OngoingCallThreadLocalContextWebrtc(
            version: version,
            customParameters: nil,
            opusDnnWeights: nil,
            queue: ContextQueueImpl(queue: Queue.mainQueue()),
            proxy: proxy,
            networkType: .wifi,
            dataSaving: .never,
            derivedState: Data(),
            key: Data(count: 256),
            isOutgoing: true,
            connections: [],
            maxLayer: 92,
            allowP2P: false,
            allowTCP: false,
            enableStunMarking: false,
            logPath: "",
            statsLogPath: "",
            sendSignalingData: onSignal,
            videoCapturer: nil,
            preferredVideoCodec: nil,
            audioInputDeviceId: "",
            audioDevice: nil,
            directConnection: nil
        )
    }
}

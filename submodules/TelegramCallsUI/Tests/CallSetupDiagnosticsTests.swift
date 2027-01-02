import Foundation
import XCTest
import TelegramCore
import TelegramVoip
@testable import TelegramCallsUI

final class CallSetupDiagnosticsTests: XCTestCase {
    private let established = CallSessionState.active(
        id: CallId(id: 314159265, accessHash: 271828182),
        key: Data("secret-key-marker".utf8), keyVisualHash: Data("secret-hash-marker".utf8),
        connections: CallSessionConnectionSet(primary: .webRtcReflector(
            CallSessionConnection.WebRtcReflector(id: 111222333, hasStun: true, hasTurn: true,
                ip: "192.0.2.101", ipv6: "2001:db8::101", port: 12345,
                username: "secret-username-marker", password: "secret-password-marker")
        ), alternatives: []),
        maxLayer: 99, version: "secret-version-marker", customParameters: "secret-parameters-marker",
        allowsP2P: true, supportsConferenceCalls: true
    )

    private func record(_ state: CallSessionState, media: OngoingCallContextState.State? = nil,
                        context: Bool = false, available: Bool = false,
                        diagnostics: inout CallSetupDiagnostics) -> String? {
        return diagnostics.record(session: state, mediaState: media, contextExists: context,
            audioControlAvailable: available, sharedAudioContext: true, outgoing: true)
    }

    func testSignalingAndMediaStayDistinctAndDeduplicate() {
        var diagnostics = CallSetupDiagnostics()
        XCTAssertEqual(record(.requesting(ringing: false), available: true, diagnostics: &diagnostics),
            "direction=outgoing signaling=requesting media=notCreated audioControlAvailable=true sharedAudioContext=true end=none")
        XCTAssertNil(record(.requesting(ringing: false), available: true, diagnostics: &diagnostics))
        XCTAssertEqual(record(.requesting(ringing: true), available: true, diagnostics: &diagnostics),
            "direction=outgoing signaling=remoteRinging media=notCreated audioControlAvailable=true sharedAudioContext=true end=none")
        XCTAssertEqual(record(established, available: true, diagnostics: &diagnostics),
            "direction=outgoing signaling=protocolAccepted media=notCreated audioControlAvailable=true sharedAudioContext=true end=none")
        XCTAssertEqual(diagnostics.recordMediaRequest(), "mediaContext=requested")
        XCTAssertNil(diagnostics.recordMediaRequest())
        XCTAssertEqual(record(established, context: true, available: true, diagnostics: &diagnostics),
            "direction=outgoing signaling=protocolAccepted media=awaitingState audioControlAvailable=true sharedAudioContext=true end=none")
        XCTAssertEqual(record(established, media: .initializing, context: true, available: true, diagnostics: &diagnostics),
            "direction=outgoing signaling=protocolAccepted media=initializing audioControlAvailable=true sharedAudioContext=true end=none")
        XCTAssertEqual(record(established, media: .connected, context: true, available: true, diagnostics: &diagnostics),
            "direction=outgoing signaling=protocolAccepted media=connected audioControlAvailable=true sharedAudioContext=true end=none")
        XCTAssertNil(record(established, media: .connected, context: true, available: true, diagnostics: &diagnostics))
    }

    func testServerTextAndProtocolAssociatedValuesNeverAppear() {
        var diagnostics = CallSetupDiagnostics()
        let active = record(established, media: .initializing, context: true, diagnostics: &diagnostics)
        XCTAssertEqual(active, "direction=outgoing signaling=protocolAccepted media=initializing audioControlAvailable=false sharedAudioContext=true end=none")
        let end = CallSessionState.terminated(id: CallId(id: 123456789, accessHash: 987654321),
            reason: .error(.serverProvided(text: "secret-server-text-marker")), options: CallTerminationOptions())
        XCTAssertEqual(record(end, media: .failed, context: true, diagnostics: &diagnostics),
            "direction=outgoing signaling=terminated media=failed audioControlAvailable=false sharedAudioContext=true end=serverError")
        var upgrade = CallSetupDiagnostics()
        XCTAssertEqual(record(.switchedToConference(slug: "secret-conference-marker"), diagnostics: &upgrade),
            "direction=outgoing signaling=conference media=notCreated audioControlAvailable=false sharedAudioContext=true end=conference")
    }

    func testReconnectionsAreBoundedButTerminalAlwaysRecordedOnce() {
        var diagnostics = CallSetupDiagnostics()
        var count = 0
        for i in 0..<1000 {
            if record(established, media: i.isMultiple(of: 2) ? .reconnecting : .connected,
                      context: true, diagnostics: &diagnostics) != nil {
                count += 1
            }
        }
        XCTAssertEqual(count, CallSetupDiagnostics.transitionLimit)
        let end = CallSessionState.terminated(id: nil, reason: .error(.disconnected), options: CallTerminationOptions())
        XCTAssertEqual(record(end, media: .failed, context: true, diagnostics: &diagnostics),
            "direction=outgoing signaling=terminated media=failed audioControlAvailable=false sharedAudioContext=true end=disconnected")
        XCTAssertNil(record(end, media: .failed, context: true, diagnostics: &diagnostics))
        XCTAssertNil(record(established, media: .connected, context: true, diagnostics: &diagnostics))
        XCTAssertNil(diagnostics.recordMediaRequest())
    }

    func testIncomingAudioControlAvailabilityDoesNotClaimConnectedMedia() {
        var diagnostics = CallSetupDiagnostics()
        XCTAssertEqual(diagnostics.record(session: .accepting, mediaState: nil, contextExists: false,
            audioControlAvailable: true, sharedAudioContext: false, outgoing: false),
            "direction=incoming signaling=accepting media=notCreated audioControlAvailable=true sharedAudioContext=false end=none")
        XCTAssertEqual(diagnostics.record(session: .accepting, mediaState: nil, contextExists: false,
            audioControlAvailable: false, sharedAudioContext: false, outgoing: false),
            "direction=incoming signaling=accepting media=notCreated audioControlAvailable=false sharedAudioContext=false end=none")
        XCTAssertNil(diagnostics.record(session: .accepting, mediaState: nil, contextExists: false,
            audioControlAvailable: false, sharedAudioContext: false, outgoing: false))
    }
}

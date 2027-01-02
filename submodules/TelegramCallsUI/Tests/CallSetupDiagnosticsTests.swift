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

    func testExternalReplacementBindsExactObservedSetAndExcludesOnlyOwnUUID() {
        let old = UUID()
        let newer = UUID()
        let own = UUID()
        let consent = ExternalCallConsentIdentity(hasManagedCall: false, activeSystemCalls: [old])
        XCTAssertTrue(consent.matches(activeSystemCalls: [old]))
        XCTAssertTrue(consent.matches(activeSystemCalls: [old, own], ownSystemCall: own))
        XCTAssertFalse(consent.matches(activeSystemCalls: [newer, own], ownSystemCall: own))
        XCTAssertFalse(consent.matches(activeSystemCalls: [old, newer], ownSystemCall: own))
        XCTAssertFalse(consent.matches(activeSystemCalls: [own], ownSystemCall: own))
        XCTAssertFalse(consent.matches(activeSystemCalls: []))
        let idle = ExternalCallConsentIdentity(hasManagedCall: false, activeSystemCalls: [])
        XCTAssertTrue(idle.matches(activeSystemCalls: [own], ownSystemCall: own))
        XCTAssertFalse(idle.matches(activeSystemCalls: [newer, own], ownSystemCall: own))
    }

    func testPrivateSystemAuthorizationCannotBeReboundOrReusedAfterCancellation() {
        let own = UUID()
        let unrelated = UUID()
        var permitted = true
        var invalidations = 0
        var observed: [UUID?] = []
        let authorization = CallKitOutgoingAuthorization(check: { uuid in
            observed.append(uuid)
            return permitted
        }, invalidate: { invalidations += 1 })
        XCTAssertTrue(authorization.permits())
        XCTAssertNil(observed.last!)
        XCTAssertTrue(authorization.bindSystemCallId(own))
        XCTAssertTrue(authorization.ownsSystemCall(own))
        XCTAssertTrue(authorization.permits(systemCallId: own))
        XCTAssertFalse(authorization.bindSystemCallId(unrelated))
        XCTAssertFalse(authorization.permits(systemCallId: unrelated))
        permitted = false
        XCTAssertFalse(authorization.permits())
        permitted = true
        authorization.invalidate()
        authorization.invalidate()
        XCTAssertEqual(invalidations, 1)
        XCTAssertFalse(authorization.permits(systemCallId: own))
    }

    func testForwardedSystemStartTicketsRejectLateEndResetAndSupersededCompletion() {
        let ended = UUID()
        let other = UUID()
        var tickets = CallKitOutgoingStartTickets()
        let oldTicket = tickets.forward(ended)
        let otherTicket = tickets.forward(other)
        XCTAssertTrue(tickets.cancel(ended))
        XCTAssertFalse(tickets.consume(ended, ticket: oldTicket))
        XCTAssertFalse(tickets.matches(ended, ticket: oldTicket))
        XCTAssertTrue(tickets.matches(other, ticket: otherTicket))
        XCTAssertTrue(tickets.contains(other))
        XCTAssertTrue(tickets.consume(other, ticket: otherTicket))
        let beforeReset = tickets.forward(ended)
        tickets.reset()
        XCTAssertFalse(tickets.consume(ended, ticket: beforeReset))
        let staleTicket = tickets.forward(ended)
        let newTicket = tickets.forward(ended)
        XCTAssertFalse(tickets.consume(ended, ticket: staleTicket))
        XCTAssertTrue(tickets.consume(ended, ticket: newTicket))
        XCTAssertFalse(tickets.consume(ended, ticket: newTicket))
    }

    func testSystemOriginatedLifetimeDoesNotRequireUIForegroundButStopsOnEnd() {
        let call = UUID()
        var tickets = CallKitOutgoingStartTickets()
        let ticket = tickets.forward(call)
        let authorization = CallKitOutgoingAuthorization(isUIIntent: false, check: { _ in
            return tickets.matches(call, ticket: ticket)
        }, invalidate: {})
        XCTAssertFalse(authorization.isUIIntent)
        XCTAssertTrue(authorization.bindSystemCallId(call))
        XCTAssertTrue(authorization.permits())
        tickets.cancel(call)
        XCTAssertFalse(authorization.permits(systemCallId: call))
    }

    func testDelayedReplacementCannotEndAnotherCallOrSupersedeNewIntent() {
        var revision = CallReplacementRevision()
        let alert = revision.value
        // A refused confirmation must not consume a newer or eligible request.
        XCTAssertFalse(revision.claim(expected: alert, sameOwner: false, sameRoute: true, mayEndCurrent: true, hasCurrent: true))
        XCTAssertFalse(revision.claim(expected: alert, sameOwner: true, sameRoute: false, mayEndCurrent: true, hasCurrent: true))
        XCTAssertFalse(revision.claim(expected: alert, sameOwner: true, sameRoute: true, mayEndCurrent: false, hasCurrent: true))
        XCTAssertEqual(revision.value, alert)
        revision.changed() // New call (including another call with the same peer).
        revision.changed() // It ended; an idle slot does not restore that old consent.
        XCTAssertFalse(revision.claim(expected: alert, sameOwner: true, sameRoute: true, mayEndCurrent: true, hasCurrent: false))
        let newAlert = revision.value
        XCTAssertTrue(revision.claim(expected: newAlert, sameOwner: true, sameRoute: true, mayEndCurrent: true, hasCurrent: true))
        XCTAssertFalse(revision.claim(expected: newAlert, sameOwner: true, sameRoute: true, mayEndCurrent: true, hasCurrent: true))
    }

    func testDeferredForegroundCallCannotResumeAfterOwnerOrForegroundLoss() {
        for (owner, foreground) in [(false, true), (true, false), (false, false)] {
            var pending = ForegroundCallIntentState(deadline: 60)
            XCTAssertFalse(pending.permits(now: 0, sameManager: true))
            pending.observe(sameOwner: true, foreground: true)
            XCTAssertTrue(pending.permits(now: 1, sameManager: true))
            pending.observe(sameOwner: owner, foreground: foreground)
            XCTAssertFalse(pending.permits(now: 2, sameManager: true))
            pending.observe(sameOwner: true, foreground: true)
            XCTAssertFalse(pending.permits(now: 3, sameManager: true))
        }
        var valid = ForegroundCallIntentState(deadline: 60)
        valid.observe(sameOwner: true, foreground: true)
        XCTAssertFalse(valid.permits(now: 1, sameManager: false))
        XCTAssertTrue(valid.permits(now: 59.99, sameManager: true))
        XCTAssertFalse(valid.permits(now: 60, sameManager: true))
        valid.cancel()
        XCTAssertFalse(valid.permits(now: 1, sameManager: true))
    }

    func testColdCallAdmissionAwaitsFirstAuthoritativeProxySnapshot() {
        for corrupt in [false, true] {
            let state = CallProxyPolicyState()
            var admissions: [CallMediaProxyRoute] = []
            let subscription = state.whenLoaded.start(next: { _ in
                admissions.append(.resolve(settings: state.settings))
            })
            XCTAssertFalse(state.loaded)
            XCTAssertTrue(admissions.isEmpty)
            state.receive(corrupt ? nil : .defaultSettings)
            XCTAssertTrue(state.loaded)
            XCTAssertEqual(admissions, [corrupt ? .unavailable : .allowed(nil)])
            state.receive(.defaultSettings)
            XCTAssertEqual(admissions.count, 1)
            subscription.dispose()
        }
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

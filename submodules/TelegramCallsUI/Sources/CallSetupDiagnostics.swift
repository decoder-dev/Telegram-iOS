import TelegramCore
import TelegramVoip

/// Bounded lifecycle breadcrumbs for an unanswered or nonconnecting private call.
/// Associated values (keys, IDs, addresses, endpoint credentials, server text,
/// conference slug) never enter the diagnostic snapshot or the log line.
struct CallSetupDiagnostics {
    private enum Signaling: String, Equatable {
        case requesting, remoteRinging, incomingRinging, accepting, protocolAccepted, conference, dropping, terminated
    }

    private enum Media: String, Equatable {
        case notCreated, awaitingState, initializing, connected, reconnecting, failed
    }

    private enum End: String, Equatable {
        case none, hungUp, busy, missed, conference, generic, privacyRestricted, unsupported, serverError, disconnected
    }

    private struct Snapshot: Equatable {
        let signaling: Signaling
        let media: Media
        let end: End
        let audioControlAvailable: Bool
        let sharedAudioContext: Bool
        let outgoing: Bool
    }

    private var last: Snapshot?
    private var emitted = 0
    private var emittedTerminal = false
    private var emittedMediaRequest = false

    // State updates also carry reception, video and battery changes; never emit
    // again for those or grow an unbounded log during repeated reconnections.
    static let transitionLimit = 24

    mutating func record(
        session: CallSessionState,
        mediaState: OngoingCallContextState.State?,
        contextExists: Bool,
        audioControlAvailable: Bool,
        sharedAudioContext: Bool,
        outgoing: Bool
    ) -> String? {
        let signaling: Signaling
        let end: End
        switch session {
        case let .requesting(ringing):
            signaling = ringing ? .remoteRinging : .requesting
            end = .none
        case .ringing:
            signaling = .incomingRinging
            end = .none
        case .accepting:
            signaling = .accepting
            end = .none
        case .active:
            signaling = .protocolAccepted
            end = .none
        case .switchedToConference:
            signaling = .conference
            end = .conference
        case let .dropping(reason):
            signaling = .dropping
            end = Self.endCategory(reason)
        case let .terminated(_, reason, _):
            signaling = .terminated
            end = Self.endCategory(reason)
        }

        let media: Media
        switch mediaState {
        case .none:
            media = contextExists ? .awaitingState : .notCreated
        case .some(.initializing):
            media = .initializing
        case .some(.connected):
            media = .connected
        case .some(.reconnecting):
            media = .reconnecting
        case .some(.failed):
            media = .failed
        }

        let current = Snapshot(signaling: signaling, media: media, end: end,
            audioControlAvailable: audioControlAvailable, sharedAudioContext: sharedAudioContext, outgoing: outgoing)
        guard !self.emittedTerminal && current != self.last else {
            return nil
        }
        self.last = current
        if signaling == .terminated {
            // The terminal state remains diagnosable even after the normal budget.
            self.emittedTerminal = true
        } else {
            guard self.emitted < Self.transitionLimit else {
                return nil
            }
            self.emitted += 1
        }
        // A protocolAccepted state does not prove a connected media engine; an
        // available audio control does not prove that audio was transmitted.
        return "direction=\(outgoing ? "outgoing" : "incoming") signaling=\(signaling.rawValue) media=\(media.rawValue) audioControlAvailable=\(audioControlAvailable) sharedAudioContext=\(sharedAudioContext) end=\(end.rawValue)"
    }

    mutating func recordMediaRequest() -> String? {
        guard !self.emittedTerminal && !self.emittedMediaRequest else {
            return nil
        }
        self.emittedMediaRequest = true
        // Construction requested, not proof of ICE connectivity, a selected route,
        // actual audio, or even the lower-level engine having started.
        return "mediaContext=requested"
    }

    private static func endCategory(_ reason: CallSessionTerminationReason) -> End {
        switch reason {
        case .ended(.hungUp):
            return .hungUp
        case .ended(.busy):
            return .busy
        case .ended(.missed):
            return .missed
        case .ended(.switchedToConference):
            return .conference
        case .error(.generic):
            return .generic
        case .error(.privacyRestricted):
            return .privacyRestricted
        case .error(.notSupportedByPeer):
            return .unsupported
        case .error(.serverProvided):
            return .serverError
        case .error(.disconnected):
            return .disconnected
        }
    }
}

import Foundation

/// Main-queue-only ownership of the sanitized artifact. Requesting a presentation is not proof
/// of ownership transfer. An expired/terminated request cannot be resurrected by late UIKit callbacks.
struct VisibleRoundExportHandoff {
    enum Phase: Equatable { case idle, waiting, presenting, visible, photosSubmitted, terminal }
    enum Terminal: Equatable { case alreadyTerminal, revokeUnclaimedArtifact, preserveConsumerLease }
    private(set) var phase:Phase = .idle
    private var deadline:Double?

    mutating func begin(now:Double,timeout:Double) -> Bool {
        guard phase == .idle, now.isFinite, timeout.isFinite, timeout > 0, (now+timeout).isFinite else { return false }
        phase = .waiting; deadline=now+timeout
        return true
    }

    mutating func requestPresentation(now:Double) -> Bool {
        guard phase == .waiting, !expired(now:now) else { return false }
        phase = .presenting
        return true
    }

    mutating func confirmPresentation(now:Double,ownerSceneActive:Bool,attachedToOwner:Bool) -> Bool {
        guard phase == .presenting, !expired(now:now), ownerSceneActive, attachedToOwner else { return false }
        phase = .visible; deadline=nil
        return true
    }

    /// Photos has an asynchronous import lease rather than a UI presentation.
    mutating func submitPhotos(now:Double,ownerSceneActive:Bool) -> Bool {
        guard phase == .waiting, !expired(now:now), ownerSceneActive else { return false }
        phase = .photosSubmitted; deadline=nil
        return true
    }

    var acceptsNativeResult:Bool { phase == .visible }
    var acceptsPhotosResult:Bool { phase == .photosSubmitted }
    var waitingForHandoff:Bool { phase == .waiting || phase == .presenting }

    func expired(now:Double) -> Bool {
        guard let deadline else { return false }
        return !now.isFinite || now >= deadline
    }

    mutating func terminate() -> Terminal {
        let previous=phase
        guard previous != .terminal else { return .alreadyTerminal }
        phase = .terminal; deadline=nil
        return previous == .visible || previous == .photosSubmitted ? .preserveConsumerLease : .revokeUnclaimedArtifact
    }
}

import Foundation

/// The camera stores two picture areas in a single encoded video track. Old clients and
/// external exporters can reveal the raw track. API layer support does not prove visual
/// compatibility or physical-device privacy. Leave account capture on the legacy camera
/// until native raw-frame, receiving-client and export tests have verified the candidate.
/// No remote flag, Premium state, launch argument or defaults key can override this gate.
public enum BananaDualVideoCapturePolicy {
    public static let rawAtlasDeliveryVerified = false

    /// Independent of rendering visibility; only the button's explicit camera selection
    /// authorizes attaching an input and accepting its frames.
    public static func permitsLens(isPrimary: Bool, explicitlyDual: Bool) -> Bool {
        return isPrimary || explicitlyDual
    }
}

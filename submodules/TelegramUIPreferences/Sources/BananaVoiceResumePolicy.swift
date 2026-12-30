import Foundation

public enum BananaVoiceResumeDecision: Equatable {
    case ignore
    case clear
    case checkpoint(timestamp: Double, rate: Double)
}

/// Shared by the already existing throttled playback checkpoint and the voice pause
/// event. It performs no storage, I/O, timers, or audio session changes.
public enum BananaVoiceResumePolicy {
    public static let pausedVoiceMinimumDuration: Double = 90

    /// Restore the exact stored speed only when the same message is being
    /// resumed; an explicit seek or an invalid checkpoint keeps the current preference.
    public static func resumeRate(savedTimestamp: Double?, savedRate: Double?, explicitSeek: Bool) -> Double? {
        guard !explicitSeek, let timestamp = savedTimestamp, timestamp.isFinite, timestamp > 5,
              let rate = savedRate, rate.isFinite, rate >= 0.5, rate <= 16.0 else { return nil }
        return rate
    }

    /// A previously stored voice checkpoint is accepted only if it still falls
    /// inside the actual loaded media duration. Unknown/corrupt duration fails closed.
    public static func isValidStoredCheckpoint(duration: Double?, timestamp: Double, rate: Double) -> Bool {
        guard let duration, duration.isFinite, duration > 10,
              timestamp.isFinite, timestamp > 5, timestamp < duration - 5,
              rate.isFinite, rate >= 0.5, rate <= 16.0 else { return false }
        return true
    }

    public static func decision(duration: Double, timestamp: Double, rate: Double, minimumDuration: Double) -> BananaVoiceResumeDecision {
        guard duration.isFinite, timestamp.isFinite, rate.isFinite, minimumDuration.isFinite,
              minimumDuration > 0, duration >= minimumDuration, timestamp >= 0,
              timestamp <= duration, rate >= 0.5, rate <= 16.0 else { return .ignore }
        guard timestamp > 5.0, timestamp < duration - 5.0 else { return .clear }
        return .checkpoint(timestamp: timestamp, rate: rate)
    }
}

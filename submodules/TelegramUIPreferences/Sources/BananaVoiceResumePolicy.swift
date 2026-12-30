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

    public static func decision(duration: Double, timestamp: Double, rate: Double, minimumDuration: Double) -> BananaVoiceResumeDecision {
        guard duration.isFinite, timestamp.isFinite, rate.isFinite, minimumDuration.isFinite,
              minimumDuration > 0, duration >= minimumDuration, timestamp >= 0,
              timestamp <= duration, rate >= 0.5, rate <= 16.0 else { return .ignore }
        guard timestamp > 5.0, timestamp < duration - 5.0 else { return .clear }
        return .checkpoint(timestamp: timestamp, rate: rate)
    }
}

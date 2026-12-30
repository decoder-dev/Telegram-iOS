import Foundation

/// Contextual tips are persisted only after explicit acknowledgement by the user.
/// No notification, clock, observer or background scheduler is involved.
public enum BananaContextualTip: String {
    case focusQueue

    private func key(_ accountId: Int64) -> String {
        return "BananaGram.tip." + self.rawValue + "." + String(accountId)
    }

    public func shouldPresent(accountId: Int64, defaults: UserDefaults = .standard) -> Bool {
        return !defaults.bool(forKey: key(accountId))
    }

    public func dismiss(accountId: Int64, defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: key(accountId))
    }

    /// Compatibility for a caller that has already visibly presented its tip.
    public func claimPresentation(accountId: Int64, defaults: UserDefaults = .standard) -> Bool {
        guard shouldPresent(accountId: accountId, defaults: defaults) else { return false }
        dismiss(accountId: accountId, defaults: defaults)
        return true
    }
}

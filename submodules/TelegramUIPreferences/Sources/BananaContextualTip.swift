import Foundation

/// Tips are claimed only when their corresponding UI is intentionally opened.
/// No notification, clock, observer or background scheduler is involved.
public enum BananaContextualTip: String {
    case focusQueue

    public func claimPresentation(accountId: Int64, defaults: UserDefaults = .standard) -> Bool {
        let key = "BananaGram.tip." + self.rawValue + "." + String(accountId)
        guard !defaults.bool(forKey: key) else { return false }
        defaults.set(true, forKey: key)
        return true
    }
}

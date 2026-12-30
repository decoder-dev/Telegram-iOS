import Foundation

/// View preference only: never changes or discards any individual feature preference.
public enum BananaSimpleMode {
    private static func key(accountId: Int64) -> String {
        return "BananaGram.simpleSettings." + String(accountId)
    }

    public static func isEnabled(accountId: Int64, defaults: UserDefaults = .standard) -> Bool {
        return defaults.bool(forKey: key(accountId: accountId))
    }

    public static func setEnabled(_ enabled: Bool, accountId: Int64, defaults: UserDefaults = .standard) {
        let key = key(accountId: accountId)
        if defaults.bool(forKey: key) != enabled { defaults.set(enabled, forKey: key) }
    }

    /// Keep essential appearance, chat list, security, communication and support choices.
    /// Advanced categories remain accessible from Settings Search or by turning the mode off.
    public static func includesHubItem(_ id: Int32, enabled: Bool) -> Bool {
        if !enabled { return true }
        switch id {
        case 2701, 2702, 1998, 1540, 3, 1997, 2, 1995, 1999, 4, 8, 5, 2380:
            return true
        default:
            return false
        }
    }
}

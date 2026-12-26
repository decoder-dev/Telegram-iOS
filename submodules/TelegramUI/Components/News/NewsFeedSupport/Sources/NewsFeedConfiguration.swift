import Foundation
import TelegramCore

public let newsFeedAppConfigurationKey = "news_feed"

/// Who may use the feed, as the app config's `news_feed` says. The server applies the same rule to every `feed.*`
/// method: `premium` answers `PREMIUM_ACCOUNT_REQUIRED` to an account without Telegram Premium, `disabled` answers
/// `ACCESS_DENIED`.
public enum NewsFeedAccess: Equatable {
    /// `enabled`: every account.
    case enabled
    /// `premium`: accounts with Telegram Premium only.
    case premium
    /// `disabled`: no account.
    case disabled
}

/// `news_feed` as the server sent it; nil when it is missing, of another type or an unknown string.
public func newsFeedAccess(appConfiguration: AppConfiguration) -> NewsFeedAccess? {
    guard let data = appConfiguration.data, let value = data[newsFeedAppConfigurationKey] as? String else {
        return nil
    }
    switch value {
    case "enabled":
        return .enabled
    case "premium":
        return .premium
    case "disabled":
        return .disabled
    default:
        return nil
    }
}

/// BananaGram requires Premium even when the server allows every account.
/// A disabled or unknown configuration and an unavailable feed API always hide News.
public func isNewsFeedEnabled(appConfiguration: AppConfiguration, isPremium: Bool, apiIsAvailable: Bool = newsFeedApiIsAvailable) -> Bool {
    guard apiIsAvailable, isPremium else {
        return false
    }
    switch newsFeedAccess(appConfiguration: appConfiguration) {
    case .enabled, .premium:
        return true
    case .disabled, nil:
        return false
    }
}

import Foundation
import SwiftSignalKit
import Postbox

/// Whether this build supports the feed schema. News separately follows the account's server configuration.
#if TELEGRAM_NEWS_FEED_API
public let newsFeedApiIsAvailable = true
#else
public let newsFeedApiIsAvailable = false
#endif

public extension TelegramEngine {
    final class Feed {
        private let account: Account

        init(account: Account) {
            self.account = account
        }

        public func addedFeedContext(filterId: Int32, requestsHeld: Bool = false) -> AddedFeedContext {
            return AddedFeedContext(account: self.account, filterId: filterId, requestsHeld: requestsHeld)
        }

        public func forYouFeedContext(requestsHeld: Bool = false) -> ForYouFeedContext {
            return ForYouFeedContext(account: self.account, requestsHeld: requestsHeld)
        }

        public func interestCategories() -> Signal<EngineInterestCategories?, NoError> {
            return _internal_feedInterestCategories(account: self.account)
        }

        public func refreshInterestCategories() -> Signal<Never, NoError> {
            return _internal_refreshFeedInterestCategories(account: self.account)
        }

        public func setInterestCategories(ids: [Int32]) -> Signal<Never, NoError> {
            return _internal_setFeedInterestCategories(account: self.account, ids: ids)
        }
    }
}

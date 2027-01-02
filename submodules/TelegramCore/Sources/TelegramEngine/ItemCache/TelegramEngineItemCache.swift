import Foundation
import SwiftSignalKit
import Postbox

public typealias EngineDataBuffer = ValueBoxKey

public extension TelegramEngine {
    final class ItemCache {
        private let account: Account

        init(account: Account) {
            self.account = account
        }

        public func put<T: Codable>(collectionId: Int8, id: EngineDataBuffer, item: T) -> Signal<Never, NoError> {
            return self.account.postbox.transaction { transaction -> Void in
                if let entry = CodableEntry(item) {
                    transaction.putItemCacheEntry(id: ItemCacheEntryId(collectionId: collectionId, key: id), entry: entry)
                }
            }
            |> ignoreValues
        }
        
        /// Scoped preparations must not replace an unfinished payment. The test
        /// and insert run in the same Postbox transaction.
        public func putIfAbsent<T: Codable>(collectionId: Int8, id: EngineDataBuffer, item: T) -> Signal<Bool, NoError> {
            return self.account.postbox.transaction { transaction -> Bool in
                let entryId = ItemCacheEntryId(collectionId: collectionId, key: id)
                guard transaction.retrieveItemCacheEntry(id: entryId) == nil, let entry = CodableEntry(item) else { return false }
                transaction.putItemCacheEntry(id: entryId, entry: entry)
                return true
            }
        }

        /// Never remove a newer/replaced or undecodable entry when retiring a
        /// scoped preparation. Compare and remove in one Postbox transaction.
        public func removeIf<T: Codable>(collectionId: Int8, id: EngineDataBuffer, type: T.Type, predicate: @escaping (T) -> Bool) -> Signal<Never, NoError> {
            return self.account.postbox.transaction { transaction -> Void in
                let entryId = ItemCacheEntryId(collectionId: collectionId, key: id)
                guard let entry = transaction.retrieveItemCacheEntry(id: entryId), let value = entry.get(T.self), predicate(value) else { return }
                transaction.removeItemCacheEntry(id: entryId)
            }
            |> ignoreValues
        }

        public func remove(collectionId: Int8, id: EngineDataBuffer) -> Signal<Never, NoError> {
            return self.account.postbox.transaction { transaction -> Void in
                transaction.removeItemCacheEntry(id: ItemCacheEntryId(collectionId: collectionId, key: id))
            }
            |> ignoreValues
        }
        
        public func clear(collectionIds: [Int8]) -> Signal<Never, NoError> {
            return self.account.postbox.transaction { transaction -> Void in
                for id in collectionIds {
                    transaction.clearItemCacheCollection(collectionId: id)
                }
            }
            |> ignoreValues
        }
    }
}

public extension TelegramEngineUnauthorized {
    final class ItemCache {
        private let account: UnauthorizedAccount

        init(account: UnauthorizedAccount) {
            self.account = account
        }

        public func put<T: Codable>(collectionId: Int8, id: EngineDataBuffer, item: T) -> Signal<Never, NoError> {
            return self.account.postbox.transaction { transaction -> Void in
                if let entry = CodableEntry(item) {
                    transaction.putItemCacheEntry(id: ItemCacheEntryId(collectionId: collectionId, key: id), entry: entry)
                }
            }
            |> ignoreValues
        }
        
        public func get(collectionId: Int8, id: EngineDataBuffer) -> Signal<CodableEntry?, NoError> {
            return self.account.postbox.transaction { transaction -> CodableEntry? in
                return transaction.retrieveItemCacheEntry(id: ItemCacheEntryId(collectionId: collectionId, key: id))
            }
        }
        
        public func remove(collectionId: Int8, id: EngineDataBuffer) -> Signal<Never, NoError> {
            return self.account.postbox.transaction { transaction -> Void in
                transaction.removeItemCacheEntry(id: ItemCacheEntryId(collectionId: collectionId, key: id))
            }
            |> ignoreValues
        }
        
        public func clear(collectionIds: [Int8]) -> Signal<Never, NoError> {
            return self.account.postbox.transaction { transaction -> Void in
                for id in collectionIds {
                    transaction.clearItemCacheCollection(collectionId: id)
                }
            }
            |> ignoreValues
        }
    }
}

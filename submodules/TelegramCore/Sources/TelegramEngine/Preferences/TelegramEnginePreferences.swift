import Foundation
import SwiftSignalKit
import Postbox

public typealias EnginePreferencesEntry = PreferencesEntry

/// Shared database-queue implementation for the engine wrapper and the native
/// two-store privacy regression. No mutation, no cached policy or list index.
public func _internal_readAuthorizedArchivePeerPreference<Value: Decodable, Result>(transaction: Transaction, id: ValueBoxKey, accountPeerId: EnginePeer.Id, peerId: EnginePeer.Id, as type: Value.Type, evaluate: (Value?, Bool) -> Result?) -> Result? {
    guard let state = transaction.getFreshState() as? AuthorizedAccountState, state.peerId == accountPeerId,
          transaction.getFreshPeer(peerId).map({ !$0.isDeleted }) == true else { return nil }
    let value: Value?
    if let entry = transaction.getFreshPreferencesEntry(key: id) {
        guard let decoded = entry.get(type) else { return nil }
        value = decoded
    } else {
        value = nil
    }
    let inArchive = transaction.getPeerChatListInclusion(peerId, fresh: true).groupId == Namespaces.PeerGroup.archive
    return evaluate(value, inArchive)
}

public extension TelegramEngine {
    final class Preferences {
        private let account: Account

        init(account: Account) {
            self.account = account
        }

        /// One authorized-account, read-only archive policy snapshot. Decode inside
        /// the same transaction as membership and the caller's synchronous credential
        /// classifier. Missing and malformed preferences are intentionally distinct.
        /// The caller never receives the Postbox handle or a transaction.
        public func readAuthorizedArchivePeerPreference<Value: Decodable, Result>(id: ValueBoxKey, accountId: Int64, accountPeerId: EnginePeer.Id, peerId: EnginePeer.Id, as type: Value.Type, evaluate: @escaping (Value?, Bool) -> Result?) -> Signal<Result?, NoError> {
            guard self.account.id.int64 == accountId, self.account.peerId == accountPeerId else { return .single(nil) }
            return self.account.postbox.transaction { transaction -> Result? in
                return _internal_readAuthorizedArchivePeerPreference(transaction: transaction, id: id, accountPeerId: accountPeerId, peerId: peerId, as: type, evaluate: evaluate)
            }
        }

        public func update(id: ValueBoxKey, _ f: @escaping (PreferencesEntry?) -> PreferencesEntry?) -> Signal<Never, NoError> {
            return self.account.postbox.transaction { transaction -> Void in
                transaction.updatePreferencesEntry(key: id, { entry in
                    return f(entry)
                })
            }
            |> ignoreValues
        }
    }
}

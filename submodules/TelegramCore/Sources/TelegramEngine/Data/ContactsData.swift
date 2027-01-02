import SwiftSignalKit
import Postbox

public final class EngineContactList {
    public let peers: [EnginePeer]
    public let presences: [EnginePeer.Id: EnginePeer.Presence]

    public init(peers: [EnginePeer], presences: [EnginePeer.Id: EnginePeer.Presence]) {
        self.peers = peers
        self.presences = presences
    }
}

public extension TelegramEngine.EngineData.Item {
    enum Contacts {
        public enum DevicePhoneMatch: Equatable {
            case unknown, unmatched, peer(EnginePeer.Id)
        }
        /// Account-local last import keyed by CNPhoneNumber.stringValue exactly as
        /// imported. Never phone resolution over the network, never enumerate the table.
        public struct DevicePhoneMatches: TelegramEngineDataItem, PostboxViewDataItem {
            public typealias Result = [String: DevicePhoneMatch]
            private let numbers: [String: ValueBoxKey]
            public init(_ rawNumbers: Set<String>) {
                self.numbers = Dictionary(uniqueKeysWithValues: rawNumbers.map { number in
                    (number, TelegramDeviceContactImportIdentifier.phoneNumber(DeviceContactNormalizedPhoneNumber(rawValue: number)).key)
                })
            }
            var key: PostboxViewKey { return .deviceContactImportIdentifiers(Set(self.numbers.values)) }
            public func read(transaction: Transaction) -> Result {
                self.project { key in transaction.getDeviceContactImportInfo(key) }
            }
            func extract(view: PostboxView) -> Result {
                guard let view = view as? DeviceContactImportInfoView else { return [:] }
                return self.project { key in view.values[key] }
            }
            private func project(_ get: (ValueBoxKey) -> PostboxCoding?) -> Result {
                var result: Result = [:]
                for (raw, key) in self.numbers {
                    if let data = get(key) as? TelegramDeviceContactImportedData, case let .imported(_, _, id) = data {
                        if let id { result[raw] = id.namespace == Namespaces.Peer.CloudUser && id.id._internalGetInt64Value() > 0 ? .peer(id) : .unknown }
                        else { result[raw] = .unmatched }
                    } else { result[raw] = .unknown }
                }
                return result
            }
        }

        public struct List: TelegramEngineDataItem, PostboxViewDataItem {
            public typealias Result = EngineContactList

            private let includePresences: Bool

            public init(includePresences: Bool) {
                self.includePresences = includePresences
            }

            var key: PostboxViewKey {
                return .contacts(accountPeerId: nil, includePresences: self.includePresences)
            }

            func extract(view: PostboxView) -> Result {
                guard let view = view as? ContactPeersView else {
                    preconditionFailure()
                }
                return EngineContactList(peers: view.peers.map(EnginePeer.init), presences: view.peerPresences.mapValues(EnginePeer.Presence.init))
            }
        }
        
        public struct Top: TelegramEngineDataItem, PostboxViewDataItem {
            public typealias Result = Array<EnginePeer.Id>
            
            public init() {
            }
            
            var key: PostboxViewKey {
                return .cachedItem(cachedRecentPeersEntryId())
            }
            
            func extract(view: PostboxView) -> [EnginePeer.Id] {
                if let value = (view as? CachedItemView)?.value?.get(CachedRecentPeers.self) {
                    if value.enabled {
                        return value.ids
                    } else {
                        return []
                    }
                } else {
                    return []
                }
            }
        }
        
        public struct CloseFriends: TelegramEngineDataItem, PostboxViewDataItem {
            public typealias Result = Array<EnginePeer>

            public init() {
            }

            var key: PostboxViewKey {
                return .contacts(accountPeerId: nil, includePresences: false)
            }

            func extract(view: PostboxView) -> Result {
                guard let view = view as? ContactPeersView else {
                    preconditionFailure()
                }
                return view.peers.filter { $0.isCloseFriend }.map(EnginePeer.init)
            }
        }
    }
}

import TelegramCore
import SwiftSignalKit

/// The shelf and Focus Queue may reveal only ordinary eligible peers. Use raw
/// protection flags, regardless of local display/copy-protection overrides.
public func bananaFocusPeerIsEligible(_ peer: EnginePeer) -> Bool {
    guard !peer.isDeleted, peer.id.namespace != Namespaces.Peer.SecretChat else { return false }
    switch peer {
    case let .legacyGroup(group):
        return !group.flags.contains(.copyProtectionEnabled)
    case let .channel(channel):
        return !channel.flags.contains(.copyProtectionEnabled)
    default:
        return true
    }
}

public extension ForkMessageBookmarks {
    /// Bounded recent local state; no message/history queries or preview data leaves the store.
    static func recentLaterPeerIds(accountPeerId: EnginePeer.Id) -> [EnginePeer.Id] {
        var seen = Set<EnginePeer.Id>()
        return self.all(accountPeerId: accountPeerId).prefix(BananaFocusFilter.maxSourceChats).compactMap { bookmark in
            guard bookmark.readingState == .later else { return nil }
            let peerId = EnginePeer.Id(bookmark.peerId)
            guard peerId.namespace != Namespaces.Peer.SecretChat, seen.insert(peerId).inserted else { return nil }
            return peerId
        }
    }

}

/// Actual Telegram cached-user policy used by the bounded local observer.
/// A nil or unexpected cached-data type is unknown, not unrestricted.
public func bananaFocusPrivateUserIsRestricted(_ data: EngineCachedPeerData?) -> Bool {
    let user = data as? CachedUserData
    return BananaSmartShelfPrivacy.privateUserIsRestricted(
        isKnown: user != nil,
        copyProtected: user?.flags.contains(.copyProtectionEnabled) ?? false,
        ownCopyProtected: user?.flags.contains(.myCopyProtectionEnabled) ?? false
    )
}

/// A bounded, local protection decision shared by the shelf and its destinations.
/// Callers supply their existing recent candidate window. Peer identity is
/// rechecked only where a current rendered peer is not already observed.
public func bananaFocusRestrictedPeerIds(engine: TelegramEngine, candidates: Set<EnginePeer.Id>, verifyPeerIds: Set<EnginePeer.Id>) -> Signal<Set<EnginePeer.Id>, NoError> {
    guard !candidates.isEmpty else { return .single([]) }
    let verify = verifyPeerIds.intersection(candidates)
    let raw: Signal<Set<EnginePeer.Id>, NoError>
    if verify.isEmpty {
        raw = .single([])
    } else {
        raw = engine.data.subscribe(EngineDataMap(verify.map(TelegramEngine.EngineData.Item.Peer.Peer.init)))
        |> map { peers in
            return Set(verify.filter { id in
                guard let peer = peers[id] ?? nil else { return true }
                return !bananaFocusPeerIsEligible(peer)
            })
        }
        |> distinctUntilChanged
    }
    // CachedUserData is locally observed, never fetched. Unlike the Boolean
    // CopyProtectionEnabled item, this lets us distinguish unknown from false.
    // Saved Messages is our own local account, not another user's policy.
    let privateUsers = candidates.filter { $0.namespace == Namespaces.Peer.CloudUser && $0 != engine.account.peerId }
    let privateRestrictions: Signal<Set<EnginePeer.Id>, NoError>
    if privateUsers.isEmpty {
        privateRestrictions = .single([])
    } else {
        privateRestrictions = engine.data.subscribe(EngineDataMap(privateUsers.map(TelegramEngine.EngineData.Item.Peer.CachedData.init)))
        |> map { cached in
            return Set(privateUsers.filter { id in
                return bananaFocusPrivateUserIsRestricted(cached[id] ?? nil)
            })
        }
        |> distinctUntilChanged
    }
    return combineLatest(protectedChatPeerIds(engine: engine, candidates: candidates), raw, privateRestrictions)
    |> map { locked, raw, privateRestrictions in locked.union(raw).union(privateRestrictions) }
    |> distinctUntilChanged
}

import TelegramCore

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

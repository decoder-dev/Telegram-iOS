import Foundation

/// Destinations only, never a chat title, preview, unread count or contact identity.
public enum BananaSmartShelfDestination: String, CaseIterable, Equatable {
    case replyLater
    case drafts
    case important
}

public struct BananaSmartShelfChat: Equatable {
    public let peerId: Int64
    public let metadata: BananaFocusMetadata

    public init(peerId: Int64, metadata: BananaFocusMetadata) {
        self.peerId = peerId
        self.metadata = metadata
    }
}

/// Presentation preference for the Important shortcut only. Missing values are off.
/// The account record (not the peer's visible name or an account-wide setting)
/// scopes this local preference. No bookmark, draft, unread or pinned data is changed.
public enum BananaSmartShelfImportant {
    public static let didChangeNotification = Notification.Name("BananaSmartShelfImportantDidChange")

    private static func key(accountId: Int64) -> String {
        return "BananaGram.smartShelf.important." + String(accountId)
    }

    public static func isEnabled(accountId: Int64, defaults: UserDefaults = .standard) -> Bool {
        return defaults.bool(forKey: key(accountId: accountId))
    }

    public static func setEnabled(_ enabled: Bool, accountId: Int64, defaults: UserDefaults = .standard) {
        let key = key(accountId: accountId)
        guard defaults.bool(forKey: key) != enabled else { return }
        defaults.set(enabled, forKey: key)
        NotificationCenter.default.post(name: didChangeNotification, object: NSNumber(value: accountId))
    }
}

/// A small account-scoped projection of already loaded recent chat metadata and
/// the local bookmark list. Unknown protection always fails closed.
public struct BananaSmartShelfInput: Equatable {
    public let accountId: Int64
    public let chats: [BananaSmartShelfChat]
    public let laterPeerIds: [Int64]

    public init(accountId: Int64, chats: [BananaSmartShelfChat], laterPeerIds: [Int64]) {
        self.accountId = accountId
        self.chats = Array(chats.prefix(BananaFocusFilter.maxSourceChats))
        self.laterPeerIds = Array(laterPeerIds.prefix(BananaFocusFilter.maxSourceChats))
    }

    public func destinations(accountId: Int64, protectedPeerIds: Set<Int64>?, eligibleLaterPeerIds: Set<Int64>, showsImportant: Bool = false) -> [BananaSmartShelfDestination] {
        guard self.accountId == accountId, let protectedPeerIds else { return [] }
        let available = self.chats.filter { !protectedPeerIds.contains($0.peerId) }
        var result: [BananaSmartShelfDestination] = []
        if self.laterPeerIds.contains(where: { eligibleLaterPeerIds.contains($0) && !protectedPeerIds.contains($0) }) {
            result.append(.replyLater)
        }
        if available.contains(where: { BananaFocusFilter.drafts.matches($0.metadata) }) {
            result.append(.drafts)
        }
        if showsImportant, available.contains(where: { BananaFocusFilter.important.matches($0.metadata) }) {
            result.append(.important)
        }
        return result
    }
}

/// Native layout uses actual scaled text measurements, not guessed character
/// widths. A shelf that does not fit reflows vertically rather than shrinking
/// its type or requiring a horizontal gesture.
public enum BananaSmartShelfPrivacy {
    /// Missing private-user cache is not an affirmative permission to surface a chat.
    public static func privateUserIsRestricted(isKnown: Bool, copyProtected: Bool, ownCopyProtected: Bool) -> Bool {
        return !isKnown || copyProtected || ownCopyProtected
    }
}

public enum BananaSmartShelfLayout {
    /// The presentation font may already follow Dynamic Type. Never scale it twice.
    public static func fontPointSize(appResolvedSize: Double, preferredSubheadlineSize: Double) -> Double {
        return max(15.0, max(appResolvedSize - 2.0, preferredSubheadlineSize))
    }

    public static func fitsInline(width: Double, titleWidths: [Double]) -> Bool {
        guard width.isFinite, !titleWidths.isEmpty, titleWidths.count <= BananaSmartShelfDestination.allCases.count else { return false }
        let cellWidth = width / Double(titleWidths.count)
        return cellWidth >= 44.0 && titleWidths.allSatisfy { $0.isFinite && $0 >= 0.0 && $0 + 20.0 <= cellWidth }
    }
}

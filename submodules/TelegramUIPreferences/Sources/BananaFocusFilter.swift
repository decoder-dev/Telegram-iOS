import Foundation

public struct BananaFocusMetadata: Equatable {
    public let unread: Bool
    public let mentions: Bool
    public let draft: Bool
    public let muted: Bool
    public let protected: Bool

    public init(unread: Bool, mentions: Bool, draft: Bool, muted: Bool, protected: Bool) {
        self.unread = unread
        self.mentions = mentions
        self.draft = draft
        self.muted = muted
        self.protected = protected
    }
}

public enum BananaFocusFilter: String, CaseIterable, Equatable {
    case important, unread, mentions, drafts
    public static let maxSourceChats = 100
    public static let maxVisibleChats = 50

    public func matches(_ metadata: BananaFocusMetadata) -> Bool {
        guard !metadata.protected else { return false }
        switch self {
        case .important: return (metadata.unread && !metadata.muted) || metadata.mentions || metadata.draft
        case .unread: return metadata.unread
        case .mentions: return metadata.mentions
        case .drafts: return metadata.draft
        }
    }
}

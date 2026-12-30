import Foundation
import TelegramCore
import Postbox

/// Fork (Regram): last opened chats, per account. Stored in UserDefaults like `ForkLastChatListFilter`; this is a
/// local convenience list, not a chat backup.
public enum ForkRecentChats {
    public static let limit = 50

    private static func key(accountPeerId: EnginePeer.Id) -> String {
        return "ForkExtras.recentChats.\(accountPeerId.toInt64())"
    }

    /// Newest first. Entries are "peerId" or "peerId:threadId".
    public static func items(accountPeerId: EnginePeer.Id) -> [(peerId: EnginePeer.Id, threadId: Int64?)] {
        let raw = UserDefaults.standard.stringArray(forKey: key(accountPeerId: accountPeerId)) ?? []
        var result: [(peerId: EnginePeer.Id, threadId: Int64?)] = []
        for entry in raw {
            let parts = entry.split(separator: ":", omittingEmptySubsequences: false)
            guard let first = parts.first, let peerValue = Int64(first) else {
                continue
            }
            var threadId: Int64?
            if parts.count > 1 {
                threadId = Int64(parts[1])
            }
            result.append((EnginePeer.Id(peerValue), threadId))
        }
        return result
    }

    public static func record(accountPeerId: EnginePeer.Id, peerId: EnginePeer.Id, threadId: Int64?) {
        let entry: String
        if let threadId {
            entry = "\(peerId.toInt64()):\(threadId)"
        } else {
            entry = "\(peerId.toInt64())"
        }
        let accountKey = key(accountPeerId: accountPeerId)
        var raw = UserDefaults.standard.stringArray(forKey: accountKey) ?? []
        if raw.first == entry {
            return
        }
        raw.removeAll(where: { $0 == entry })
        raw.insert(entry, at: 0)
        if raw.count > limit {
            raw = Array(raw.prefix(limit))
        }
        UserDefaults.standard.set(raw, forKey: accountKey)
    }

    public static func clear(accountPeerId: EnginePeer.Id) {
        UserDefaults.standard.removeObject(forKey: key(accountPeerId: accountPeerId))
    }
}

/// Fork (Regram): a local-only name for a group or channel. Peer ids are unique across accounts, so the table is global.
/// `isEnabled` mirrors the Extras switch; with it off, titles are exactly the server ones.
public enum ForkLocalGroupAlias {
    private static let defaultsKey = "ForkExtras.localGroupAliases"
    private static let lock = NSLock()
    private static var enabled = false
    private static var cache: [Int64: String]?

    public static var isEnabled: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return enabled
        }
        set {
            lock.lock()
            enabled = newValue
            lock.unlock()
        }
    }

    private static func loadedCache() -> [Int64: String] {
        if let cache {
            return cache
        }
        var loaded: [Int64: String] = [:]
        if let stored = UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: String] {
            for (key, value) in stored {
                if let id = Int64(key) {
                    loaded[id] = value
                }
            }
        }
        cache = loaded
        return loaded
    }

    /// The alias to show instead of the server title, or nil.
    public static func alias(for peerId: EnginePeer.Id) -> String? {
        lock.lock()
        defer { lock.unlock() }
        if !enabled {
            return nil
        }
        return loadedCache()[peerId.toInt64()]
    }

    /// The stored alias regardless of the switch (for the editor).
    public static func storedAlias(for peerId: EnginePeer.Id) -> String? {
        lock.lock()
        defer { lock.unlock() }
        return loadedCache()[peerId.toInt64()]
    }

    /// An empty (after trimming) alias removes the entry and restores the server title.
    public static func setAlias(_ alias: String?, for peerId: EnginePeer.Id) {
        lock.lock()
        defer { lock.unlock() }
        var table = loadedCache()
        let trimmed = alias?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if trimmed.isEmpty {
            table.removeValue(forKey: peerId.toInt64())
        } else {
            table[peerId.toInt64()] = trimmed
        }
        cache = table
        var stored: [String: String] = [:]
        for (key, value) in table {
            stored[String(key)] = value
        }
        UserDefaults.standard.set(stored, forKey: defaultsKey)
    }
}

/// Fork (Regram): a bookmarked message with free-form tags, kept on this device per account. It stores the message
/// position and a text snippet only; a deleted message is not recoverable from it.
public struct ForkMessageBookmark: Codable, Equatable {
    public enum ReadingState: String, Codable {
        case later
        case done
    }

    public var readingState: ReadingState?
    public var peerId: Int64
    public var threadId: Int64?
    public var messageNamespace: Int32
    public var messageId: Int32
    public var chatTitle: String
    public var snippet: String
    public var tags: [String]
    public var messageDate: Int32
    public var createdAt: Int32

    public init(peerId: Int64, threadId: Int64?, messageNamespace: Int32, messageId: Int32, chatTitle: String, snippet: String, tags: [String], messageDate: Int32, createdAt: Int32) {
        self.peerId = peerId
        self.threadId = threadId
        self.messageNamespace = messageNamespace
        self.messageId = messageId
        self.chatTitle = chatTitle
        self.snippet = snippet
        self.tags = tags
        self.messageDate = messageDate
        self.createdAt = createdAt
    }

    public var identity: String {
        return "\(self.peerId):\(self.messageNamespace):\(self.messageId)"
    }

    /// Independent facets are combined, like search tokens; one facet never replaces another.
    /// Only call this on bookmarks which have already passed the protected-chat filter.
    public func matches(query: String, tag: String?, readingState: ReadingState?) -> Bool {
        if let tag, !self.tags.contains(tag) { return false }
        if let readingState, self.readingState != readingState { return false }
        let words = query.split(whereSeparator: { $0.isWhitespace })
        let haystack = ([self.chatTitle, self.snippet] + self.tags).joined(separator: " ")
        return words.allSatisfy { haystack.localizedCaseInsensitiveContains(String($0)) }
    }
}

/// Marking a message for a later reply is a single state transition. Existing
/// tags, identity and creation date are retained; no draft or send is performed.
public func bananaBookmarkMarkForLater(_ items: [ForkMessageBookmark], bookmark: ForkMessageBookmark) -> [ForkMessageBookmark] {
    var updated = items
    if let index = updated.firstIndex(where: { $0.identity == bookmark.identity }) {
        updated[index].readingState = .later
    } else {
        var marked = bookmark
        marked.readingState = .later
        updated.insert(marked, at: 0)
    }
    return updated
}

public enum ForkMessageBookmarks {
    /// Explicit, account-scoped writes only. The visible shelf observes this
    /// instead of polling UserDefaults or reading every bookmark on a timer.
    public static let didChangeNotification = Notification.Name("BananaGram.messageBookmarks.didChange")

    private static func notifyChange(accountPeerId: EnginePeer.Id) {
        NotificationCenter.default.post(name: didChangeNotification, object: NSNumber(value: accountPeerId.toInt64()))
    }

    private static let store = BananaAccountListStore<ForkMessageBookmark>(keyPrefix: "ForkExtras.messageBookmarks")

    /// Newest bookmark first.
    public static func all(accountPeerId: EnginePeer.Id) -> [ForkMessageBookmark] {
        return self.store.items(accountPeerId: accountPeerId)
    }

    public static func find(accountPeerId: EnginePeer.Id, peerId: Int64, messageNamespace: Int32, messageId: Int32) -> ForkMessageBookmark? {
        return self.all(accountPeerId: accountPeerId).first(where: { $0.peerId == peerId && $0.messageNamespace == messageNamespace && $0.messageId == messageId })
    }

    /// Adds, or replaces the tags and snippet of, the bookmark for the same message.
    public static func upsert(accountPeerId: EnginePeer.Id, _ bookmark: ForkMessageBookmark) {
        self.store.update(accountPeerId: accountPeerId) { items in
            var bookmark = bookmark
            bookmark.readingState = items.first(where: { $0.identity == bookmark.identity })?.readingState
            items.removeAll(where: { $0.identity == bookmark.identity })
            items.insert(bookmark, at: 0)
        }
        self.notifyChange(accountPeerId: accountPeerId)
    }

    /// One write against this account's existing bookmark list.
    public static func markForLater(accountPeerId: EnginePeer.Id, _ bookmark: ForkMessageBookmark) {
        self.store.update(accountPeerId: accountPeerId) { items in
            items = bananaBookmarkMarkForLater(items, bookmark: bookmark)
        }
        self.notifyChange(accountPeerId: accountPeerId)
    }

    // Update in place so a stale menu cannot recreate a deleted bookmark or overwrite edits.
    public static func setReadingState(accountPeerId: EnginePeer.Id, identity: String, state: ForkMessageBookmark.ReadingState?) {
        self.store.update(accountPeerId: accountPeerId) { items in
            guard let index = items.firstIndex(where: { $0.identity == identity }) else { return }
            items[index].readingState = state
        }
        if state != .later {
            BananaBookmarkReminders.cancelBookmark(accountPeerId: accountPeerId.toInt64(), identity: identity)
        }
        self.notifyChange(accountPeerId: accountPeerId)
    }

    public static func remove(accountPeerId: EnginePeer.Id, identity: String) {
        self.store.update(accountPeerId: accountPeerId) { items in
            items.removeAll(where: { $0.identity == identity })
        }
        BananaBookmarkReminders.cancelBookmark(accountPeerId: accountPeerId.toInt64(), identity: identity)
        self.notifyChange(accountPeerId: accountPeerId)
    }

    /// Splits "a, b；c" style input into trimmed, unique, non-empty tags.
    public static func parseTags(_ text: String) -> [String] {
        let separators = CharacterSet(charactersIn: ",;，；\n")
        var result: [String] = []
        for part in text.components(separatedBy: separators) {
            let tag = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if !tag.isEmpty && !result.contains(tag) {
                result.append(tag)
            }
        }
        return result
    }
}

/// Preferred slot after Gallery, scoped to the current account. The caller supplies
/// only buttons allowed by the conversation's permissions and editing mode.
public enum BananaAttachmentPreference {
    public static func key(accountId: Int64) -> String {
        return "BananaGram.preferredAttachment." + String(accountId)
    }

    public static func prioritize<T>(_ buttons: inout [T], preferred: String?, key: (T) -> String) {
        guard let preferred, !preferred.isEmpty, let first = buttons.first, key(first) == "gallery",
              let index = buttons.firstIndex(where: { key($0) == preferred }), index > 1 else { return }
        let item = buttons.remove(at: index)
        buttons.insert(item, at: 1)
    }
}

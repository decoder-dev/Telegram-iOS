import Foundation

public struct BananaQuickReply: Codable, Equatable {
    public let id: UUID
    public let text: String
    public init(id: UUID, text: String) {
        self.id = id
        self.text = text
    }
}

/// Local, explicitly created, bounded templates. No access to chat histories, no network
/// and no idle work. The account record ID, not a contact's identifier, scopes each list.
public enum BananaQuickReplyStore {
    public static let maxCount = 24
    public static let maxCharacters = 512

    private static func key(accountId: Int64) -> String {
        return "BananaGram.quickReplies." + String(accountId)
    }

    public static func templates(accountId: Int64, defaults: UserDefaults = .standard) -> [BananaQuickReply] {
        guard let data = defaults.data(forKey: key(accountId: accountId)), data.count <= 128 * 1024,
              let values = try? JSONDecoder().decode([BananaQuickReply].self, from: data) else { return [] }
        var ids = Set<UUID>()
        return values.prefix(maxCount).filter { ids.insert($0.id).inserted && normalized($0.text) != nil }
    }

    private static func normalized(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxCharacters, trimmed.utf8.count <= 4096 else { return nil }
        return trimmed
    }

    @discardableResult
    public static func add(text: String, accountId: Int64, defaults: UserDefaults = .standard) -> BananaQuickReply? {
        guard let text = normalized(text) else { return nil }
        var values = templates(accountId: accountId, defaults: defaults)
        if let existing = values.first(where: { $0.text == text }) { return existing }
        guard values.count < maxCount else { return nil }
        let reply = BananaQuickReply(id: UUID(), text: text)
        values.append(reply)
        guard let data = try? JSONEncoder().encode(values) else { return nil }
        defaults.set(data, forKey: key(accountId: accountId))
        return reply
    }

    public static func remove(id: UUID, accountId: Int64, defaults: UserDefaults = .standard) {
        var values = templates(accountId: accountId, defaults: defaults)
        guard let index = values.firstIndex(where: { $0.id == id }) else { return }
        values.remove(at: index)
        if let data = try? JSONEncoder().encode(values) { defaults.set(data, forKey: key(accountId: accountId)) }
    }

    /// Bounded visual row with a stable ordinal and tail context; full contents
    /// are always available to VoiceOver and in the confirmation sheet.
    public static func requiresPreview(_ text: String) -> Bool {
        return text.count > 80 || text.rangeOfCharacter(from: .newlines) != nil || text.contains("\t")
    }

    public static func previewTitle(text: String, index: Int) -> String {
        let singleLine = text.components(separatedBy: .newlines).joined(separator: " ↵ ").replacingOccurrences(of: "\t", with: " ⇥ ")
        let body = singleLine.count > 80 ? String(singleLine.prefix(55)) + "…" + String(singleLine.suffix(20)) : singleLine
        return "\(index + 1). " + body
    }

    public static func fullAccessibilityTitle(text: String, index: Int) -> String {
        return "\(index + 1). " + text
    }

    /// Appending never replaces an existing draft or its formatting. Its UI caller is
    /// responsible for checking that the active draft has not changed while its menu was open.
    public static func insertionSuffix(draft: String, template: String) -> String? {
        guard let template = normalized(template), draft.utf16.count <= 4096, draft.utf8.count <= 16_384 else { return nil }
        let suffix = draft.isEmpty || draft.last?.isWhitespace == true ? template : "\n" + template
        guard draft.utf16.count + suffix.utf16.count <= 4096, draft.utf8.count + suffix.utf8.count <= 16_384 else { return nil }
        return suffix
    }
}

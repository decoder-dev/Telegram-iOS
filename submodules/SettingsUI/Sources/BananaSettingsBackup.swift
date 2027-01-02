import Foundation
import TelegramUIPreferences

/// Extras settings to a JSON file and back (Regram, Nekogram, exteraGram). The file holds a small header and the
/// settings as ForkExtrasSettings encodes them, so a file from an older or newer build still imports: keys this
/// build doesn't know are ignored, missing ones keep their current value.
enum BananaSettingsBackup {
    static let appName = "BananaGram"

    /// Never written to the file and never taken from one:
    /// - localVerificationBadges (stored as the "Ids"/"Values" pair): keyed by the account's local record id, which
    ///   means nothing on another device;
    /// - the duress passcode's action and its account ids: also local record ids, and a file must never be able to
    ///   arm "Erase All Data" without the confirmation the Duress Passcode page asks for;
    /// - enhancedPowerSaving and its snapshot: they describe this device's saved animation settings;
    /// - sessionKeychainBackup: an old switch that was about this device's Keychain;
    /// - disableCustomBackgrounds: a legacy encoding alias; only localChatAppearanceV1 represents the explicit choice;
    /// - anything named like an API key, token or password (the translators' keys, say): those are the user's secrets.
    /// Passcodes and hidden accounts are not Extras settings at all, so they are never in the file.
    private static let excludedKeys: Set<String> = [
        "localVerificationBadges",
        "localVerificationBadgesIds",
        "localVerificationBadgesValues",
        "duressPasscodeAction",
        "duressLogOutAccountIds",
        "enhancedPowerSaving",
        "enhancedPowerSavingSnapshot",
        "sessionKeychainBackup",
        "disableCustomBackgrounds",
    ]

    static func isExcluded(_ key: String) -> Bool {
        if excludedKeys.contains(key) {
            return true
        }
        let lowercased = key.lowercased()
        return lowercased.contains("apikey") || lowercased.contains("token") || lowercased.contains("password")
    }

    /// Switches that protect the user: the Security page, the lock, link confirmations, screenshot protection, streamer
    /// mode, Ghost Mode and using only the user's local appearance. A file from someone else can quietly turn them off among a hundred other changes, so an
    /// import that changes any of them says so and offers to leave them as they are.
    private static let protectiveKeys: Set<String> = [
        "instantPasscodeLock",
        "panicShakeLock",
        "confirmTelegramLinks",
        "confirmShareLinks",
        "confirmChatPreviewEntry",
        "allowSecretScreenshots",
        "allowProtectedScreenshots",
        "streamerMode",
        "localChatAppearanceV1",
    ]

    static func isProtective(_ key: String) -> Bool {
        return protectiveKeys.contains(key) || key.hasPrefix("security") || key.hasPrefix("ghost")
    }

    private static func jsonObject(_ settings: ForkExtrasSettings) -> [String: Any]? {
        guard let data = try? JSONEncoder().encode(settings) else {
            return nil
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func settings(from object: [String: Any]) -> ForkExtrasSettings? {
        guard let data = try? JSONSerialization.data(withJSONObject: object) else {
            return nil
        }
        return try? JSONDecoder().decode(ForkExtrasSettings.self, from: data)
    }

    static func exportData(_ settings: ForkExtrasSettings) -> Data? {
        guard var object = jsonObject(settings) else {
            return nil
        }
        for key in object.keys where isExcluded(key) {
            object.removeValue(forKey: key)
        }
        let file: [String: Any] = [
            "app": appName,
            "version": Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "",
            "build": Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "",
            "exportedAt": ISO8601DateFormatter().string(from: Date()),
            "settings": object
        ]
        return try? JSONSerialization.data(withJSONObject: file, options: [.prettyPrinted, .sortedKeys])
    }

    /// The settings part of a BananaGram settings file, without the keys that are never imported; nil if it isn't one.
    static func importedValues(from data: Data) -> [String: Any]? {
        guard let file = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], file["app"] as? String == appName, let values = file["settings"] as? [String: Any] else {
            return nil
        }
        return values.filter { !isExcluded($0.key) }
    }

    /// `current` with the imported values laid over it. A value of the wrong type (a hand-edited file) is skipped
    /// rather than failing the whole import.
    /// `includingProtective: false` keeps every `isProtective` setting at its current value.
    static func apply(_ values: [String: Any], to current: ForkExtrasSettings, includingProtective: Bool = true) -> ForkExtrasSettings {
        guard var object = jsonObject(current) else {
            return current
        }
        let known = Set(object.keys)
        let accepted = values.filter { key, _ in
            known.contains(key) && !isExcluded(key) && (includingProtective || !isProtective(key))
        }
        // Normal backups contain hundreds of keys. Decode them together first, rather than serializing
        // and decoding the entire preferences record again for each valid value. Hand-edited files
        // still use the tolerant per-key path so one malformed setting cannot drop the rest.
        var merged = object
        for (key, value) in accepted {
            merged[key] = value
        }
        if let updated = settings(from: merged) {
            return updated
        }
        for (key, value) in accepted {
            var candidate = object
            candidate[key] = value
            if settings(from: candidate) != nil {
                object = candidate
            }
        }
        return settings(from: object) ?? current
    }

    /// An explicit "Import all" authorizes only the protective changes counted in this preview.
    /// Do not undo a newly enabled protection while the confirmation alert is on screen.
    static func valuesForConfirmedPreview(_ values: [String: Any], from current: ForkExtrasSettings, to preview: ForkExtrasSettings) -> [String: Any] {
        let shown = Set(changedKeys(from: current, to: preview).filter(isProtective))
        return values.filter { !isProtective($0.key) || shown.contains($0.key) }
    }

    /// How many settings differ, as stored, between two values.
    static func changeCount(from current: ForkExtrasSettings, to updated: ForkExtrasSettings) -> Int {
        return changedKeys(from: current, to: updated).count
    }

    /// How many of the changed settings are protective ones.
    static func protectiveChangeCount(from current: ForkExtrasSettings, to updated: ForkExtrasSettings) -> Int {
        return changedKeys(from: current, to: updated).filter(isProtective).count
    }

    private static func changedKeys(from current: ForkExtrasSettings, to updated: ForkExtrasSettings) -> [String] {
        guard let lhs = jsonObject(current), let rhs = jsonObject(updated) else {
            return []
        }
        return Set(lhs.keys).union(rhs.keys).filter { key in
            return !isExcluded(key) && (lhs[key] as? NSObject) != (rhs[key] as? NSObject)
        }
    }
}

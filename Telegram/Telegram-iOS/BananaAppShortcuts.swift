import Foundation
import AppIntents
import TelegramUI

@available(iOS 16.0, *)
private enum BananaShortcutError: LocalizedError {
    case appUnavailable
    var errorDescription: String? { "Open BananaGram and try the shortcut again." }
}

@available(iOS 16.0, *)
struct BananaOpenBookmarksIntent: AppIntent {
    static var title: LocalizedStringResource = "Open Bookmarks"
    static var description = IntentDescription("Open bookmarks in BananaGram after unlocking the app.")
    static var openAppWhenRun: Bool = true
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @MainActor
    func perform() async throws -> some IntentResult {
        guard openBananaAppShortcut(.bookmarks) else { throw BananaShortcutError.appUnavailable }
        return .result()
    }
}

@available(iOS 16.0, *)
struct BananaNewDraftIntent: AppIntent {
    static var title: LocalizedStringResource = "New Draft"
    static var description = IntentDescription("Open the new message composer. No message is sent.")
    static var openAppWhenRun: Bool = true
    static var authenticationPolicy: IntentAuthenticationPolicy = .requiresLocalDeviceAuthentication

    @MainActor
    func perform() async throws -> some IntentResult {
        guard openBananaAppShortcut(.newDraft) else { throw BananaShortcutError.appUnavailable }
        return .result()
    }
}

@available(iOS 16.0, *)
struct BananaAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: BananaOpenBookmarksIntent(), phrases: [
            "Open bookmarks in \(.applicationName)",
            "Show \(.applicationName) bookmarks"
        ], shortTitle: "Open Bookmarks", systemImageName: "bookmark")
        AppShortcut(intent: BananaNewDraftIntent(), phrases: [
            "Create a draft in \(.applicationName)",
            "New \(.applicationName) draft"
        ], shortTitle: "New Draft", systemImageName: "square.and.pencil")
    }
}

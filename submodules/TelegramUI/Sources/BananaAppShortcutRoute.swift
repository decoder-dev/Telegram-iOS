import UIKit

/// Only generic foreground destinations. Never accepts a peer, message, account ID,
/// draft text or send action as input from Siri, Shortcuts or the Action button.
public enum BananaAppShortcutDestination: String {
    case bookmarks
    case newDraft
    // Internal notification destination; no AppIntent publishes it.
    case focusQueue
}

/// Called by the main app's authenticated, foreground AppIntents target.
@MainActor
public func openBananaAppShortcut(_ destination: BananaAppShortcutDestination) -> Bool {
    guard let delegate = UIApplication.shared.delegate as? AppDelegate else { return false }
    delegate.enqueueBananaAppShortcut(destination)
    return true
}

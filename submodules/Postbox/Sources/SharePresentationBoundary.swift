import Foundation
import PostboxShareNotify

/// No account, chat, lock state or credential is encoded in the wake-up. It can ONLY revoke
/// a presentation; an externally posted/duplicated event can never authorize one. Also check
/// synchronously before each operation; the main-queue callback may still be pending.
public enum PostboxSharePresentationBoundary {
    private static let notification = "app.bananagram.share.privacy-changed.v1"

    private static let rootLock = NSLock()
    private static var metadataRoots = Set<URL>()
    private static func epochFile(_ root: URL) -> URL { return root.appendingPathComponent(".share-story-generation") }

    /// AccountManager calls this at construction in every process capable of changing
    /// account/lock/archive policy. No username, peer, credential or content is recorded.
    public static func registerStoryMetadataRoot(_ path: String) {
        let root = URL(fileURLWithPath: path).standardizedFileURL
        guard root.lastPathComponent == "accounts-metadata" else { return }
        rootLock.lock(); metadataRoots.insert(root); rootLock.unlock()
    }

    public static func storyGeneration(metadataPath: String, create: Bool = false) -> UUID? {
        let root = URL(fileURLWithPath: metadataPath).standardizedFileURL
        rootLock.lock(); let registered = metadataRoots.contains(root); rootLock.unlock()
        guard registered else { return nil }
        let file = epochFile(root)
        func existing() -> UUID? {
            guard let attributes = try? file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
                  attributes.isRegularFile == true, attributes.isSymbolicLink != true, attributes.fileSize == 36,
                  let data = try? Data(contentsOf: file), let text = String(data: data, encoding: .utf8) else { return nil }
            return UUID(uuidString: text)
        }
        if let current = existing() { return current }
        guard create else { return nil }
        let nonce = UUID()
        let temp = root.appendingPathComponent(".share-epoch-tmp-" + nonce.uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        do {
            try Data(nonce.uuidString.utf8).write(to: temp, options: .withoutOverwriting)
            // link is atomic CREATE IF ABSENT: never overwrite a newer process's generation.
            try FileManager.default.linkItem(at: temp, to: file)
        } catch { /* A simultaneous creator can have published theirs; malformed files deny. */ }
        return existing()
    }

    public static func invalidate() {
        // Revoke old live producers before deleting their generation. A newly opened
        // observer in this gap is fenced again after the deletion.
        PBShareNotifyPost(notification)
        rootLock.lock(); let roots = metadataRoots; rootLock.unlock()
        for root in roots {
            let file = epochFile(root)
            // No disk write before anyone has used Story handoff on this installation.
            if FileManager.default.fileExists(atPath: file.path) {
                do { try Data(UUID().uuidString.utf8).write(to: file, options: .atomic) }
                catch { try? FileManager.default.removeItem(at: file) }
            }
        }
        PBShareNotifyPost(notification)
    }

    public final class Observation {
        private let lock = NSLock()
        private var checkToken: Int32 = -1
        private var callbackToken: Int32 = -1
        private var invalid = false

        public init?(onInvalidation: @escaping () -> Void) {
            guard PBShareNotifyRegisterCheck(notification, &checkToken) else { return nil }
            var first: Int32 = 0
            guard PBShareNotifyCheck(checkToken, &first) else {
                cancelRegistrations()
                return nil
            }
            guard PBShareNotifyRegisterMainQueue(notification, &callbackToken, { [weak self] in
                guard let self else { return }
                self.lock.lock()
                self.invalid = true
                self.lock.unlock()
                onInvalidation()
            }) else {
                cancelRegistrations()
                return nil
            }
        }

        public func revokeLocally() {
            lock.lock()
            invalid = true
            lock.unlock()
        }

        public var isCurrent: Bool {
            lock.lock()
            defer { lock.unlock() }
            guard !invalid else { return false }
            var changed: Int32 = 0
            if !PBShareNotifyCheck(checkToken, &changed) || changed != 0 { invalid = true }
            return !invalid
        }

        private func cancelRegistrations() {
            if checkToken != -1 { PBShareNotifyCancel(checkToken); checkToken = -1 }
            if callbackToken != -1 { PBShareNotifyCancel(callbackToken); callbackToken = -1 }
        }

        deinit {
            cancelRegistrations()
        }
    }
}

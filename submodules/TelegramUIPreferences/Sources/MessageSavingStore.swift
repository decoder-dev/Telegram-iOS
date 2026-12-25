import Foundation
import UIKit
import TelegramCore
import Postbox
import SwiftSignalKit

/// File-backed store for AyuGram-style deleted / edited message text snapshots.
public enum MessageSavingStore {
    private static let queue = DispatchQueue(label: "ph.teleg.Telegrapf.MessageSavingStore")
    private static let lock = NSLock()
    private static var memory: [MessageSavingRecord] = []
    private static var loaded = false
    private static var loadFailed = false

    /// hasDeleted / hasEdits are called while building context menus, where a linear scan over
    /// up to 5000 records ran on the main thread for every menu open. These indexes make the
    /// existence checks a dictionary lookup instead.
    struct DeletedIndexKey: Hashable {
        let accountPeerId: Int64
        let peerId: Int64
    }

    struct EditIndexKey: Hashable {
        let accountPeerId: Int64
        let peerId: Int64
        let namespace: Int32
        let messageId: Int32
    }

    private static var deletedIndex: [DeletedIndexKey: Int] = [:]
    private static var editIndex: [EditIndexKey: Int] = [:]

    private static func indexKeys(for record: MessageSavingRecord) -> (DeletedIndexKey?, EditIndexKey?) {
        switch record.kind {
        case .deleted:
            return (DeletedIndexKey(accountPeerId: record.accountPeerId, peerId: record.peerId), nil)
        case .edited:
            return (nil, EditIndexKey(accountPeerId: record.accountPeerId, peerId: record.peerId, namespace: record.namespace, messageId: record.messageId))
        }
    }

    private static func indexAddLocked(_ record: MessageSavingRecord) {
        let (deletedKey, editKey) = indexKeys(for: record)
        if let deletedKey {
            deletedIndex[deletedKey, default: 0] += 1
        }
        if let editKey {
            editIndex[editKey, default: 0] += 1
        }
    }

    private static func indexRemoveLocked(_ record: MessageSavingRecord) {
        let (deletedKey, editKey) = indexKeys(for: record)
        if let deletedKey, let count = deletedIndex[deletedKey] {
            if count <= 1 {
                deletedIndex.removeValue(forKey: deletedKey)
            } else {
                deletedIndex[deletedKey] = count - 1
            }
        }
        if let editKey, let count = editIndex[editKey] {
            if count <= 1 {
                editIndex.removeValue(forKey: editKey)
            } else {
                editIndex[editKey] = count - 1
            }
        }
    }

    /// Versions retained per edited message.
    ///
    /// Without a per-message limit, one chatty message — a bot rewriting a counter, a live score,
    /// a progress line — accumulates a version per edit and pushes everything else out through the
    /// shared 5000-record cap, silently destroying other peers' saved deleted messages, which is
    /// the thing this feature exists to keep. 32 is well past what anyone reads and small enough
    /// that a runaway editor cannot dominate the store.
    private static let editHistoryLimitPerMessage = 32

    private static func editKey(for record: MessageSavingRecord) -> EditIndexKey {
        return EditIndexKey(
            accountPeerId: record.accountPeerId,
            peerId: record.peerId,
            namespace: record.namespace,
            messageId: record.messageId
        )
    }

    private static func isEdit(_ candidate: MessageSavingRecord, of key: EditIndexKey) -> Bool {
        return candidate.kind == .edited
            && candidate.accountPeerId == key.accountPeerId
            && candidate.peerId == key.peerId
            && candidate.messageId == key.messageId
            && candidate.namespace == key.namespace
    }

    private static func isDuplicateOfLatestEditLocked(_ record: MessageSavingRecord) -> Bool {
        let key = editKey(for: record)
        // The index answers "are there any versions at all" in O(1), so the first edit of a
        // message — the common case — never pays for the scan below.
        guard editIndex[key] != nil else {
            return false
        }
        guard let latest = memory.last(where: { isEdit($0, of: key) }) else {
            return false
        }
        return latest.text == record.text
    }

    /// Drop the oldest versions of one message once it exceeds the limit. `memory` is in insertion
    /// order, so scanning from the front removes oldest first.
    private static func enforceEditHistoryLimitLocked(for record: MessageSavingRecord) {
        let key = editKey(for: record)
        guard let count = editIndex[key], count > editHistoryLimitPerMessage else {
            return
        }
        var remaining = count - editHistoryLimitPerMessage
        var index = 0
        while index < memory.count && remaining > 0 {
            if isEdit(memory[index], of: key) {
                indexRemoveLocked(memory[index])
                memory.remove(at: index)
                remaining -= 1
                // Deliberately not advancing: the remaining elements shifted down by one.
                continue
            }
            index += 1
        }
    }

    private static func rebuildIndexesLocked() {
        deletedIndex.removeAll(keepingCapacity: true)
        editIndex.removeAll(keepingCapacity: true)
        for record in memory {
            indexAddLocked(record)
        }
    }

    /// Overridden by tests so they neither read nor overwrite the real store. Nil in the app.
    private static var overrideDirectory: URL?

    private static var fileURL: URL {
        let dir: URL
        if let overrideDirectory = self.overrideDirectory {
            dir = overrideDirectory
        } else {
            let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
                ?? FileManager.default.temporaryDirectory
            dir = base.appendingPathComponent("MessageSaving", isDirectory: true)
        }
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: dir.path)
        // Deleted and edited message text stays out of iCloud/computer backups.
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var excludedDirectory = dir
        try? excludedDirectory.setResourceValues(values)
        return dir.appendingPathComponent("records.json")
    }

    /// Point the store at `directory` and drop all in-memory state, so each test starts clean.
    /// `loaded` is cleared rather than set, so the next access reads whatever is in `directory` —
    /// a fresh directory yields an empty store, and pointing two runs at the same directory
    /// exercises the load path.
    ///
    /// Test-only: the app never calls this, and calling it at runtime would discard unsaved
    /// records.
    public static func resetForTesting(directory: URL) {
        lock.lock()
        self.overrideDirectory = directory
        self.memory = []
        self.deletedIndex.removeAll()
        self.editIndex.removeAll()
        self.storeGeneration = 0
        self.pendingPersist = false
        self.loaded = false
        self.loadFailed = false
        lock.unlock()
        writeLock.lock()
        self.lastWrittenGeneration = 0
        writeLock.unlock()
    }

    /// Number of retained versions of one message, for tests asserting the per-message cap.
    public static func editCountForTesting(accountPeerId: Int64, peerId: Int64, messageId: Int32, namespace: Int32) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return editIndex[EditIndexKey(accountPeerId: accountPeerId, peerId: peerId, namespace: namespace, messageId: messageId)] ?? 0
    }

    /// Total retained records, for tests asserting eviction.
    public static var recordCountForTesting: Int {
        lock.lock()
        defer { lock.unlock() }
        return memory.count
    }

    private static func loadIfNeeded() {
        lock.lock()
        defer { lock.unlock() }
        guard !loaded else { return }
        loaded = true
        loadFailed = false
        if !FileManager.default.fileExists(atPath: fileURL.path) {
            memory = []
        } else {
            do {
                // Records are decoded one by one: a single entry this build can't read (a field
                // added later, a truncated value) used to fail the whole file, and with
                // `loadFailed` set every later deletion and edit stayed in memory only and was lost
                // when the app was killed. Only a file that isn't a JSON array at all still fails.
                let entries = try JSONDecoder().decode([LenientRecord].self, from: Data(contentsOf: fileURL))
                memory = entries.compactMap { $0.record }
            } catch {
                loadFailed = true
                memory = []
            }
        }
        rebuildIndexesLocked()
    }

    private struct LenientRecord: Decodable {
        let record: MessageSavingRecord?

        init(from decoder: Decoder) throws {
            self.record = try? MessageSavingRecord(from: decoder)
        }
    }

    /// Unreferenced copies younger than this are kept: they exist so that a secret, view-once or
    /// timed message deleted later still has its media, and those timers run for days.
    private static let unreferencedAttachmentLifetime: TimeInterval = 14 * 24 * 60 * 60
    private static var attachmentCleanupScheduled = false

    /// Removes saved attachments that no record points at once they are old enough.
    ///
    /// Media is copied into Saved Attachments before anyone knows whether the message will be
    /// deleted: every played voice note, every opened secret or one-time media, every message the
    /// other side consumed. Copies for messages that were never deleted were referenced by nothing
    /// and never removed, and records dropped by the 5000-record cap left their files behind too, so
    /// the folder only ever grew. Runs once per process, shortly after launch, off the main thread.
    public static func scheduleAttachmentCleanup() {
        lock.lock()
        if attachmentCleanupScheduled {
            lock.unlock()
            return
        }
        attachmentCleanupScheduled = true
        lock.unlock()
        queue.asyncAfter(deadline: .now() + 30.0) {
            self.removeStaleUnreferencedAttachments()
        }
    }

    private static func removeStaleUnreferencedAttachments() {
        loadIfNeeded()
        lock.lock()
        // Never collect against a store that failed to load: every file would look unreferenced.
        if loadFailed {
            lock.unlock()
            return
        }
        // Compared by the path below `Saved Attachments`, not the absolute path: iOS can move the
        // app container between launches, and records keep the path they were written with.
        let referenced = Set(memory.compactMap { $0.mediaPath.flatMap(self.attachmentRelativePath) })
        lock.unlock()

        let root = MessageSavingBridge.savedAttachmentsDirectory
        let cutoff = Date().addingTimeInterval(-self.unreferencedAttachmentLifetime)
        guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey], options: [.skipsHiddenFiles]) else {
            return
        }
        var removedCount = 0
        var removedBytes: Int64 = 0
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]), values.isRegularFile == true else {
                continue
            }
            guard let modified = values.contentModificationDate, modified < cutoff else {
                continue
            }
            guard let relative = self.attachmentRelativePath(url.path), !referenced.contains(relative) else {
                continue
            }
            if (try? FileManager.default.removeItem(at: url)) != nil {
                removedCount += 1
                removedBytes += Int64(values.fileSize ?? 0)
            }
        }
        if removedCount != 0 {
            Logger.shared.log("MessageSaving", "removed \(removedCount) unreferenced saved attachments (\(removedBytes / (1024 * 1024)) MB)")
        }
    }

    /// The part of an attachment path below the `Saved Attachments` folder, or nil.
    private static func attachmentRelativePath(_ path: String) -> String? {
        let marker = "/Saved Attachments/"
        guard let range = path.range(of: marker, options: .backwards) else {
            return nil
        }
        let relative = String(path[range.upperBound...])
        return relative.isEmpty ? nil : relative
    }

    public static var historyReadFailed: Bool {
        loadIfNeeded()
        lock.lock()
        defer { lock.unlock() }
        return loadFailed
    }

    public static func retryHistoryRead() {
        lock.lock()
        if loadFailed { loaded = false }
        lock.unlock()
        loadIfNeeded()
    }

    private static var pendingPersist = false
    private static var observerInstalled = false

    /// Bumped under `lock` on every mutation of `memory`, so a snapshot can be ordered against
    /// the snapshots other threads took. Only meaningful while holding `lock`.
    private static var storeGeneration: Int = 0
    /// Serializes the file write and guards `lastWrittenGeneration`. Deliberately separate from
    /// `lock`: the encode must not hold the reader lock, but two encodes finishing out of order
    /// still have to write in order.
    private static let writeLock = NSLock()
    private static var lastWrittenGeneration: Int = 0

    /// Coalesce disk writes. Previously every single saved record triggered a full JSON
    /// re-encode of the entire store plus an atomic file write, all while holding the lock —
    /// so a burst of deletions (channel spam cleanup, bulk admin delete) meant hundreds of
    /// full re-serializations back to back, and main-thread readers blocked on each one.
    private static func schedulePersistLocked() {
        self.storeGeneration += 1
        guard !self.pendingPersist else { return }
        self.pendingPersist = true
        queue.asyncAfter(deadline: .now() + 5.0) {
            self.persistNow()
        }
    }

    private static func persistNow() {
        lock.lock()
        self.pendingPersist = false
        // A failed read must never overwrite a recoverable database with an empty snapshot.
        if self.loadFailed { lock.unlock(); return }
        let snapshot = self.memory
        let generation = self.storeGeneration
        lock.unlock()
        // Encode outside the lock: serialization is the expensive part, and holding the lock
        // through it is what stalled main-thread reads (hasDeleted/hasEdits in context menus).
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        // Encoding outside the lock means two persists can be in flight at once — the 5s
        // coalesced one and a flush() triggered by backgrounding, which runs on whatever thread
        // the notification arrives on. Without ordering, the slower encode of the *older*
        // snapshot lands last and silently drops every record added in between. The generation
        // is compared and committed under writeLock so the check cannot race the write itself.
        writeLock.lock()
        defer { writeLock.unlock() }
        guard generation > self.lastWrittenGeneration else { return }
        do {
            try data.write(to: self.fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            self.lastWrittenGeneration = generation
        } catch {
            // Leave the generation pending so a later flush can retry.
        }
    }

    /// Force any coalesced write out to disk (called when the app leaves the foreground).
    public static func flush() {
        self.persistNow()
    }

    /// Bumped after every mutation so open screens (View Deleted) can refresh when a late
    /// attachment lands. Signal-based rather than a callback so subscribers get main-queue
    /// delivery of their own choosing; never fired while the lock is held.
    public static let changes = ValuePromise<Int>(0, ignoreRepeated: false)
    private static var changeCounter: Int = 0

    /// Ask open screens to rebuild without changing any record. Needed because a durable copy can
    /// finish after its record was already written with that exact path: nothing in the store
    /// changes when the bytes land, but what the screen renders does.
    public static func refresh() {
        notifyChanged()
    }

    private static func notifyChanged() {
        lock.lock()
        self.changeCounter += 1
        let value = self.changeCounter
        lock.unlock()
        changes.set(value)
    }

    /// Link a durable attachment copied after the record was already stored.
    public static func attachMediaPath(
        accountPeerId: Int64,
        peerId: Int64,
        messageId: Int32,
        namespace: Int32,
        mediaPath: String
    ) {
        loadIfNeeded()
        lock.lock()
        var didChange = false
        for index in memory.indices {
            let record = memory[index]
            if record.kind == .deleted
                && record.accountPeerId == accountPeerId
                && record.peerId == peerId
                && record.messageId == messageId
                && record.namespace == namespace
                && record.mediaPath != mediaPath
            {
                memory[index] = record.withMediaPath(mediaPath)
                didChange = true
            }
        }
        if didChange {
            schedulePersistLocked()
        }
        lock.unlock()
        if didChange {
            notifyChanged()
        }
    }

    public static func installBridge() {
        if !self.observerInstalled {
            self.observerInstalled = true
            // Process-lifetime singleton observer — deliberately never removed.
            //
            // `object:` notifications from UIApplication are posted synchronously on the thread
            // that triggered them, which for app-lifecycle transitions is the main thread; with
            // `queue: nil` the handler itself also runs there. `flush()` does a full JSON encode
            // of the whole record list plus an atomic file write, so calling it directly here —
            // as opposed to `exportMessageSavingDatabase`'s deliberate synchronous call before it
            // reads the file back — would stall the main run loop for however long that encode
            // takes, right as the app is trying to background (e.g. a swipe-to-home hitch).
            // `beginBackgroundTask` buys the process extra run time so the write still lands even
            // if iOS decides to suspend before the async block would otherwise have run.
            NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: nil, using: { _ in
                var backgroundTaskId = UIBackgroundTaskIdentifier.invalid
                // Both places that can end the task hop onto `queue` first, so the expiration
                // handler (which the system can call on an arbitrary thread) and the normal
                // completion below can never both call `endBackgroundTask` for the same id —
                // doing that twice is an API-misuse assertion, not just a harmless no-op.
                backgroundTaskId = UIApplication.shared.beginBackgroundTask(withName: "MessageSavingStore.flush") {
                    queue.async {
                        if backgroundTaskId != .invalid {
                            UIApplication.shared.endBackgroundTask(backgroundTaskId)
                            backgroundTaskId = .invalid
                        }
                    }
                }
                queue.async {
                    MessageSavingStore.flush()
                    if backgroundTaskId != .invalid {
                        UIApplication.shared.endBackgroundTask(backgroundTaskId)
                        backgroundTaskId = .invalid
                    }
                }
            })
        }
        // The store loads on first use, and the first use may be the main thread (a message's context menu asks
        // `hasEdits`), which then decoded up to 5000 records before the menu could open. Load it here, at launch, on
        // the store's own queue; `loadIfNeeded` runs once under the lock, so a caller that comes first just waits.
        queue.async {
            loadIfNeeded()
        }
        let _ = MessageSavingBridge.retainedMessageIds.swap({ accountPeerId, peerId in
            return deleted(accountPeerId: accountPeerId, peerId: peerId).map { MessageId(peerId: PeerId($0.peerId), namespace: $0.namespace, id: $0.messageId) }
        })
        let _ = MessageSavingBridge.append.swap({ record in
            queue.async {
                append(record)
            }
        })
        let _ = MessageSavingBridge.updateMediaPath.swap({ accountPeerId, peerId, messageId, namespace, mediaPath in
            queue.async {
                attachMediaPath(accountPeerId: accountPeerId, peerId: peerId, messageId: messageId, namespace: namespace, mediaPath: mediaPath)
            }
        })
    }

    private static var notificationStagingRootPath: String?

    /// Folds in the deletions the notification extension kept while the app was not running (Save Messages from
    /// Notifications), at launch and every time the app comes back to the foreground. Main app only.
    public static func installNotificationStaging(rootPath: String) {
        if self.notificationStagingRootPath != nil {
            return
        }
        self.notificationStagingRootPath = rootPath
        queue.async {
            mergeNotificationStaging(rootPath: rootPath)
        }
        // Process-lifetime observer, never removed, like the background flush in installBridge.
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: nil, using: { _ in
            queue.async {
                mergeNotificationStaging(rootPath: rootPath)
            }
        })
    }

    private static func mergeNotificationStaging(rootPath: String) {
        // The shared defaults hold the switches as last synced, so this is right at launch too, before the settings
        // signal has delivered.
        if !ForkExtrasNotificationBridge.savesMessagesFromNotifications {
            MessageSavingNotificationStaging.removeAll(rootPath: rootPath)
            return
        }
        MessageSavingNotificationStaging.removeExpiredPushedMessages(rootPath: rootPath)
        loadIfNeeded()
        // The files wait for a later launch rather than go into a store that cannot be written.
        if historyReadFailed {
            return
        }
        for (url, records) in MessageSavingNotificationStaging.stagedBatches(rootPath: rootPath) {
            for record in records {
                // The app may have seen the same deletion itself, with the full text rather than the push's.
                if !hasDeletedSnapshot(of: record) {
                    append(record)
                }
            }
            try? FileManager.default.removeItem(at: url)
        }
    }

    private static func hasDeletedSnapshot(of record: MessageSavingRecord) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return memory.contains(where: {
            $0.kind == .deleted
                && $0.accountPeerId == record.accountPeerId
                && $0.peerId == record.peerId
                && $0.messageId == record.messageId
                && $0.namespace == record.namespace
        })
    }

    public static func append(_ record: MessageSavingRecord) {
        loadIfNeeded()
        lock.lock()
        // Deduplicate consecutive identical deleted snapshots for the same message. A repeat
        // snapshot must not be dropped outright: the first one is often taken while the file is
        // still downloading (mediaPath nil) and a later one carries the durable path, so merge
        // the path into the existing record instead of losing it.
        if record.kind == .deleted,
           let existingIndex = memory.firstIndex(where: {
               $0.kind == .deleted
                   && $0.accountPeerId == record.accountPeerId
                   && $0.peerId == record.peerId
                   && $0.messageId == record.messageId
                   && $0.namespace == record.namespace
                   && $0.text == record.text
           }) {
            var merged = false
            if memory[existingIndex].mediaPath == nil, let newPath = record.mediaPath {
                memory[existingIndex] = memory[existingIndex].withMediaPath(newPath)
                schedulePersistLocked()
                merged = true
            }
            lock.unlock()
            if merged {
                notifyChanged()
            }
            return
        }
        // The same guard for edits. A message can legitimately go A -> B -> A, so only a snapshot
        // identical to the message's most recent one is dropped, not any earlier match.
        if record.kind == .edited, isDuplicateOfLatestEditLocked(record) {
            lock.unlock()
            return
        }
        memory.append(record)
        indexAddLocked(record)
        if record.kind == .edited {
            enforceEditHistoryLimitLocked(for: record)
        }
        // Soft cap to keep the JSON store bounded.
        if memory.count > 5000 {
            let overflow = memory.count - 5000
            for dropped in memory.prefix(overflow) {
                indexRemoveLocked(dropped)
            }
            memory.removeFirst(overflow)
        }
        schedulePersistLocked()
        lock.unlock()
        notifyChanged()
    }

    public static func deleted(
        accountPeerId: Int64,
        peerId: Int64,
        topicId: Int64? = nil
    ) -> [MessageSavingRecord] {
        loadIfNeeded()
        lock.lock()
        defer { lock.unlock() }
        return memory.filter { record in
            record.kind == .deleted
                && record.accountPeerId == accountPeerId
                && record.peerId == peerId
                && (topicId == nil || topicId == 0 || record.topicId == topicId)
        }
        .sorted { $0.date > $1.date }
    }

    public static func edits(
        accountPeerId: Int64,
        peerId: Int64,
        messageId: Int32,
        namespace: Int32
    ) -> [MessageSavingRecord] {
        loadIfNeeded()
        lock.lock()
        defer { lock.unlock() }
        return memory.filter { record in
            record.kind == .edited
                && record.accountPeerId == accountPeerId
                && record.peerId == peerId
                && record.messageId == messageId
                && record.namespace == namespace
        }
        .sorted { $0.savedAt > $1.savedAt }
    }

    /// O(1) index lookup — called from context-menu construction on the main thread.
    public static func hasEdits(
        accountPeerId: Int64,
        peerId: Int64,
        messageId: Int32,
        namespace: Int32
    ) -> Bool {
        loadIfNeeded()
        lock.lock()
        defer { lock.unlock() }
        return editIndex[EditIndexKey(accountPeerId: accountPeerId, peerId: peerId, namespace: namespace, messageId: messageId)] != nil
    }

    /// O(1) for the common (whole-peer) case. A topic-scoped query still needs the filter,
    /// but that path is only reached from forum chats.
    public static func hasDeleted(accountPeerId: Int64, peerId: Int64, topicId: Int64? = nil) -> Bool {
        if let topicId, topicId != 0 {
            return !deleted(accountPeerId: accountPeerId, peerId: peerId, topicId: topicId).isEmpty
        }
        loadIfNeeded()
        lock.lock()
        defer { lock.unlock() }
        return deletedIndex[DeletedIndexKey(accountPeerId: accountPeerId, peerId: peerId)] != nil
    }

    /// Every saved deleted message of one account, newest first. For the Deleted Messages page, which groups them by
    /// chat and searches them.
    public static func allDeleted(accountPeerId: Int64) -> [MessageSavingRecord] {
        loadIfNeeded()
        lock.lock()
        defer { lock.unlock() }
        return memory.filter { record in
            record.kind == .deleted && record.accountPeerId == accountPeerId
        }
        .sorted { $0.date > $1.date }
    }

    public static func clearDeleted(accountPeerId: Int64, peerId: Int64, topicId: Int64? = nil) {
        removeDeleted { record in
            record.accountPeerId == accountPeerId
                && record.peerId == peerId
                && (topicId == nil || topicId == 0 || record.topicId == topicId)
        }
    }

    /// Duress Passcode "Erase All": every saved deleted message and edit of every account, every durable media copy in
    /// Saved Attachments and every file the notification extension staged. These live outside the account folders, so
    /// removing the accounts left them behind in plaintext. Written through at once, also over a history this build
    /// could not read (`loadFailed`), which would otherwise be kept on disk.
    public static func eraseEverything() {
        lock.lock()
        self.memory = []
        self.loaded = true
        self.loadFailed = false
        self.rebuildIndexesLocked()
        // Above every snapshot taken so far, so a coalesced write still in flight can't put the old records back.
        self.storeGeneration += 1
        lock.unlock()
        persistNow()

        let attachments = MessageSavingBridge.savedAttachmentsDirectory
        if let urls = try? FileManager.default.contentsOfDirectory(at: attachments, includingPropertiesForKeys: nil, options: []) {
            for url in urls {
                try? FileManager.default.removeItem(at: url)
            }
        }
        if let rootPath = self.notificationStagingRootPath {
            MessageSavingNotificationStaging.removeAll(rootPath: rootPath)
        }
        notifyChanged()
    }

    /// Deleted messages of every chat of one account. Edit history stays.
    public static func clearAllDeleted(accountPeerId: Int64) {
        removeDeleted { record in
            record.accountPeerId == accountPeerId
        }
    }

    /// The account signed out of this device: its saved deleted messages, edits and their media copies go with it. They
    /// were kept in plaintext outside the account folder (secret and view-once media included), and nothing could
    /// show them any more.
    public static func eraseAccount(accountPeerId: Int64) {
        removeRecords { record in
            record.accountPeerId == accountPeerId
        }
    }

    private static func removeDeleted(where predicate: (MessageSavingRecord) -> Bool) {
        removeRecords { record in
            record.kind == .deleted && predicate(record)
        }
    }

    private static func removeRecords(where predicate: (MessageSavingRecord) -> Bool) {
        loadIfNeeded()
        lock.lock()
        var removedPaths: [String] = []
        memory.removeAll { record in
            let matches = predicate(record)
            if matches {
                if let path = record.mediaPath {
                    removedPaths.append(path)
                }
                indexRemoveLocked(record)
            }
            return matches
        }
        let remaining = memory
        // Bumped here rather than through schedulePersistLocked, which this path deliberately
        // skips — without it persistNow would see an unchanged generation and refuse to write.
        self.storeGeneration += 1
        lock.unlock()
        // User-initiated and rare — write through immediately so it survives a kill.
        persistNow()
        removeOrphanedAttachments(candidates: removedPaths, remaining: remaining)
        notifyChanged()
    }

    /// Delete durable copies that no surviving record references any more. Deliberately
    /// conservative: a file is only ever removed when it sits strictly inside our own
    /// Saved Attachments directory, compared by path components after standardizing, so a
    /// crafted or corrupted stored path cannot escape it (".." or a sibling directory whose
    /// name merely shares a prefix).
    private static func removeOrphanedAttachments(candidates: [String], remaining: [MessageSavingRecord]) {
        guard !candidates.isEmpty else { return }
        let stillReferenced = Set(remaining.compactMap { $0.mediaPath })
        let root = MessageSavingBridge.savedAttachmentsDirectory
        for path in Set(candidates) where !stillReferenced.contains(path) {
            guard isPath(path, strictlyInside: root) else {
                continue
            }
            try? FileManager.default.removeItem(at: URL(fileURLWithPath: path))
        }
    }

    /// Whether `path` names something strictly below `root`.
    ///
    /// Compared by path component after standardizing, which is what makes the check safe: a
    /// prefix comparison on the raw string would accept a sibling directory whose name merely
    /// starts the same way ("…/Saved Attachments Backup"), and skipping standardization would
    /// accept a path escaping through "..". `root` itself is not inside itself, so a stored path
    /// equal to the directory can never delete the whole folder.
    ///
    /// Exposed for tests: this guard is the only thing standing between a corrupted stored path
    /// and `FileManager.removeItem`, so it is worth asserting directly rather than through the
    /// filesystem.
    public static func isPath(_ path: String, strictlyInside root: URL) -> Bool {
        let rootComponents = root.standardizedFileURL.pathComponents
        let components = URL(fileURLWithPath: path).standardizedFileURL.pathComponents
        guard components.count > rootComponents.count else {
            return false
        }
        return Array(components.prefix(rootComponents.count)) == rootComponents
    }

    public static func applySettings(_ settings: ForkExtrasSettings) {
        let _ = MessageSavingBridge.settings.swap(MessageSavingBridgeSettings(
            saveDeleted: settings.saveDeletedMessages,
            saveEdits: settings.saveMessagesHistory,
            saveForBots: settings.saveForBots,
            saveMedia: settings.saveMedia,
            proactiveSaveMedia: settings.proactiveSaveMedia,
            deletedMark: settings.deletedMessageMark,
            editedMark: settings.editedMessageMark,
            saveMyDeleted: settings.saveMyDeletedMessages
        ))
        // Turning either switch off drops what the extension kept, pushed message text included, right away rather
        // than on the next return to the foreground. Before installation this is only the launch-time defaults.
        if let rootPath = self.notificationStagingRootPath, !(settings.saveDeletedMessages && settings.saveMessagesFromNotifications) {
            queue.async {
                MessageSavingNotificationStaging.removeAll(rootPath: rootPath)
            }
        }
    }

    /// Total retained snapshots (deleted + edited). Used by the Extras export/import UI.
    public static var recordCount: Int {
        loadIfNeeded()
        lock.lock()
        defer { lock.unlock() }
        return memory.count
    }

    /// Encode the current store as a JSON array of `MessageSavingRecord` (AyuGram-style DB export).
    /// Records-only, no attachment bytes — see `exportBundle()` for a folder that also includes
    /// Saved Attachments.
    public static func exportJSONData() -> Data? {
        loadIfNeeded()
        lock.lock()
        let snapshot = memory
        let failed = loadFailed
        lock.unlock()
        guard !failed else { return nil }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try? encoder.encode(snapshot)
    }

    public enum ImportError: Error {
        case invalidData
    }

    /// Import a previously exported JSON array. When `replace` is true the store is wiped first;
    /// otherwise records are merged by `id` (duplicates skipped). Soft-capped at 5000.
    @discardableResult
    public static func importJSONData(_ data: Data, replace: Bool) -> Result<Int, ImportError> {
        guard let incoming = try? JSONDecoder().decode([MessageSavingRecord].self, from: data) else {
            return .failure(.invalidData)
        }
        loadIfNeeded()
        lock.lock()
        if loadFailed && !replace { lock.unlock(); return .failure(.invalidData) }
        let previous = memory
        if replace {
            memory = []
            rebuildIndexesLocked()
        }
        var existingIds = Set(memory.map(\.id))
        var added = 0
        for record in incoming {
            if existingIds.contains(record.id) {
                continue
            }
            memory.append(record)
            indexAddLocked(record)
            existingIds.insert(record.id)
            added += 1
            if record.kind == .edited {
                enforceEditHistoryLimitLocked(for: record)
            }
        }
        if memory.count > 5000 {
            let overflow = memory.count - 5000
            for dropped in memory.prefix(overflow) {
                indexRemoveLocked(dropped)
            }
            memory.removeFirst(overflow)
        }
        if added > 0 || replace {
            do {
                let encoded = try JSONEncoder().encode(memory)
                writeLock.lock()
                do {
                    try encoded.write(to: fileURL, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                } catch {
                    writeLock.unlock()
                    throw error
                }
                storeGeneration += 1
                lastWrittenGeneration = storeGeneration
                writeLock.unlock()
                loadFailed = false
            } catch {
                memory = previous
                rebuildIndexesLocked()
                lock.unlock()
                return .failure(.invalidData)
            }
        }
        lock.unlock()
        if added > 0 || replace {
            notifyChanged()
        }
        return .success(added)
    }

    private static let bundleRecordsFileName = "records.json"
    private static let bundleAttachmentsFolderName = "Saved Attachments"

    /// Copy every referenced attachment before publishing the export folder.
    /// Missing/unreadable media makes the entire export fail, never silently incomplete.
    public static func exportBundle() -> URL? {
        guard let data = exportJSONData(), var records = try? JSONDecoder().decode([MessageSavingRecord].self, from: data) else {
            return nil
        }
        let fm = FileManager.default
        // The folder is what the share sheet shows, so it carries a plain name; the UUID parent keeps exports apart.
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true).appendingPathComponent("BananaGram Deleted and Edited", isDirectory: true)
        do {
            let attachments = root.appendingPathComponent(bundleAttachmentsFolderName, isDirectory: true)
            try fm.createDirectory(at: attachments, withIntermediateDirectories: true)
            var copied: [String: String] = [:]
            for index in records.indices {
                guard let path = records[index].mediaPath, !path.isEmpty else { continue }
                let name: String
                if let existing = copied[path] {
                    name = existing
                } else {
                    let source = URL(fileURLWithPath: path)
                    let values = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                    guard values.isRegularFile == true, values.isSymbolicLink != true else { throw ImportError.invalidData }
                    name = UUID().uuidString + "-" + source.lastPathComponent
                    let destination = attachments.appendingPathComponent(name)
                    try fm.copyItem(at: source, to: destination)
                    try? fm.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: destination.path)
                    copied[path] = name
                }
                records[index] = records[index].withMediaPath(name)
            }
            try JSONEncoder().encode(records).write(to: root.appendingPathComponent(bundleRecordsFileName), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return root
        } catch {
            try? fm.removeItem(at: root.deletingLastPathComponent())
            return nil
        }
    }

    /// Prepare immutable, uniquely named media before atomically committing the records.
    /// Existing attachments stay untouched, including on replace or a failed import.
    @discardableResult
    public static func importBundle(from url: URL, replace: Bool) -> Result<Int, ImportError> {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return .failure(.invalidData) }
        let recordsURL = isDirectory.boolValue ? url.appendingPathComponent(bundleRecordsFileName) : url
        let destination = MessageSavingBridge.savedAttachmentsDirectory
        let staged = destination.appendingPathComponent("import-\(UUID().uuidString)", isDirectory: true)
        do {
            var incoming = try JSONDecoder().decode([MessageSavingRecord].self, from: Data(contentsOf: recordsURL))
            var copied: [String: String] = [:]
            for index in incoming.indices {
                guard let path = incoming[index].mediaPath, !path.isEmpty else { continue }
                let name = URL(fileURLWithPath: path).lastPathComponent
                guard !name.isEmpty, name != ".", name != ".." else { throw ImportError.invalidData }
                if isDirectory.boolValue {
                    let localPath: String
                    if let existing = copied[name] {
                        localPath = existing
                    } else {
                        let source = url.appendingPathComponent(bundleAttachmentsFolderName).appendingPathComponent(name)
                        guard isPath(source.resolvingSymlinksInPath().path, strictlyInside: url.resolvingSymlinksInPath()) else { throw ImportError.invalidData }
                        let values = try source.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw ImportError.invalidData }
                        try fm.createDirectory(at: staged, withIntermediateDirectories: true)
                        let target = staged.appendingPathComponent(name)
                        try fm.copyItem(at: source, to: target)
                        try? fm.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication], ofItemAtPath: target.path)
                        localPath = target.path
                        copied[name] = localPath
                    }
                    incoming[index] = incoming[index].withMediaPath(localPath)
                } else {
                    // Records-only imports cannot grant access to arbitrary absolute paths.
                    let local = destination.appendingPathComponent(name)
                    incoming[index] = incoming[index].withMediaPath(fm.fileExists(atPath: local.path) ? local.path : "")
                }
            }
            let result = importJSONData(try JSONEncoder().encode(incoming), replace: replace)
            if case .failure = result { try? fm.removeItem(at: staged) }
            return result
        } catch {
            try? fm.removeItem(at: staged)
            return .failure(.invalidData)
        }
    }
}

import Foundation

/// One share sheet owns one export. Different scenes may export on the same day.
final class BananaSettingsShareFile {
    let url: URL
    private let directory: URL

    private init(directory: URL, url: URL) {
        self.directory = directory
        self.url = url
    }

    static func create(data: Data, in temporaryDirectory: URL = FileManager.default.temporaryDirectory, date: Date = Date()) throws -> BananaSettingsShareFile {
        try BananaSettingsBackupIO.checkSize(data.count)
        let directory = temporaryDirectory.appendingPathComponent("BananaGram-Settings-" + UUID().uuidString, isDirectory: true)
        let files = FileManager.default
        try files.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        do {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.dateFormat = "yyyy-MM-dd"
            let url = directory.appendingPathComponent("BananaGram Settings \(formatter.string(from: date)).json")
            try data.write(to: url, options: .atomic)
            return BananaSettingsShareFile(directory: directory, url: url)
        } catch {
            try? files.removeItem(at: directory)
            throw error
        }
    }

    // Idempotent. Handles completion, cancellation, and dismissal before UIKit presents.
    func discard() {
        try? FileManager.default.removeItem(at: self.directory)
    }

    deinit {
        self.discard()
    }
}

enum BananaSettingsBackupIO {
    enum Failure: Error, Equatable { case tooLarge, notRegularFile }
    static let maximumBytes = 32 * 1024 * 1024

    static func checkSize(_ count: Int, limit: Int = maximumBytes) throws {
        guard count <= limit else { throw Failure.tooLarge }
    }

    static func read(_ url: URL, limit: Int = maximumBytes) throws -> Data {
        let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true else { throw Failure.notRegularFile }
        if let size = info.fileSize { try checkSize(size, limit: limit) }
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        return try boundedRead(limit: limit) { try handle.read(upToCount: $0) }
    }

    // Check actual bytes as well as the size hint: the file can grow, and a short read is not EOF.
    static func boundedRead(limit: Int, next: (Int) throws -> Data?) throws -> Data {
        var result = Data()
        while true {
            let remaining = limit - result.count
            let request = remaining > 0 ? min(64 * 1024, remaining) : 1
            guard let chunk = try next(request), !chunk.isEmpty else { return result }
            guard chunk.count <= remaining else { throw Failure.tooLarge }
            result.append(chunk)
        }
    }
}

// All entry points run on the main thread. Keep exactly one operation, one possible deferred action,
// and no account data. The picker (which can fully cover an iPhone) is allowed to cover its owner;
// other navigation and account changes invalidate the operation, even if the user later switches back.
final class BananaSettingsBackupOwner {
    enum ScreenState: Equatable { case detached, covered, visible }
    var screenState: () -> ScreenState = { .detached }
    private var primary: Bool?
    private var ticket: UUID?
    private var picking = false
    private var deferred: (() -> Void)?

    func begin(picking: Bool = false) -> UUID {
        let ticket = UUID()
        self.deferred = nil
        self.ticket = self.primary == false ? nil : ticket
        self.picking = self.ticket != nil && picking
        return ticket
    }

    func invalidate() {
        self.deferred = nil
        self.ticket = nil
        self.picking = false
    }

    func accountChanged(matches: Bool) {
        self.primary = matches
        if matches { self.appeared() } else { self.invalidate() }
    }

    func disappeared() {
        if !self.picking || self.screenState() == .detached { self.invalidate() }
    }

    func appeared() {
        let action = self.deferred
        self.deferred = nil
        action?()
    }

    func pickerReturned(_ ticket: UUID, action: (() -> Void)?) {
        guard self.ticket == ticket else { return }
        guard let action else { self.invalidate(); return }
        self.perform(ticket) { [weak self] in
            self?.picking = false
            action()
        }
    }

    func perform(_ ticket: UUID, _ action: @escaping () -> Void) {
        guard self.ticket == ticket, self.primary != false else { return }
        let screen = self.screenState()
        guard screen != .detached else { self.invalidate(); return }
        if screen == .visible && self.primary == true {
            action()
        } else if self.picking || self.primary == nil {
            self.deferred = { [weak self] in self?.perform(ticket, action) }
        } else {
            self.invalidate()
        }
    }
}

import Foundation

/// An edit handoff, never a posting authorization. The ID in a URL is not a credential:
/// the local, short-lived ownership file must match both the account record and peer.
/// Claiming the file prevents replay. The editor can then remain open without a timeout.
public struct ShareStoryHandoff: Codable, Equatable {
    private let account: Int64
    private let peer: Int64
    private let session: Int64
    private let epoch: UUID
    private let created: Int64

    public init(account: Int64, peer: Int64, session: Int64, epoch: UUID, now: Date = Date()) {
        self.epoch = epoch
        self.account = account
        self.peer = peer
        self.session = session
        self.created = Int64(now.timeIntervalSince1970)
    }

    public func permits(account: Int64, peer: Int64, session: Int64, epoch: UUID, now: Date = Date()) -> Bool {
        let seconds = now.timeIntervalSince1970
        return self.epoch == epoch && self.account == account && self.peer == peer && self.session == session && session > 0
            && seconds >= Double(self.created) && seconds <= Double(self.created) + 600
    }

    public func write(directory: URL) throws {
        try JSONEncoder().encode(self).write(to: directory.appendingPathComponent(".owner.json"), options: .atomic)
    }

    public static func claim(directory: URL, account: Int64, peer: Int64, session: Int64, epoch: UUID, now: Date = Date()) -> Bool {
        let marker = directory.appendingPathComponent(".owner.json")
        guard let parent = try? directory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey]),
              parent.isDirectory == true, parent.isSymbolicLink != true,
              let attributes = try? marker.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]),
              attributes.isRegularFile == true, attributes.isSymbolicLink != true, let size = attributes.fileSize, size <= 1024,
              let bytes = try? Data(contentsOf: marker), let receipt = try? JSONDecoder().decode(Self.self, from: bytes),
              receipt.permits(account: account, peer: peer, session: session, epoch: epoch, now: now) else { return false }
        do {
            try FileManager.default.removeItem(at: marker)
            return true
        } catch { return false }
    }
}

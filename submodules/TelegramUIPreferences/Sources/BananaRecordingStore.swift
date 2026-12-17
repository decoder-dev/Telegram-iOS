import Foundation

public enum BananaRecordingStore {
    public static func directory(accountPath: String) -> URL {
        return URL(fileURLWithPath: accountPath, isDirectory: true).appendingPathComponent("Call Recordings", isDirectory: true)
    }
}

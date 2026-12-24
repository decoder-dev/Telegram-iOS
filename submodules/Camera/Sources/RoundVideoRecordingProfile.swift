import Foundation

/// A recording keeps this snapshot even if preferences change while the camera is open.
public struct RoundVideoRecordingProfile: Equatable {
    /// Official Telegram-iOS 13.5 records 480×480. Telegram servers silently drop `round_message`
    /// and deliver a regular video when the file is larger than that, not square, or longer than a minute.
    public static let maximumOutputSide = 480
    public static let maximumDuration: Double = 60.0

    public let frameRate: Double
    public let outputSide: Int
    public let videoBitrate: Int
    public let audioBitrate: Int

    public init(recordAt60FPS: Bool = false, maximumQuality: Bool = false, limitToVga: Bool = false) {
        self.frameRate = recordAt60FPS ? 60.0 : 30.0
        // Maximum quality keeps the higher bitrate. The uploaded square stays at the official 480 px side.
        self.outputSide = Self.maximumOutputSide
        self.videoBitrate = maximumQuality ? (recordAt60FPS ? 7_500_000 : 5_000_000) : (recordAt60FPS ? 1_500_000 : 1_200_000)
        self.audioBitrate = maximumQuality ? 128_000 : 64_000
        let _ = limitToVga
    }
}

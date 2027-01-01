import Foundation
import UIKit
import AccountContext
import SwiftSignalKit
import TelegramCore
import InstantVideoRadialStatusNode
import DualRoundVideoModel
import DualRoundVideoMessageData

/// The time whose layout a dual message's video was last drawn in, from its presentation (the factory's,
/// `DualRoundVideoPlaybackPresentation.onLayoutTime`) to the overlays over it (the bubble's and the floating player's
/// outlines). One per message while anything holds it: the bubble and the floating player share the message's one
/// content node, so one presentation draws it at a time. Main thread.
///
/// A message is found by its peer and stable id, which it keeps when it is sent (its id goes from a local to a cloud
/// one). Include the account record, not only the chat and stable id: the same person can have
/// distinct slots (including a test DC), both with the same chat and stable id.
final class DualRoundVideoShownLayoutTime {
    fileprivate struct Key: Hashable {
        let accountId: Int64
        let peerId: EnginePeer.Id
        let stableId: UInt32
    }

    fileprivate final class Registry: @unchecked Sendable {
        private final class Entry {
            weak var value: DualRoundVideoShownLayoutTime?

            init(_ value: DualRoundVideoShownLayoutTime) {
                self.value = value
            }
        }

        private let lock = NSLock()
        private var entries: [Key: Entry] = [:]

        func value(for key: Key) -> DualRoundVideoShownLayoutTime {
            self.lock.lock()
            defer {
                self.lock.unlock()
            }
            if let value = self.entries[key]?.value {
                return value
            }
            self.entries = self.entries.filter { $0.value.value != nil }
            let value = DualRoundVideoShownLayoutTime()
            self.entries[key] = Entry(value)
            return value
        }
    }

    private static let registry = Registry()

    /// The one for the message `stableId` in `peerId`'s chat, made when nothing holds one.
    static func of(accountId: Int64 = 0, peerId: EnginePeer.Id, stableId: UInt32) -> DualRoundVideoShownLayoutTime {
        return self.registry.value(for: Key(accountId: accountId, peerId: peerId, stableId: stableId))
    }

    /// Nil: no video drawn.
    private(set) var time: Double?
    /// The message's timed layout, once a presentation has it: a received message's display metadata waits for its
    /// file's timescale.
    private(set) var metadataGeneration = 0
    private(set) var metadata: DualRoundVideoMetadata?
    private let listeners = Bag<() -> Void>()
    /// The presentation whose reports count: the one made last. One made before it (the video the bubble fades out
    /// when the message's media changes on sending) still draws for a while and ends later, and neither its reports nor
    /// its end may replace the time of the one drawn now.
    private var writer = 0

    private init() {
    }

    /// A new presentation draws the message; its token for `update`. The reports of the ones before it no longer count.
    func beginWriter() -> Int {
        self.writer += 1
        if self.time != nil || self.metadata != nil {
            self.time = nil
            self.metadata = nil
            self.metadataGeneration += 1
            for listener in self.listeners.copyItems() { listener() }
        }
        return self.writer
    }

    /// `writer`'s report: nil once it draws no more.
    func update(_ time: Double?, writer: Int) {
        if writer != self.writer || self.time == time {
            return
        }
        self.time = time
        for listener in self.listeners.copyItems() {
            listener()
        }
    }

    /// `writer`'s timed layout.
    func update(metadata: DualRoundVideoMetadata, writer: Int) {
        if writer != self.writer || self.metadata == metadata {
            return
        }
        self.metadata = metadata
        self.metadataGeneration += 1
        for listener in self.listeners.copyItems() {
            listener()
        }
    }

    func addListener(_ listener: @escaping () -> Void) -> Int {
        return self.listeners.add(listener)
    }

    func removeListener(_ index: Int) {
        self.listeners.remove(index)
    }
}

/// A dual round video message's outline for the round video overlay (`InstantVideoRadialStatusNode`, in the bubble and
/// the floating player): the dim covers what the message draws but its picture-in-picture, which stays over the dim, the
/// ring and the handle, and the ring keeps inside its big shape ("the progress ring follows the shape's outline", the
/// design's section 6), at the time whose shape the video is drawn in
/// (`shownTime`). The layout comes from a replay of its own, since the presentation's is driven by the player that the
/// bubble and the floating player share; the replay is a function of the time, so both give the same shape. A received
/// message's display metadata has no times until a presentation has read its file (`DualRoundVideoShownLayoutTime`'s
/// `metadata`): until then the outline is the message's start at every time. A message whose file cannot be read plays
/// plain in its circle (the presentation's `onFailed`) under the replay's shapes at the ring's time: this outline does
/// not learn of it.
public final class DualRoundVideoStatusOutline: InstantVideoRadialStatusOutline {
    private struct Shape: InstantVideoRadialStatusOutlineShape {
        let layout: DualRoundVideoLayout
        let contentOutset: CGFloat

        /// Half a point inside the edge the message's layers draw: no dark fringe past it.
        func fillPath(circle: CGRect) -> CGPath {
            return self.layout.silhouette(in: circle.insetBy(dx: 0.5 - self.contentOutset, dy: 0.5 - self.contentOutset))
        }

        func ring(circle: CGRect, inset: CGFloat, from: CGFloat, through: CGFloat) -> [CGPoint] {
            return self.layout.statusRing(in: circle, inset: inset, from: from, through: through)
        }

        /// The picture-in-picture where the message's layers draw it: the second camera stays over the overlay.
        func cover(circle: CGRect) -> (path: CGPath, alpha: CGFloat)? {
            return self.layout.pictureInPicture(in: circle.insetBy(dx: -self.contentOutset, dy: -self.contentOutset))
        }
    }

    private let messageLayout: DualRoundVideoMessageLayout
    /// Nil until the timed layout is known.
    private var replay: DualRoundVideoLayoutReplay?
    private lazy var startLayout: DualRoundVideoLayout = self.messageLayout.startLayout
    private let contentOutset: CGFloat
    private let shownLayoutTime: DualRoundVideoShownLayoutTime?
    private var shownLayoutTimeListener: Int?

    /// `contentOutset`: how far the square the message's layers draw in reaches past the overlay's circle on each side
    /// (the bubble lays the overlay 1.5 pt inside the video, the floating player on it). `shownLayoutTime`: the
    /// message's video's (nil: the outline is always at the ring's time).
    init(layout: DualRoundVideoMessageLayout, contentOutset: CGFloat, shownLayoutTime: DualRoundVideoShownLayoutTime? = nil) {
        self.messageLayout = layout
        self.replay = (shownLayoutTime?.metadata ?? layout.metadata(timescale: nil)?.forPlayback(reduceMotion: UIAccessibility.isReduceMotionEnabled))?.makeReplay()
        self.contentOutset = contentOutset
        self.shownLayoutTime = shownLayoutTime
        var generation = shownLayoutTime?.metadataGeneration
        self.shownLayoutTimeListener = shownLayoutTime?.addListener { [weak self] in
            guard let self else {
                return
            }
            if let shown = self.shownLayoutTime, generation != shown.metadataGeneration {
                generation = shown.metadataGeneration
                self.replay = shown.metadata?.makeReplay()
            }
            self.shownTimeChanged?()
        }
    }

    deinit {
        if let shownLayoutTime = self.shownLayoutTime, let listener = self.shownLayoutTimeListener {
            shownLayoutTime.removeListener(listener)
        }
    }

    /// The overlay is laid out over the canvas around the circle, as the message's layers are.
    public func circleFrame(in bounds: CGRect) -> CGRect {
        return DualRoundVideoLayout.square(in: bounds)
    }

    public func shape(at time: Double) -> InstantVideoRadialStatusOutlineShape {
        return Shape(layout: self.replay?.layout(at: time) ?? self.startLayout, contentOutset: self.contentOutset)
    }

    public var shownTime: Double? {
        return self.shownLayoutTime?.time
    }

    public var shownTimeChanged: (() -> Void)?

    /// The layout `shape(at:)` gives (tests).
    func layout(at time: Double) -> DualRoundVideoLayout? {
        return (self.shape(at: time) as? Shape)?.layout
    }
}

/// The overlay's outline for `message`: nil for a plain round video, and under the playback killswitch, where the
/// message plays plain in its circle. `contentOutset` as `DualRoundVideoStatusOutline`'s.
public func dualRoundVideoStatusOutline(context: AccountContext, message: EngineMessage, contentOutset: CGFloat) -> InstantVideoRadialStatusOutline? {
    return dualRoundVideoStatusOutline(accountId: context.account.id.int64, message: message, contentOutset: contentOutset, isPlaybackEnabled: DualRoundVideoPlaybackSwitch.enabled(in: context))
}

func dualRoundVideoStatusOutline(accountId: Int64 = 0, message: EngineMessage, contentOutset: CGFloat, isPlaybackEnabled: Bool) -> InstantVideoRadialStatusOutline? {
    guard isPlaybackEnabled, let layout = dualRoundVideoMessageLayout(of: message), !layout.obscuresPicture else {
        return nil
    }
    return DualRoundVideoStatusOutline(layout: layout, contentOutset: contentOutset, shownLayoutTime: .of(accountId: accountId, peerId: message.id.peerId, stableId: message.stableId))
}

/// The room the chat keeps above and below `message`'s circle of `diameter` points for the shapes it is drawn in (in
/// whole points, never less than they take), so they don't draw over the messages around it: zero for a plain round
/// video, one that keeps to the circle, and under the playback killswitch, where it plays plain in its circle.
public func dualRoundVideoRoom(context: AccountContext, message: EngineMessage, diameter: CGFloat) -> (top: CGFloat, bottom: CGFloat) {
    return dualRoundVideoRoom(message: message, diameter: diameter, isPlaybackEnabled: DualRoundVideoPlaybackSwitch.enabled(in: context))
}

func dualRoundVideoRoom(message: EngineMessage, diameter: CGFloat, isPlaybackEnabled: Bool) -> (top: CGFloat, bottom: CGFloat) {
    guard isPlaybackEnabled, let layout = dualRoundVideoMessageLayout(of: message), !layout.obscuresPicture else {
        return (0.0, 0.0)
    }
    let overhang = layout.overhang
    return (ceil(overhang.top * diameter), ceil(overhang.bottom * diameter))
}

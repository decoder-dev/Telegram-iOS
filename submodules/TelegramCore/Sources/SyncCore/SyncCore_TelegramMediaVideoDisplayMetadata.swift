import Foundation
import Postbox
import FlatBuffers
import FlatSerialization

/// A round video message's layout as events: `display_metadata` of `documentAttributeVideo` (flag 6, layer 239), what a
/// dual round video message (both cameras, drawn at playback) plays from. What each event means is fixed, other apps
/// write and read the same: `docs/superpowers/specs/2026-12-16-video-message-display-metadata-design.md`, "What the
/// events mean". Malformed *present* metadata is represented separately from an absent attribute: a raw dual-camera
/// canvas must never be treated as an ordinary video just because its layout cannot be decoded.
public struct TelegramMediaVideoDisplayMetadata: Equatable, PostboxCoding {
    /// The official dual-video event model bounds one timeline to 1024 events.
    public static let maximumEventCount = 1024

    /// Protocol capability alone; the caller must also respect account/peer availability.
    public static var supportsOutgoingShapes: Bool {
        return Serialization().currentLayer() >= 239
    }

    /// A square in the video frame, in tenths of a pixel.
    public struct Rect: Equatable {
        public var x: Int32
        public var y: Int32
        public var w: Int32
        public var h: Int32

        public init(x: Int32, y: Int32, w: Int32, h: Int32) {
            self.x = x
            self.y = y
            self.w = w
            self.h = h
        }
    }

    public enum Shape: Int32, Equatable {
        case circle = 0
        case heart = 1
        case hexagon = 2
        case squircle = 3
    }

    public enum Data: Equatable {
        case trackMap(primary: Rect, secondary: Rect?)
        case layout(swapped: Bool, pip: Bool)
        case shape(Shape)
        case pipMove(x: Int32, y: Int32)
        case pipCorner(left: Bool, bottom: Bool)
    }

    public struct Event: Equatable {
        /// Ticks of the file's video track timescale; 0 is its first frame.
        public var pts: Int64
        public var isInstant: Bool
        public var data: Data

        public init(pts: Int64, isInstant: Bool, data: Data) {
            self.pts = pts
            self.isInstant = isInstant
            self.data = data
        }
    }

    public var events: [Event]
    /// A present but unusable timeline. There is no safe raw fallback for a dual
    /// camera canvas; playback/export callers must treat this like other shaped media.
    public let isMalformed: Bool

    public init(events: [Event]) {
        if events.isEmpty || events.count > Self.maximumEventCount {
            self = .malformed
        } else {
            self.events = events
            self.isMalformed = false
        }
    }

    private init(malformed: Bool) {
        self.events = []
        self.isMalformed = malformed
    }

    static var malformed: Self {
        return Self(malformed: true)
    }

    static func readPostboxField(_ decoder: PostboxDecoder) -> Self? {
        return decoder.decodeBoundedOptionalObjectForKey("dm", malformed: Self.malformed, decoder: Self.init(decoder:))
    }

    /// A missing, invalid, or unknown event invalidates the entire stored timeline
    /// rather than dropping layout information and accidentally exposing the raw canvas.
    public init(decoder: PostboxDecoder) {
        if !decoder.hasValidUniqueFieldSpans(maximumFieldCount: 16, maximumCollectionCount: Self.maximumEventCount) || (decoder.containsKey("invalid") && decoder.decodeOptionalBoolForKey("invalid") != false) {
            self = .malformed
            return
        }
        do {
            guard let events = try decoder.decodeBoundedObjectArrayWithCustomDecoderForKey("e", maximumCount: Self.maximumEventCount, decoder: { try Event(postboxDecoder: $0) }), !events.isEmpty else {
                self = .malformed
                return
            }
            self.init(events: events)
        } catch {
            self = .malformed
        }
    }

    public func encode(_ encoder: PostboxEncoder) {
        if self.isMalformed || self.events.isEmpty || self.events.count > Self.maximumEventCount {
            encoder.encodeBool(true, forKey: "invalid")
        } else {
            // Existing official valid event layout and key unchanged.
            encoder.encodeObjectArrayWithEncoder(self.events, forKey: "e", encoder: { event, encoder in
                event.encode(encoder)
            })
        }
    }

    /// No vector + no explicit marker means legacy/plain video. Invalid vectors
    /// and marker-bearing records retain presence, even across a disk round trip.
    init?(flatBuffersEvents count: Int32, vectorPresent: Bool = false, malformed: Bool = false, at event: (Int32) -> TelegramCore_VideoDisplayEvent?) {
        if malformed || count < 0 || count > Int32(Self.maximumEventCount) {
            self = .malformed
            return
        }
        if count == 0 {
            if vectorPresent { self = .malformed; return }
            return nil
        }
        var events: [Event] = []
        events.reserveCapacity(Int(count))
        for index in 0 ..< count {
            guard let object = event(index), let value = Event(flatBuffersObject: object) else {
                self = .malformed
                return
            }
            events.append(value)
        }
        self.init(events: events)
    }

    /// The events' offsets, for a vector of `VideoDisplayEvent` (built before the table that holds it).
    func encodeToFlatBuffers(builder: inout FlatBufferBuilder) -> Offset {
        let offsets = self.events.map { $0.encodeToFlatBuffers(builder: &builder) }
        return builder.createVector(ofOffsets: offsets, len: offsets.count)
    }
}

private enum DisplayEventKind: Int32 {
    case trackMap = 0
    case layout = 1
    case shape = 2
    case pipMove = 3
    case pipCorner = 4
}

private struct DisplayMetadataDecodingError: Error {
}

extension TelegramMediaVideoDisplayMetadata.Event {
    fileprivate init(postboxDecoder decoder: PostboxDecoder) throws {
        guard decoder.hasValidUniqueFieldSpans(maximumFieldCount: 16, maximumCollectionCount: 0),
              let pts = decoder.decodeOptionalInt64ForKey("p"),
              let isInstant = decoder.decodeOptionalBoolForKey("i"),
              let rawKind = decoder.decodeOptionalInt32ForKey("k"),
              let kind = DisplayEventKind(rawValue: rawKind) else { throw DisplayMetadataDecodingError() }
        func int(_ key: String) throws -> Int32 {
            guard let value = decoder.decodeOptionalInt32ForKey(key) else { throw DisplayMetadataDecodingError() }
            return value
        }
        func bool(_ key: String) throws -> Bool {
            guard let value = decoder.decodeOptionalBoolForKey(key) else { throw DisplayMetadataDecodingError() }
            return value
        }
        let data: TelegramMediaVideoDisplayMetadata.Data
        switch kind {
        case .trackMap:
            let primary = try TelegramMediaVideoDisplayMetadata.Rect(x: int("x"), y: int("y"), w: int("w"), h: int("h"))
            let hasSecondary = ["sx", "sy", "sw", "sh"].contains(where: decoder.containsKey)
            let secondary = hasSecondary ? try TelegramMediaVideoDisplayMetadata.Rect(x: int("sx"), y: int("sy"), w: int("sw"), h: int("sh")) : nil
            data = .trackMap(primary: primary, secondary: secondary)
        case .layout:
            data = try .layout(swapped: bool("sw"), pip: bool("pp"))
        case .shape:
            guard let shape = TelegramMediaVideoDisplayMetadata.Shape(rawValue: try int("s")) else { throw DisplayMetadataDecodingError() }
            data = .shape(shape)
        case .pipMove:
            data = try .pipMove(x: int("mx"), y: int("my"))
        case .pipCorner:
            data = try .pipCorner(left: bool("l"), bottom: bool("b"))
        }
        self.init(pts: pts, isInstant: isInstant, data: data)
    }

    fileprivate func encode(_ encoder: PostboxEncoder) {
        encoder.encodeInt64(self.pts, forKey: "p")
        encoder.encodeBool(self.isInstant, forKey: "i")
        switch self.data {
        case let .trackMap(primary, secondary):
            encoder.encodeInt32(DisplayEventKind.trackMap.rawValue, forKey: "k")
            encoder.encodeInt32(primary.x, forKey: "x")
            encoder.encodeInt32(primary.y, forKey: "y")
            encoder.encodeInt32(primary.w, forKey: "w")
            encoder.encodeInt32(primary.h, forKey: "h")
            if let secondary {
                encoder.encodeInt32(secondary.x, forKey: "sx")
                encoder.encodeInt32(secondary.y, forKey: "sy")
                encoder.encodeInt32(secondary.w, forKey: "sw")
                encoder.encodeInt32(secondary.h, forKey: "sh")
            }
        case let .layout(swapped, pip):
            encoder.encodeInt32(DisplayEventKind.layout.rawValue, forKey: "k")
            encoder.encodeBool(swapped, forKey: "sw")
            encoder.encodeBool(pip, forKey: "pp")
        case let .shape(shape):
            encoder.encodeInt32(DisplayEventKind.shape.rawValue, forKey: "k")
            encoder.encodeInt32(shape.rawValue, forKey: "s")
        case let .pipMove(x, y):
            encoder.encodeInt32(DisplayEventKind.pipMove.rawValue, forKey: "k")
            encoder.encodeInt32(x, forKey: "mx")
            encoder.encodeInt32(y, forKey: "my")
        case let .pipCorner(left, bottom):
            encoder.encodeInt32(DisplayEventKind.pipCorner.rawValue, forKey: "k")
            encoder.encodeBool(left, forKey: "l")
            encoder.encodeBool(bottom, forKey: "b")
        }
    }

    fileprivate init?(flatBuffersObject object: TelegramCore_VideoDisplayEvent) {
        guard let kind = DisplayEventKind(rawValue: object.kind) else {
            return nil
        }
        func rect(_ value: TelegramCore_VideoDisplayRect) -> TelegramMediaVideoDisplayMetadata.Rect {
            return TelegramMediaVideoDisplayMetadata.Rect(x: value.x, y: value.y, w: value.w, h: value.h)
        }
        let data: TelegramMediaVideoDisplayMetadata.Data
        switch kind {
        case .trackMap:
            guard let primary = object.primary else {
                return nil
            }
            data = .trackMap(primary: rect(primary), secondary: object.secondary.map(rect))
        case .layout:
            data = .layout(swapped: object.swapped, pip: object.pip)
        case .shape:
            guard let shape = TelegramMediaVideoDisplayMetadata.Shape(rawValue: object.shape) else {
                return nil
            }
            data = .shape(shape)
        case .pipMove:
            data = .pipMove(x: object.x, y: object.y)
        case .pipCorner:
            data = .pipCorner(left: object.isLeft, bottom: object.isBottom)
        }
        self.init(pts: object.pts, isInstant: object.isInstant, data: data)
    }

    fileprivate func encodeToFlatBuffers(builder: inout FlatBufferBuilder) -> Offset {
        func rect(_ value: TelegramMediaVideoDisplayMetadata.Rect, _ builder: inout FlatBufferBuilder) -> Offset {
            let start = TelegramCore_VideoDisplayRect.startVideoDisplayRect(&builder)
            TelegramCore_VideoDisplayRect.add(x: value.x, &builder)
            TelegramCore_VideoDisplayRect.add(y: value.y, &builder)
            TelegramCore_VideoDisplayRect.add(w: value.w, &builder)
            TelegramCore_VideoDisplayRect.add(h: value.h, &builder)
            return TelegramCore_VideoDisplayRect.endVideoDisplayRect(&builder, start: start)
        }
        var primaryOffset: Offset?
        var secondaryOffset: Offset?
        if case let .trackMap(primary, secondary) = self.data {
            primaryOffset = rect(primary, &builder)
            if let secondary {
                secondaryOffset = rect(secondary, &builder)
            }
        }
        let start = TelegramCore_VideoDisplayEvent.startVideoDisplayEvent(&builder)
        TelegramCore_VideoDisplayEvent.add(pts: self.pts, &builder)
        TelegramCore_VideoDisplayEvent.add(isInstant: self.isInstant, &builder)
        switch self.data {
        case .trackMap:
            TelegramCore_VideoDisplayEvent.add(kind: DisplayEventKind.trackMap.rawValue, &builder)
            if let primaryOffset {
                TelegramCore_VideoDisplayEvent.add(primary: primaryOffset, &builder)
            }
            if let secondaryOffset {
                TelegramCore_VideoDisplayEvent.add(secondary: secondaryOffset, &builder)
            }
        case let .layout(swapped, pip):
            TelegramCore_VideoDisplayEvent.add(kind: DisplayEventKind.layout.rawValue, &builder)
            TelegramCore_VideoDisplayEvent.add(swapped: swapped, &builder)
            TelegramCore_VideoDisplayEvent.add(pip: pip, &builder)
        case let .shape(shape):
            TelegramCore_VideoDisplayEvent.add(kind: DisplayEventKind.shape.rawValue, &builder)
            TelegramCore_VideoDisplayEvent.add(shape: shape.rawValue, &builder)
        case let .pipMove(x, y):
            TelegramCore_VideoDisplayEvent.add(kind: DisplayEventKind.pipMove.rawValue, &builder)
            TelegramCore_VideoDisplayEvent.add(x: x, &builder)
            TelegramCore_VideoDisplayEvent.add(y: y, &builder)
        case let .pipCorner(left, bottom):
            TelegramCore_VideoDisplayEvent.add(kind: DisplayEventKind.pipCorner.rawValue, &builder)
            TelegramCore_VideoDisplayEvent.add(isLeft: left, &builder)
            TelegramCore_VideoDisplayEvent.add(isBottom: bottom, &builder)
        }
        return TelegramCore_VideoDisplayEvent.endVideoDisplayEvent(&builder, start: start)
    }
}

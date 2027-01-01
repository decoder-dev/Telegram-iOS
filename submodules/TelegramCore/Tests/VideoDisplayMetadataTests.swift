import XCTest
import Postbox
import FlatBuffers
// The flatc-generated TelegramCore_* types live in this module, not in TelegramCore.
import FlatSerialization
import TelegramApi
@testable import TelegramCore

/// Layer 239's `display_metadata` of `documentAttributeVideo` (flag 6): a round video message's layout as events. It
/// must survive the wire both ways and both stores, and a video stored before it existed must still read.
final class VideoDisplayMetadataTests: XCTestCase {
    private typealias Metadata = TelegramMediaVideoDisplayMetadata

    /// One event of every kind (the design's worked example, timescale 600).
    private let sample = TelegramMediaVideoDisplayMetadata(events: [
        .init(pts: 0, isInstant: true, data: .trackMap(primary: .init(x: 480, y: 480, w: 4800, h: 4800), secondary: .init(x: 5987, y: 227, w: 2267, h: 2267))),
        .init(pts: 0, isInstant: true, data: .layout(swapped: false, pip: true)),
        .init(pts: 0, isInstant: true, data: .shape(.circle)),
        .init(pts: 0, isInstant: true, data: .pipCorner(left: false, bottom: false)),
        .init(pts: 1200, isInstant: false, data: .layout(swapped: true, pip: true)),
        .init(pts: 1280, isInstant: true, data: .trackMap(primary: .init(x: 5987, y: 227, w: 2267, h: 2267), secondary: .init(x: 480, y: 480, w: 4800, h: 4800))),
        .init(pts: 1800, isInstant: false, data: .shape(.heart)),
        .init(pts: 2400, isInstant: false, data: .pipMove(x: 4224, y: 1536)),
        .init(pts: 2700, isInstant: false, data: .pipMove(x: 1210, y: 4290)),
        .init(pts: 2700, isInstant: false, data: .pipCorner(left: true, bottom: true)),
        .init(pts: 3000, isInstant: true, data: .shape(.hexagon)),
        .init(pts: 3100, isInstant: false, data: .shape(.squircle)),
        .init(pts: 3200, isInstant: false, data: .trackMap(primary: .init(x: 480, y: 480, w: 4800, h: 4800), secondary: nil))
    ])

    private func video(_ displayMetadata: TelegramMediaVideoDisplayMetadata?) -> TelegramMediaFileAttribute {
        return .Video(duration: 5.0, size: PixelDimensions(width: 848, height: 848), flags: [.instantRoundVideo], preloadSize: nil, coverTime: nil, videoCodec: nil, displayMetadata: displayMetadata)
    }

    private func displayMetadata(_ attribute: TelegramMediaFileAttribute?) -> TelegramMediaVideoDisplayMetadata? {
        guard case let .Video(_, _, _, _, _, _, displayMetadata) = attribute else {
            return nil
        }
        return displayMetadata
    }

    /// Serialized as the upload sends it, parsed as an incoming document reads it.
    private func wireRoundTrip(_ attribute: Api.DocumentAttribute) -> TelegramMediaFileAttribute? {
        let buffer = Buffer()
        attribute.serialize(buffer, true)
        guard let parsed = Api.parse(buffer) as? Api.DocumentAttribute else {
            return nil
        }
        return telegramMediaFileAttributesFromApiAttributes([parsed]).first
    }

    private func uploadedFlags(_ attribute: TelegramMediaFileAttribute) -> Int32? {
        guard case let .documentAttributeVideo(data) = inputDocumentAttributesFromFileAttributes([attribute], apiLayer: 239).first else {
            return nil
        }
        return data.flags
    }

    private func postboxRoundTrip(_ attribute: TelegramMediaFileAttribute) -> TelegramMediaFileAttribute {
        let encoder = PostboxEncoder()
        attribute.encode(encoder)
        return TelegramMediaFileAttribute(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))
    }

    private func flatBuffersRoundTrip(_ attribute: TelegramMediaFileAttribute) throws -> TelegramMediaFileAttribute {
        var builder = FlatBufferBuilder(initialSize: 1024)
        let offset = attribute.encodeToFlatBuffers(builder: &builder)
        builder.finish(offset: offset)
        var byteBuffer = ByteBuffer(data: builder.data)
        let object: TelegramCore_TelegramMediaFileAttribute = FlatBuffers_getRoot(byteBuffer: &byteBuffer)
        return try TelegramMediaFileAttribute(flatBuffersObject: object)
    }

    // MARK: - The wire

    func testApiRoundTrip() throws {
        let uploaded = try XCTUnwrap(inputDocumentAttributesFromFileAttributes([self.video(self.sample)], apiLayer: 239).first)
        let received = self.wireRoundTrip(uploaded)
        XCTAssertEqual(self.displayMetadata(received), self.sample)
        guard case let .Video(_, size, flags, _, _, _, _) = received else {
            return XCTFail("not a video: \(String(describing: received))")
        }
        XCTAssertTrue(flags.contains(.instantRoundVideo))
        XCTAssertEqual(size, PixelDimensions(width: 848, height: 848))
    }

    func testUploadSetsFlagSix() {
        XCTAssertEqual(self.uploadedFlags(self.video(self.sample)).map { $0 & (1 << 6) }, 1 << 6)
        XCTAssertEqual(self.uploadedFlags(self.video(nil)).map { $0 & (1 << 6) }, 0)
    }

    func testEmptyReceivedListPreservesUnsafePresence() throws {
        let incoming = Api.DocumentAttribute.documentAttributeVideo(.init(flags: (1 << 0) | (1 << 6), duration: 5.0, w: 848, h: 848, preloadPrefixSize: nil, videoStartTs: nil, videoCodec: nil, displayMetadata: .videoMessageDisplayMetadata(.init(events: []))))
        let received = self.wireRoundTrip(incoming)
        XCTAssertNotNil(received)
        XCTAssertEqual(self.displayMetadata(received)?.isMalformed, true)
        XCTAssertFalse(canUploadVideoDisplayMetadata([self.video(TelegramMediaVideoDisplayMetadata(events: []))], isSecretChat: false, apiLayer: 239))
        XCTAssertFalse(canUploadVideoDisplayMetadata([try XCTUnwrap(received)], isSecretChat: false, apiLayer: 239))
    }

    // MARK: - The stores

    func testPostboxRoundTrip() {
        XCTAssertEqual(self.postboxRoundTrip(self.video(self.sample)), self.video(self.sample))
        XCTAssertEqual(self.postboxRoundTrip(self.video(nil)), self.video(nil))
    }

    func testFlatBuffersRoundTrip() throws {
        XCTAssertEqual(try self.flatBuffersRoundTrip(self.video(self.sample)), self.video(self.sample))
        XCTAssertEqual(try self.flatBuffersRoundTrip(self.video(nil)), self.video(nil))
    }

    /// A video stored before the field existed: exactly the keys the old encoder wrote, and a FlatBuffers table
    /// without field 7.
    func testOldStoredVideoReadsNil() throws {
        let encoder = PostboxEncoder()
        encoder.encodeInt32(4, forKey: "t")
        encoder.encodeDouble(5.0, forKey: "dur")
        encoder.encodeInt32(848, forKey: "w")
        encoder.encodeInt32(848, forKey: "h")
        encoder.encodeInt32(TelegramMediaVideoFlags.instantRoundVideo.rawValue, forKey: "f")
        encoder.encodeNil(forKey: "prs")
        encoder.encodeNil(forKey: "ct")
        encoder.encodeNil(forKey: "vc")
        let fromPostbox = TelegramMediaFileAttribute(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))
        XCTAssertEqual(fromPostbox, self.video(nil))

        var builder = FlatBufferBuilder(initialSize: 1024)
        let start = TelegramCore_TelegramMediaFileAttribute_Video.startTelegramMediaFileAttribute_Video(&builder)
        TelegramCore_TelegramMediaFileAttribute_Video.add(duration: 5.0, &builder)
        TelegramCore_TelegramMediaFileAttribute_Video.add(width: 848, &builder)
        TelegramCore_TelegramMediaFileAttribute_Video.add(height: 848, &builder)
        TelegramCore_TelegramMediaFileAttribute_Video.add(flags: TelegramMediaVideoFlags.instantRoundVideo.rawValue, &builder)
        // No add(displayMetadata:): an old record.
        let value = TelegramCore_TelegramMediaFileAttribute_Video.endTelegramMediaFileAttribute_Video(&builder, start: start)
        let offset = TelegramCore_TelegramMediaFileAttribute.createTelegramMediaFileAttribute(&builder, valueType: .telegrammediafileattributeVideo, valueOffset: value)
        builder.finish(offset: offset)
        var byteBuffer = ByteBuffer(data: builder.data)
        let object: TelegramCore_TelegramMediaFileAttribute = FlatBuffers_getRoot(byteBuffer: &byteBuffer)
        XCTAssertEqual(try TelegramMediaFileAttribute(flatBuffersObject: object), self.video(nil))
    }

    func testProtocolLayerAndSecretChatUploadGuard() throws {
        let plain = self.video(nil)
        let shaped = self.video(self.sample)
        XCTAssertTrue(canUploadVideoDisplayMetadata([plain], isSecretChat: true, apiLayer: 236))
        XCTAssertFalse(canUploadVideoDisplayMetadata([shaped], isSecretChat: false, apiLayer: 236))
        XCTAssertFalse(canUploadVideoDisplayMetadata([shaped], isSecretChat: true, apiLayer: 239))
        XCTAssertTrue(canUploadVideoDisplayMetadata([shaped], isSecretChat: false, apiLayer: 239))
        XCTAssertFalse(canUploadVideoDisplayMetadata([.Video(duration: 5.0, size: PixelDimensions(width: 848, height: 848), flags: [], preloadSize: nil, coverTime: nil, videoCodec: nil, displayMetadata: self.sample)], isSecretChat: false, apiLayer: 239))
        let oversized = self.video(Metadata(events: Array(repeating: self.sample.events[0], count: Metadata.maximumEventCount + 1)))
        XCTAssertFalse(canUploadVideoDisplayMetadata([oversized], isSecretChat: false, apiLayer: 239))
    }

    func testOldLayerUsesLegacyConstructorWithoutBitSix() throws {
        let old = try XCTUnwrap(inputDocumentAttributesFromFileAttributes([self.video(nil)], apiLayer: 236).first)
        guard case let .documentAttributeVideoLegacy(data) = old else {
            return XCTFail("Layer 236 must keep its original video constructor")
        }
        XCTAssertEqual(data.flags & (1 << 6), 0)
        XCTAssertEqual(self.wireRoundTrip(old), self.video(nil))
        let new = try XCTUnwrap(inputDocumentAttributesFromFileAttributes([self.video(nil)], apiLayer: 239).first)
        guard case let .documentAttributeVideo(data) = new else {
            return XCTFail("Layer 239 must use the new constructor even without metadata")
        }
        XCTAssertEqual(data.flags & (1 << 6), 0)
        XCTAssertNil(data.displayMetadata)
        XCTAssertEqual(self.wireRoundTrip(new), self.video(nil))
    }

    func testUnknownStoredEventInvalidatesTimeline() {
        let encoder = PostboxEncoder()
        encoder.encodeObjectArrayWithEncoder([0, 99], forKey: "e", encoder: { index, inner in
            inner.encodeInt64(0, forKey: "p")
            inner.encodeBool(true, forKey: "i")
            inner.encodeInt32(Int32(index), forKey: "k")
        })
        let metadata = Metadata(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))
        XCTAssertTrue(metadata.events.isEmpty)
        XCTAssertTrue(metadata.isMalformed)
        XCTAssertEqual(self.postboxRoundTrip(self.video(metadata)), self.video(metadata))
        XCTAssertEqual(try? self.flatBuffersRoundTrip(self.video(metadata)), self.video(metadata))
    }

    func testOversizedStoredTimelineDoesNotDecode() throws {
        let encoder = PostboxEncoder()
        encoder.encodeObjectArrayWithEncoder(Array(repeating: 0, count: Metadata.maximumEventCount + 1), forKey: "e", encoder: { _, inner in
            inner.encodeInt32(0, forKey: "k")
        })
        let decoded = Metadata(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))
        XCTAssertTrue(decoded.isMalformed)
        XCTAssertTrue(decoded.events.isEmpty)
        guard case let .videoMessageDisplayMetadata(data) = self.sample.apiDisplayMetadata else {
            return XCTFail("Expected sample vector")
        }
        let oversizedEvents = Array(repeating: data.events[0], count: Metadata.maximumEventCount + 1)
        let incoming = Api.DocumentAttribute.documentAttributeVideo(.init(flags: (1 << 0) | (1 << 6), duration: 5, w: 848, h: 848, preloadPrefixSize: nil, videoStartTs: nil, videoCodec: nil, displayMetadata: .videoMessageDisplayMetadata(.init(events: oversizedEvents))))
        XCTAssertEqual(self.displayMetadata(self.wireRoundTrip(incoming))?.isMalformed, true)
        XCTAssertEqual(Metadata(flatBuffersEvents: Int32(Metadata.maximumEventCount + 1), at: { _ in
            XCTFail("Must reject count before reading any element")
            return nil
        })?.isMalformed, true)
        XCTAssertEqual(self.postboxRoundTrip(self.video(decoded)), self.video(decoded))
        XCTAssertEqual(try self.flatBuffersRoundTrip(self.video(decoded)), self.video(decoded))
    }

    func testPresentZeroLengthFlatVectorWithoutPrivateMarkerStaysMalformed() throws {
        var builder = FlatBufferBuilder(initialSize: 128)
        let zero = builder.createVector(ofOffsets: [Offset](), len: 0)
        let value = TelegramCore_TelegramMediaFileAttribute_Video.createTelegramMediaFileAttribute_Video(&builder, displayMetadataVectorOffset: zero)
        let root = TelegramCore_TelegramMediaFileAttribute.createTelegramMediaFileAttribute(&builder, valueType: .telegrammediafileattributeVideo, valueOffset: value)
        builder.finish(offset: root)
        var bytes = ByteBuffer(data: builder.data)
        let table: TelegramCore_TelegramMediaFileAttribute = try getCheckedRoot(byteBuffer: &bytes)
        let raw = try XCTUnwrap(table.value(type: TelegramCore_TelegramMediaFileAttribute_Video.self))
        XCTAssertTrue(raw.hasDisplayMetadata)
        XCTAssertEqual(raw.displayMetadataCount, 0)
        XCTAssertFalse(raw.displayMetadataIsMalformed)
        let attribute = try TelegramMediaFileAttribute(flatBuffersObject: table)
        XCTAssertEqual(self.displayMetadata(attribute)?.isMalformed, true)
        XCTAssertEqual(self.displayMetadata(try self.flatBuffersRoundTrip(self.postboxRoundTrip(attribute)))?.isMalformed, true)
    }

    func testWrongTypeMetadataFieldAndPartialReferenceRemainBlocked() throws {
        let encoder = PostboxEncoder()
        encoder.encodeInt32(4, forKey: "t")
        encoder.encodeInt32(1, forKey: "f")
        encoder.encodeInt32(0, forKey: "dm")
        let attribute = TelegramMediaFileAttribute(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))
        XCTAssertEqual(self.displayMetadata(attribute)?.isMalformed, true)
        let file = TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 1), partialReference: nil, resource: LocalFileMediaResource(fileId: 1), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil, attributes: [attribute], alternativeRepresentations: [])
        let retained = try XCTUnwrap(file.withUpdatedPartialReference(.savedGif).attributes.first)
        XCTAssertEqual(self.displayMetadata(try self.flatBuffersRoundTrip(self.postboxRoundTrip(retained)))?.isMalformed, true)
        XCTAssertFalse(canUploadVideoDisplayMetadata([retained], isSecretChat: false, apiLayer: 240))
    }

    func testPresentEventMissingMandatoryFieldsIsMalformed() {
        for kind: Int32 in 0 ... 4 {
            let encoder = PostboxEncoder()
            encoder.encodeObjectArrayWithEncoder([kind], forKey: "e", encoder: { kind, inner in
                inner.encodeInt64(0, forKey: "p")
                inner.encodeBool(false, forKey: "i")
                inner.encodeInt32(kind, forKey: "k")
            })
            let value = Metadata(decoder: PostboxDecoder(buffer: MemoryBuffer(data: encoder.makeData())))
            XCTAssertTrue(value.isMalformed)
        }
    }

    func testInconsistentVideoFlagAndAmbiguousDuplicateVideoAreNotUploadable() throws {
        let flagSix: Int32 = 1 << 6
        let broken = Api.DocumentAttribute.documentAttributeVideo(.init(flags: flagSix | 1, duration: 1, w: 480, h: 480, preloadPrefixSize: nil, videoStartTs: nil, videoCodec: nil, displayMetadata: nil))
        let attribute = try XCTUnwrap(telegramMediaFileAttributesFromApiAttributes([broken]).first)
        XCTAssertEqual(self.displayMetadata(attribute)?.isMalformed, true)
        let shaped = self.video(self.sample)
        for layer: UInt in [236, 239, 240] {
            XCTAssertFalse(canUploadVideoDisplayMetadata([shaped, self.video(nil)], isSecretChat: false, apiLayer: layer))
            XCTAssertFalse(canUploadVideoDisplayMetadata([self.video(nil), shaped], isSecretChat: false, apiLayer: layer))
            XCTAssertFalse(canUploadVideoDisplayMetadata([shaped], isSecretChat: true, apiLayer: layer))
        }
        let current = try XCTUnwrap(inputDocumentAttributesFromFileAttributes([shaped], apiLayer: 240).first)
        XCTAssertEqual(self.displayMetadata(self.wireRoundTrip(current)), self.sample)
    }

    func testPackedVideoCannotBeReclassifiedAsGifOrSendWithOnlyInheritedLayout() {
        let plain = self.video(nil)
        let packed = self.video(self.sample)
        for conflict: TelegramMediaFileAttribute in [.Animated, .Audio(isVoice: false, duration: 1, title: nil, performer: nil, waveform: nil), .Sticker(displayText: "", packReference: nil, maskData: nil), .CustomEmoji(isPremium: false, isSingleColor: false, alt: "", packReference: nil)] {
            XCTAssertFalse(canUploadVideoDisplayMetadata([conflict, packed], isSecretChat: false, apiLayer: 240))
            XCTAssertTrue(canUploadVideoDisplayMetadata([conflict, plain], isSecretChat: false, apiLayer: 240))
        }
        func file(_ attrs: [TelegramMediaFileAttribute], _ alts: [TelegramMediaFile] = []) -> TelegramMediaFile {
            TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 1), partialReference: nil, resource: EmptyMediaResource(), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil, attributes: attrs, alternativeRepresentations: alts)
        }
        XCTAssertFalse(canUploadVideoFile(file([plain], [file([packed])]), isSecretChat: false, apiLayer: 240))
        XCTAssertTrue(canUploadVideoFile(file([packed]), isSecretChat: false, apiLayer: 240))
        XCTAssertFalse(canUploadVideoFile(file([packed]), isSecretChat: true, apiLayer: 240))
        XCTAssertFalse(canUploadVideoFile(file([packed]), isSecretChat: false, apiLayer: 236))
        XCTAssertTrue(canUploadVideoFile(file([plain]), isSecretChat: true, apiLayer: 236))
    }

    func testDuplicateNestedKeysAndOversizedFieldHeadersDoNotCreateAPlainOrValidLayout() throws {
        let contradictory = PostboxEncoder()
        contradictory.encodeObjectArrayWithEncoder([0], forKey: "e", encoder: { _, event in
            event.encodeInt64(0, forKey: "p")
            event.encodeBool(false, forKey: "i")
            event.encodeInt32(2, forKey: "k")
            event.encodeInt32(1, forKey: "s")
            event.encodeInt32(Int32.max, forKey: "s")
        })
        let metadata = Metadata(decoder: PostboxDecoder(buffer: MemoryBuffer(data: contradictory.makeData())))
        XCTAssertTrue(metadata.isMalformed)
        XCTAssertEqual(self.displayMetadata(self.postboxRoundTrip(self.video(metadata)))?.isMalformed, true)
        XCTAssertEqual(self.displayMetadata(try self.flatBuffersRoundTrip(self.video(metadata)))?.isMalformed, true)

        let oversized = PostboxEncoder()
        oversized.encodeInt32Array(Array(repeating: 0, count: Metadata.maximumEventCount + 1), forKey: "oversized")
        XCTAssertFalse(PostboxDecoder(buffer: MemoryBuffer(data: oversized.makeData())).hasValidUniqueFieldSpans(maximumFieldCount: 16, maximumCollectionCount: Metadata.maximumEventCount))
    }

}

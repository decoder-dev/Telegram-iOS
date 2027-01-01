import XCTest
import Postbox
import FlatBuffers
import FlatSerialization
@testable import TelegramCore

final class VideoRawExportPolicyTests: XCTestCase {
    private func attr(_ metadata: TelegramMediaVideoDisplayMetadata?, round: Bool = true) -> TelegramMediaFileAttribute {
        .Video(duration: 1.0, size: PixelDimensions(width: 384, height: 384), flags: round ? [.instantRoundVideo] : [], preloadSize: nil, coverTime: nil, videoCodec: nil, displayMetadata: metadata)
    }
    private func file(_ attrs: [TelegramMediaFileAttribute], alternatives: [TelegramMediaFile] = [], partial: PartialMediaReference? = nil) -> TelegramMediaFile {
        TelegramMediaFile(fileId: MediaId(namespace: Namespaces.Media.LocalFile, id: 1), partialReference: partial, resource: EmptyMediaResource(), previewRepresentations: [], videoThumbnails: [], immediateThumbnailData: nil, mimeType: "video/mp4", size: nil, attributes: attrs, alternativeRepresentations: alternatives)
    }
    private func message(_ attrs: [MessageAttribute], media: [Media]) -> Message {
        let peer = PeerId(namespace: Namespaces.Peer.CloudUser, id: PeerId.Id._internalFromInt64Value(1))
        return Message(stableId: 1, stableVersion: 0, id: MessageId(peerId: peer, namespace: Namespaces.Message.Local, id: 1), globallyUniqueId: nil, groupingKey: nil, groupInfo: nil, threadId: nil, timestamp: 1, flags: [], tags: [], globalTags: [], localTags: [], customTags: [], forwardInfo: nil, author: nil, text: "", attributes: attrs, media: media, peers: SimpleDictionary(), associatedMessages: SimpleDictionary(), associatedMessageIds: [], associatedMedia: [:], associatedThreadInfo: nil, associatedStories: [:])
    }
    func testMetadataPresenceNotRoundFlagOrSuccessfulParsingIsBoundary() {
        XCTAssertFalse(VideoRawExportPolicy.requiresComposition(file([attr(nil)])))
        XCTAssertFalse(VideoRawExportPolicy.requiresComposition(file([attr(nil, round: false)])))
        for metadata in [TelegramMediaVideoDisplayMetadata(events: []), .malformed, .init(events: [.init(pts: 0, isInstant: true, data: .shape(.heart))])] {
            XCTAssertTrue(VideoRawExportPolicy.requiresComposition(file([attr(nil), attr(metadata, round: false)])))
        }
    }
    func testNestedQualityAndPairedPhotoNeverExposeRawMovieOrStill() {
        let bad = file([attr(.init(events: []))])
        XCTAssertTrue(VideoRawExportPolicy.requiresComposition(file([], alternatives: [file([], alternatives: [bad])])))
        XCTAssertFalse(VideoRawExportPolicy.requiresComposition(file([], alternatives: [file([attr(nil)])])))
        let live = TelegramMediaImage(imageId: MediaId(namespace: Namespaces.Media.LocalImage, id: 2), representations: [], immediateThumbnailData: nil, reference: nil, partialReference: nil, flags: [], video: bad)
        XCTAssertTrue(VideoRawExportPolicy.requiresComposition(live))
        XCTAssertTrue(VideoRawExportPolicy.requiresComposition(TelegramMediaPaidContent(amount: 1, extendedMedia: [.full(media: live)])))
    }
    func testStrippedQualityRetainsParentAndRoundTripsBothCodecsEvenForLocalMessage() throws {
        let ordinary = file([attr(nil)])
        let legacy = message([DerivedDataMessageAttribute(data: ["dualRoundVideo": CodableEntry(data: Data([0xff]))])], media: [ordinary])
        let marked = MessageReference(legacy)
        XCTAssertNil(marked.id)
        XCTAssertTrue(VideoRawExportPolicy.requiresComposition(legacy))
        XCTAssertTrue(VideoRawExportPolicy.requiresComposition(AnyMediaReference.message(message: marked, media: ordinary)))
        let postbox = PostboxEncoder()
        marked.encode(postbox)
        XCTAssertTrue(MessageReference(decoder: PostboxDecoder(buffer: MemoryBuffer(data: postbox.makeData()))).requiresCompositionForRawExport)
        var builder = FlatBufferBuilder(initialSize: 256)
        let offset = PartialMediaReference.message(message: marked).encodeToFlatBuffers(builder: &builder)
        builder.finish(offset: offset)
        var bytes = ByteBuffer(data: builder.data)
        let obj: TelegramCore_PartialMediaReference = FlatBuffers_getRoot(byteBuffer: &bytes)
        let decoded = try XCTUnwrap(try PartialMediaReference(flatBuffersObject: obj))
        XCTAssertTrue(VideoRawExportPolicy.requiresComposition(file([attr(nil)], partial: decoded)))
        XCTAssertFalse(VideoRawExportPolicy.requiresComposition(message([DerivedDataMessageAttribute(data: ["unrelated": CodableEntry(data: Data())])], media: [ordinary])))
    }
}

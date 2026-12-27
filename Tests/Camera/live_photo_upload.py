"""Check Live Photo export routing, cloud references, wire bits and redacted errors."""
from pathlib import Path
import tempfile
import subprocess

root = Path(__file__).resolve().parents[2] / "submodules"
fetch = (root / "TelegramUI/Components/Resources/FetchVideoMediaResource/Sources/FetchVideoMediaResource.swift").read_text()
send = (root / "TelegramCore/Sources/PendingMessages/PendingMessageUploadedContent.swift").read_text()
scheme = (root / "TelegramApi/swift_scheme.tl").read_text()


def swift(source, name):
    start = source.index("func " + name + "(")
    return source[start:source.index("\n}", start) + 2] + "\n"


photo = next(line for line in scheme.splitlines() if line.startswith("inputMediaPhoto#"))
assert all(bit in photo for bit in ("ttl_seconds:flags.0?", "spoiler:flags.1?", "video:flags.2?"))
assert "if isStory || pairedClip" in fetch
assert "if pairedClip {\n                configuration.useStreamingWriter = false" in fetch
assert "mediaImage.video.flatMap(livePhotoInputDocument) ?? video" in send
assert "image.video == nil || pairedVideo != nil" in send
assert "photoVideo != nil && !isGrouped" not in send
code = """
import Foundation
struct MTRpcError { let errorCode: Int32; let errorDescription: String }
struct CloudDocumentMediaResource { let fileId, accessHash: Int64; let fileReference: Data? }
struct TelegramMediaFile { let resource: Any }
struct Buffer { let data: Data }
enum Api {
    struct Reference { let id, accessHash: Int64; let fileReference: Buffer }
    enum InputDocument { case inputDocument(Reference) }
}
"""
code += swift(fetch, "isLivePhotoVideoExport")
for helper in ["livePhotoRPCFailure", "livePhotoInputDocument", "cloudPhotoFlags"]:
    code += swift(send, helper)
code += """
let path = "/data/convertedLivePhotos/clip.mp4"
precondition(isLivePhotoVideoExport(paths:[path], isStory:false))
precondition(!isLivePhotoVideoExport(paths:[path], isStory:true))
for paths in [[], [path,path], ["/data/convertedLivePhotos-old/clip.mp4"], ["/data/clip.mp4"]] {
    precondition(!isLivePhotoVideoExport(paths:paths, isStory:false))
}
for flags: Int32 in 0..<8 {
    precondition(cloudPhotoFlags(hasVideo:flags & 4 != 0, spoiler:flags & 2 != 0, ttl:flags & 1 == 0 ? nil : 60) == flags)
}
let file = TelegramMediaFile(resource:CloudDocumentMediaResource(fileId:42, accessHash:731, fileReference:Data([1,2])))
guard case let .inputDocument(ref)? = livePhotoInputDocument(file) else { fatalError() }
precondition(ref.id == 42 && ref.accessHash == 731 && ref.fileReference.data == Data([1,2]))
precondition(livePhotoInputDocument(TelegramMediaFile(resource:CloudDocumentMediaResource(fileId:42, accessHash:731, fileReference:nil))) == nil)
precondition(livePhotoInputDocument(TelegramMediaFile(resource:"local")) == nil)
precondition(livePhotoRPCFailure(MTRpcError(errorCode:400, errorDescription:"MEDIA_INVALID")) == "MEDIA_INVALID")
precondition(livePhotoRPCFailure(MTRpcError(errorCode:400, errorDescription:"private data")) == "RPC 400")
print("Live Photo: 6 routes, 8 wire flags, 3 resource variants and 2 redaction cases passed")
"""
with tempfile.TemporaryDirectory() as tmp:
    path = Path(tmp) / "main.swift"
    path.write_text(code)
    subprocess.run(["swiftc", "-warnings-as-errors", str(path), "-o", tmp + "/check"], check=True)
    subprocess.run([tmp + "/check"], check=True)

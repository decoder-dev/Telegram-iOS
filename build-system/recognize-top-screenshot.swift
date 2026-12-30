// Native macOS Vision read-only OCR of the top of a disposable simulator PNG.
// No device preferences, UI or notifications are changed.
import Foundation
import CoreGraphics
import ImageIO
import Vision

guard CommandLine.arguments.count == 2,
      let source = CGImageSourceCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, nil),
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
    fputs("Unable to read native screenshot\n", stderr)
    exit(1)
}
do {
    let request = VNRecognizeTextRequest()
    request.recognitionLevel = .accurate
    request.regionOfInterest = CGRect(x: 0.0, y: 0.78, width: 1.0, height: 0.22)
    let supported = try request.supportedRecognitionLanguages()
    let languages = ["en-US", "ru-RU"].filter { supported.contains($0) }
    if !languages.isEmpty {
        request.recognitionLanguages = languages
    }
    try VNImageRequestHandler(cgImage: image, options: [:]).perform([request])
    let texts = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
    let evidence: [String: Any] = ["texts": texts, "languages": languages]
    let output = try JSONSerialization.data(withJSONObject: evidence, options: [.sortedKeys])
    FileHandle.standardOutput.write(output)
    FileHandle.standardOutput.write(Data("\n".utf8))
} catch {
    fputs("Native Vision OCR unavailable: \(error)\n", stderr)
    exit(1)
}

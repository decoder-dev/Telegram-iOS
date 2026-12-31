// Native Apple Vision text observation for the disposable simulator screenshot.
import Foundation
import Vision

guard CommandLine.arguments.count == 2 else { fatalError("Expected native screenshot path") }
let request = VNRecognizeTextRequest()
request.recognitionLevel = .accurate
request.recognitionLanguages = ["en-US"]
request.usesLanguageCorrection = false
let image = VNImageRequestHandler(url: URL(fileURLWithPath: CommandLine.arguments[1]), options: [:])
try image.perform([request])
let observations: [[String: Any]] = (request.results ?? []).compactMap { observation in
    guard let candidate = observation.topCandidates(1).first else { return nil }
    let rect = observation.boundingBox
    // Vision is bottom-origin; AX and PNG coordinates are top-origin.
    return ["text": candidate.string,
            "box": [Double(rect.minX), Double(1.0 - rect.maxY), Double(rect.width), Double(rect.height)]]
}
let data = try JSONSerialization.data(withJSONObject: observations, options: [.sortedKeys])
FileHandle.standardOutput.write(data)

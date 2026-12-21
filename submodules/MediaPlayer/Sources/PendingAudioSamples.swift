import Foundation

/// One interleaved 16-bit stereo PCM frame, owned by the decoder queue.
/// Keep the unread suffix here when the frame is larger than the space in the ring.
struct PendingAudioSamples {
    static let bytesPerFrame = 4
    private let data: Data
    private var offset = 0
    private(set) var nextSampleIndex: Int64

    init?(data: Data, sampleIndex: Int64) {
        guard !data.isEmpty, data.count.isMultiple(of: Self.bytesPerFrame),
              !sampleIndex.addingReportingOverflow(Int64(data.count / Self.bytesPerFrame)).overflow else {
            return nil
        }
        self.data = data
        self.nextSampleIndex = sampleIndex
    }

    var isEmpty: Bool {
        return self.offset == self.data.count
    }

    /// Called with the ring already locked. Advance only after a successful write.
    mutating func drain(capacity: Int, write: (UnsafeRawPointer, Int) -> Bool) -> Bool {
        let frames = min(self.data.count - self.offset, capacity) / Self.bytesPerFrame
        guard frames > 0 else {
            return false
        }
        let count = frames * Self.bytesPerFrame
        let written = self.data.withUnsafeBytes { bytes -> Bool in
            guard let base = bytes.baseAddress else {
                return false
            }
            return write(base.advanced(by: self.offset), count)
        }
        if written {
            self.offset += count
            self.nextSampleIndex += Int64(frames)
        }
        return written
    }
}

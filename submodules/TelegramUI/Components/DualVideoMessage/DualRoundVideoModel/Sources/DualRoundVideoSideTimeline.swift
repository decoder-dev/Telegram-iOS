import Foundation

/// The side track read back: which camera is on the left (the main side) from each sample's time on. Its times are the
/// trading frames' own presentation times, so a frame's side is looked up at that frame's time, never at a clock.
public struct DualRoundVideoSideTimeline: Equatable {
    public struct Sample: Equatable {
        public var time: Double
        public var left: DualCameraPosition

        public init(time: Double, left: DualCameraPosition) {
            self.time = time
            self.left = left
        }
    }

    /// Ascending by time.
    public var samples: [Sample]

    public init(samples: [Sample]) {
        self.samples = samples
    }

    /// How far a frame's time may sit below its sample's and still be that sample's frame: the rounding between the
    /// file's timescales. Trades land on frames at least a 60 fps frame (16 ms) apart, so it never reaches the frame
    /// before.
    public static let timeTolerance: Double = 0.004

    /// The camera on the left at the frame shown at `frameTime`: the last sample at or before it (within
    /// `timeTolerance`); before the first sample, the first's; nil without samples.
    public func left(at frameTime: Double) -> DualCameraPosition? {
        guard let first = self.samples.first else {
            return nil
        }
        // A remote timeline can contain 1,024 events. Keep each decoded-frame lookup logarithmic.
        let bound = frameTime + Self.timeTolerance
        var low = 0
        var high = self.samples.count
        while low < high {
            let mid = low + (high - low) / 2
            if self.samples[mid].time <= bound { low = mid + 1 } else { high = mid }
        }
        return low == 0 ? first.left : self.samples[low - 1].left
    }

    /// The side track's sample value for `camera`.
    public static func encode(_ camera: DualCameraPosition) -> String {
        switch camera {
        case .front:
            return "front"
        case .back:
            return "back"
        }
    }

    public static func decode(_ value: String) -> DualCameraPosition? {
        switch value {
        case "front":
            return .front
        case "back":
            return .back
        default:
            return nil
        }
    }
}

import Foundation
import UIKit
import MetricKit
import MachO
// Explicit, for `malloc_zone_statistics` and the `mach_header` layouts: neither Foundation nor
// MachO promises to re-export the C library, and this file is the only Swift in the tree that
// reaches for either.
import Darwin
import Network
import TelegramCore
import Display
import ChatListUI

/// Thermal and CPU telemetry.
///
/// The app previously had no way to answer "what is hot" from inside itself: two `OSSignposter`
/// instances in the entire tree, no MetricKit subscriber, and no thermal-state observer. Every
/// diagnosis of a heat report therefore required Instruments attached to a device, which is not
/// something a user can provide. This records the two signals that need no tooling to collect.
///
/// Nothing here throttles or changes behaviour — it only observes. Deciding what work to shed
/// when the device is hot requires knowing what that work costs, which is what this is for.
public enum ForkPerformanceTelemetry {
    private static var installed = false

    /// Latest observed thermal state. Readable synchronously so a future throttling decision does
    /// not have to hop a queue on a layout path. Updated on the main queue only.
    public static private(set) var thermalState: ProcessInfo.ThermalState = .nominal

    /// Whether the system considers the device thermally stressed. `.serious` is the first level
    /// at which iOS itself starts reducing performance, so it is the right threshold for the app
    /// to start shedding optional work rather than waiting for `.critical`.
    public static var isThermallyStressed: Bool {
        switch self.thermalState {
        case .serious, .critical:
            return true
        default:
            return false
        }
    }

    private static var metricSubscriber: ForkMetricSubscriber?

    /// Call once, at launch. Safe to call again — later calls do nothing.
    public static func install() {
        guard !self.installed else {
            return
        }
        self.installed = true
        // A `static let` is initialised on first use, and the first use of this one was the first
        // heartbeat line, so every process reported its uptime from then: "uptime=0s" a minute in,
        // or eight minutes in for a launch into the background (device log, 9 Nov 03:06). Pin it
        // to launch.
        _ = self.installedAt

        self.thermalState = ProcessInfo.processInfo.thermalState
        Logger.shared.log("Perf", "thermal state at launch: \(ForkPerformanceTelemetry.describe(self.thermalState))")

        self.logLoadedImages()

        // Process-lifetime observer, deliberately never removed.
        NotificationCenter.default.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil,
            queue: .main,
            using: { _ in
                let updated = ProcessInfo.processInfo.thermalState
                guard updated != self.thermalState else {
                    return
                }
                let previous = self.thermalState
                self.thermalState = updated
                Logger.shared.log("Perf", "thermal state \(ForkPerformanceTelemetry.describe(previous)) -> \(ForkPerformanceTelemetry.describe(updated))")
            }
        )

        // MetricKit delivers at most one payload per day, aggregated by the system, and only on
        // a real device — it is silent in the simulator. This is the only signal here that comes
        // back from users rather than from a developer's desk.
        let subscriber = ForkMetricSubscriber()
        self.metricSubscriber = subscriber
        MXMetricManager.shared.add(subscriber)

        self.installMemoryWarningObserver()
        self.installMainThreadStallWatchdog()
        self.installNetworkPathObserver()
        self.installHeartbeat()
    }

    /// Memory pressure was entirely unrecorded. A device log could show resident size falling step
    /// by step before the process died — the app evicting caches under pressure — without a single
    /// line saying pressure had arrived. That is the difference between a jetsam kill and every
    /// other kind, and it was not in the log.
    private static func installMemoryWarningObserver() {
        NotificationCenter.default.addObserver(
            forName: UIApplication.didReceiveMemoryWarningNotification,
            object: nil,
            queue: .main,
            using: { _ in
                Logger.shared.log("Memory", "received memory warning, resident \(getMemoryConsumption() / (1024 * 1024)) MB, thermal \(ForkPerformanceTelemetry.describe(self.thermalState))")
            }
        )
    }

    /// A watchdog kill is a main thread that stopped answering, and nothing measured that. A timer
    /// on a background queue posts a heartbeat to the main queue and notes how late the answer is;
    /// a stall long enough to matter is logged with its duration, so an uncatchable kill leaves a
    /// timestamped stall behind it instead of nothing.
    ///
    /// The check runs at 1 Hz and does no work beyond two timestamps, so it costs nothing next to
    /// the memory timer already running at the same rate.
    private static let stallReportThreshold: Double = 1.0
    private static let stallQueue = DispatchQueue(label: "ForkMainThreadStallWatchdog", qos: .utility)
    private static var stallPingSentAt: Double = 0.0
    private static var stallAwaitingReply = false
    /// One line per stall, not one per second: a ten-second stall would otherwise write nine
    /// identical lines, and writing them is itself work piled onto a main thread already in
    /// trouble. The recovery line carries the total.
    private static var stallReported = false

    /// Bumped whenever the watchdog is reset, so a reply to a ping sent before a reset (for
    /// instance one that sat in the main queue while the process was suspended) is ignored.
    private static var stallGeneration = 0
    private static var stallTimerSuspended = false
    /// When the watchdog's own timer last fired. The timer runs on a utility queue that a busy
    /// main thread does not hold up, so a tick that arrives far later than its 1 s period means
    /// the whole process was not running: suspended, or not yet scheduled after a wakeup.
    private static var stallLastTick: Double = 0.0
    /// A tick this late is a process that was not running, not a main thread that was busy.
    private static let stallTimerGapThreshold: Double = 3.0

    /// Monotonic seconds. `CFAbsoluteTimeGetCurrent()` is wall-clock: an NTP or manual clock change
    /// read as a stall of that size.
    private static func stallClock() -> Double {
        return Double(DispatchTime.now().uptimeNanoseconds) / 1_000_000_000.0
    }

    private static func installMainThreadStallWatchdog() {
        let timer = DispatchSource.makeTimerSource(queue: self.stallQueue)
        timer.schedule(deadline: .now() + 1.0, repeating: 1.0)
        timer.setEventHandler {
            // The foreground/background notifications below do not cover every way the process
            // stops running. A launch straight into the background (a push, a background fetch)
            // posts no didEnterBackground, so the timer was running when iOS suspended the
            // process; the reply to the ping in flight came back on resume and read as "main
            // thread unresponsive, 191.8s" (device log, 9 Nov 03:06). A suspended process also
            // stops this timer, so a late tick is the tell: drop the outstanding ping instead.
            let tick = self.stallClock()
            let previousTick = self.stallLastTick
            if previousTick > 0.0, tick - previousTick > self.stallTimerGapThreshold {
                self.resetStallWatchdog()
                self.stallLastTick = tick
                return
            }
            self.stallLastTick = tick
            if self.stallAwaitingReply {
                // The previous ping has not come back yet: the main thread is still busy. Say so
                // once, then keep waiting rather than piling on pings or repeating the line.
                let outstanding = self.stallClock() - self.stallPingSentAt
                if outstanding >= self.stallReportThreshold, !self.stallReported {
                    self.stallReported = true
                    Logger.shared.log("Stall", "main thread unresponsive, \(String(format: "%.1f", outstanding))s so far")
                }
                return
            }
            self.stallAwaitingReply = true
            let sentAt = self.stallClock()
            let generation = self.stallGeneration
            self.stallPingSentAt = sentAt
            DispatchQueue.main.async {
                let repliedAt = self.stallClock()
                self.stallQueue.async {
                    guard generation == self.stallGeneration else {
                        return
                    }
                    self.stallAwaitingReply = false
                    if self.stallReported {
                        self.stallReported = false
                        Logger.shared.log("Stall", "main thread recovered after \(String(format: "%.1f", repliedAt - sentAt))s")
                    }
                }
            }
        }
        // A launch into the background (a push, a background fetch) gets no didEnterBackground,
        // so the timer would otherwise run until iOS suspends the process with a ping in flight.
        // Start it the way didEnterBackground would leave it; willEnterForeground resumes it.
        if UIApplication.shared.applicationState == .background {
            self.stallTimerSuspended = true
        } else {
            timer.resume()
        }
        self.stallTimer = timer

        // A suspended process can't answer pings, and the time it spends suspended is not a
        // stall: logs showed "recovered after 39.0s" for nothing more than a trip to the home
        // screen. The watchdog also has no business waking the CPU once a second in background
        // execution (a call, audio). It only runs while the app is in the foreground.
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main, using: { _ in
            self.stallQueue.async {
                self.resetStallWatchdog()
                if !self.stallTimerSuspended {
                    self.stallTimerSuspended = true
                    self.stallTimer?.suspend()
                }
            }
        })
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main, using: { _ in
            self.stallQueue.async {
                self.resetStallWatchdog()
                if self.stallTimerSuspended {
                    self.stallTimerSuspended = false
                    self.stallTimer?.resume()
                }
            }
        })
    }

    private static func resetStallWatchdog() {
        self.stallGeneration += 1
        self.stallAwaitingReply = false
        self.stallReported = false
        self.stallLastTick = 0.0
    }

    private static var stallTimer: DispatchSourceTimer?

    /// A steady pulse in the log: resident memory, foreground state, thermal state and free
    /// disk, once a minute.
    ///
    /// When the app dies without a catchable signal — jetsam, watchdog, a kill from the OS —
    /// the last thing written is the whole of the evidence. A single line at the moment of
    /// death says almost nothing; the same line repeated for the preceding hour says whether
    /// memory climbed steadily, jumped, or was flat while something else went wrong. Over a
    /// multi-day collection that trend is the point of collecting at all.
    ///
    /// One line a minute is on the order of 100 KB a day — nothing against the log budget —
    /// and nothing is computed at all unless logging is switched on.
    /// Which network the app is actually on, including whether a tunnel is carrying it.
    ///
    /// Nothing recorded this. `Reachability` runs an `NWPathMonitor` already, but it collapses
    /// every path to cellular / wifi / none and logs none of it — and a VPN presents as an
    /// interface of type `.other`, so it does not read as cellular and is filed under wifi. The
    /// consequence is that a report of "it crashes with the VPN on" could be neither confirmed
    /// nor dismissed from a log: there was no evidence in it either way, and the only mention of
    /// the word in a 38 MB collection was the name of a channel the tester follows.
    ///
    /// Interface names are not private data — `utun3` says a tunnel exists, not whose.
    private static var pathMonitor: NWPathMonitor?
    private static var lastPathSummary: String?

    private static func installNetworkPathObserver() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { path in
            let summary = ForkPerformanceTelemetry.describe(path)
            // Path updates repeat unchanged; only transitions are news.
            guard summary != ForkPerformanceTelemetry.lastPathSummary else {
                return
            }
            ForkPerformanceTelemetry.lastPathSummary = summary
            Logger.shared.log("Net", "path \(summary)")
        }
        self.pathMonitor = monitor
        // Everything touching `lastPathSummary` runs on `heartbeatQueue`; the handler may fire
        // there as soon as `start` returns.
        self.heartbeatQueue.async {
            let summary = self.describe(monitor.currentPath)
            self.lastPathSummary = summary
            Logger.shared.log("Net", "path at launch \(summary)")
            monitor.start(queue: self.heartbeatQueue)
        }
    }

    /// One token for the heartbeat: the carrying interface, plus a tunnel marker when one is up.
    private static func shortDescription(_ path: NWPath) -> String {
        guard path.status == .satisfied else {
            return "down"
        }
        var kind = "other"
        if path.usesInterfaceType(.wifi) {
            kind = "wifi"
        } else if path.usesInterfaceType(.cellular) {
            kind = "cellular"
        } else if path.usesInterfaceType(.wiredEthernet) {
            kind = "wired"
        }
        let hasTunnel = path.availableInterfaces.contains(where: { $0.type == .other })
        return hasTunnel ? "\(kind)+tunnel" : kind
    }

    private static func describe(_ path: NWPath) -> String {
        var parts: [String] = []
        switch path.status {
        case .satisfied:
            parts.append("status=satisfied")
        case .unsatisfied:
            parts.append("status=unsatisfied")
        case .requiresConnection:
            parts.append("status=requiresConnection")
        @unknown default:
            parts.append("status=unknown")
        }

        var interfaceNames: [String] = []
        var tunnels: [String] = []
        for interface in path.availableInterfaces {
            let kind: String
            switch interface.type {
            case .wifi:
                kind = "wifi"
            case .cellular:
                kind = "cellular"
            case .wiredEthernet:
                kind = "wired"
            case .loopback:
                kind = "loopback"
            case .other:
                kind = "other"
                tunnels.append(interface.name)
            @unknown default:
                kind = "unknown"
            }
            interfaceNames.append("\(interface.name):\(kind)")
        }
        parts.append("interfaces=[\(interfaceNames.joined(separator: ","))]")
        // An `.other` interface on a phone is a tunnel: utun for most VPNs, ipsec or ppp for the
        // built-in ones. This is the line that answers whether a VPN was up.
        parts.append("tunnel=\(tunnels.isEmpty ? "no" : tunnels.joined(separator: "+"))")
        parts.append("expensive=\(path.isExpensive)")
        parts.append("constrained=\(path.isConstrained)")
        return parts.joined(separator: " ")
    }

    // MARK: - Memory spikes
    
    private static var lastMemorySampleBytes = 0
    private static var lastMemorySpikeReport: Double = 0.0
    
    /// Called from the 0.5 s memory timer on the main thread. When resident memory jumps by hundreds of megabytes inside
    /// one tick, the minute-by-minute heartbeat is useless (it lands after the spike has fallen back), and the spike
    /// line alone says only how big it was. This writes what could explain it: which screens are up, how many views and
    /// list rows are alive, and the malloc heap — enough to tell a screen that decodes something huge from a cache that
    /// grew, the next time a log shows 1.7 GB for four seconds.
    static func noteMemorySample(bytes: Int) {
        let previous = self.lastMemorySampleBytes
        self.lastMemorySampleBytes = bytes
        let megabytes = bytes / (1024 * 1024)
        let jump = (bytes - previous) / (1024 * 1024)
        guard previous > 0, jump >= 250 || (megabytes >= 1000 && jump >= 100) else {
            return
        }
        guard Logger.shared.logToFile || Logger.shared.logToConsole else {
            return
        }
        let now = CFAbsoluteTimeGetCurrent()
        guard now - self.lastMemorySpikeReport > 30.0 else {
            return
        }
        self.lastMemorySpikeReport = now
        
        var parts: [String] = ["resident=\(megabytes)MB", "jump=+\(jump)MB"]
        if let heap = self.mallocHeap() {
            parts.append("malloc=\(heap.bytes / (1024 * 1024))MB")
            parts.append("blocks=\(heap.blocks / 1000)k")
        }
        parts.append("rows=\(ListViewItemNode.liveInstanceCount.with({ $0 }))")
        parts.append("contexts=\(AuthorizedApplicationContext.liveInstanceCount.with({ $0 }))")
        parts.append("roots=\(TelegramRootController.liveInstanceCount.with({ $0 }))")
        parts.append("chatLists=\(ChatListControllerImpl.liveInstanceCount.with({ $0 }))")
        var viewCount = 0
        var screens: [String] = []
        for scene in UIApplication.shared.connectedScenes {
            guard let windowScene = scene as? UIWindowScene else {
                continue
            }
            for window in windowScene.windows {
                viewCount += self.countViews(window, limit: 200_000)
                if let root = window.rootViewController {
                    self.collectScreens(root, into: &screens, depth: 0)
                }
            }
        }
        parts.append("views=\(viewCount)")
        parts.append("screens=[\(screens.prefix(12).joined(separator: ", "))]")
        parts.append("state=\(UIApplication.shared.applicationState == .background ? "background" : "foreground")")
        Logger.shared.log("MemorySpike", parts.joined(separator: " "))
    }
    
    private static func countViews(_ view: UIView, limit: Int) -> Int {
        var count = 1
        for subview in view.subviews {
            if count >= limit {
                break
            }
            count += self.countViews(subview, limit: limit - count)
        }
        return count
    }
    
    /// Class names only: no titles, peer names or other content.
    private static func collectScreens(_ controller: UIViewController, into screens: inout [String], depth: Int) {
        guard depth < 8 else {
            return
        }
        screens.append(String(describing: type(of: controller)))
        for child in controller.children {
            self.collectScreens(child, into: &screens, depth: depth + 1)
        }
        if let presented = controller.presentedViewController {
            self.collectScreens(presented, into: &screens, depth: depth + 1)
        }
    }
    
    private static let heartbeatInterval: Double = 60.0
    private static let heartbeatQueue = DispatchQueue(label: "ForkTelemetryHeartbeat", qos: .utility)
    private static var heartbeatTimer: DispatchSourceTimer?
    private static var lastHeartbeatMegabytes: Int?
    private static let installedAt: Double = CFAbsoluteTimeGetCurrent()

    private static func installHeartbeat() {
        let timer = DispatchSource.makeTimerSource(queue: self.heartbeatQueue)
        timer.schedule(deadline: .now() + self.heartbeatInterval, repeating: self.heartbeatInterval)
        timer.setEventHandler {
            guard Logger.shared.logToFile || Logger.shared.logToConsole else {
                return
            }

            // Measured here, off the main thread: walking the malloc zones and asking the volume
            // for free capacity are not free, and doing them on main once a minute put a hitch
            // exactly where the stall watchdog is looking. Only `applicationState` needs main;
            // the line is finished there, so a heartbeat that stops appearing is still a signal.
            do {
                let megabytes = getMemoryConsumption() / (1024 * 1024)

                var parts: [String] = []
                parts.append("resident=\(megabytes)MB")
                if let previous = self.lastHeartbeatMegabytes, previous != megabytes {
                    let delta = megabytes - previous
                    parts.append("delta=\(delta > 0 ? "+" : "")\(delta)MB")
                }
                self.lastHeartbeatMegabytes = megabytes

                if let heap = self.mallocHeap() {
                    parts.append("malloc=\(heap.bytes / (1024 * 1024))MB")
                    // Bytes alone cannot tell many small objects from a few large buffers, and
                    // those are different bugs: the block count separates them. Growth in both
                    // is an object graph nobody released; bytes without blocks is a buffer being
                    // appended to.
                    parts.append("blocks=\(heap.blocks / 1000)k")
                }
                // The heap moves by hundreds of thousands of blocks a minute and nothing else in
                // the log moves with it. Rows are the one large population that is built and torn
                // down by scrolling, which leaves no trace of its own.
                parts.append("rows=\(ListViewItemNode.liveInstanceCount.with({ $0 }))")
                parts.append("contexts=\(AuthorizedApplicationContext.liveInstanceCount.with({ $0 }))")
                parts.append("roots=\(TelegramRootController.liveInstanceCount.with({ $0 }))")
                parts.append("chatLists=\(ChatListControllerImpl.liveInstanceCount.with({ $0 }))")
                // Carried on every line, not only on transitions: a crash is read from the minute
                // around it, and "was a tunnel up" has to be answerable there without hunting
                // backwards for the last path change.
                if let path = self.pathMonitor?.currentPath {
                    parts.append("net=\(self.shortDescription(path))")
                }
                let freeMegabytes = self.availableDiskMegabytes()
                let uptime = Int(CFAbsoluteTimeGetCurrent() - self.installedAt)
                DispatchQueue.main.async {
                    var parts = parts
                    parts.append("state=\(UIApplication.shared.applicationState == .background ? "background" : "foreground")")
                    parts.append("thermal=\(ForkPerformanceTelemetry.describe(self.thermalState))")
                    if let freeMegabytes {
                        parts.append("disk=\(freeMegabytes)MB")
                    }
                    parts.append("uptime=\(uptime)s")

                    Logger.shared.log("Heartbeat", parts.joined(separator: " "))
                }
            }
        }
        timer.resume()
        self.heartbeatTimer = timer
    }

    /// The build number, and the UUID and load address of every Mach-O image inside the app bundle,
    /// once at launch.
    ///
    /// MetricKit reports a crash stack as binary UUIDs and offsets and nothing else. Four
    /// kills on one device produced byte-for-byte identical twenty-six-frame stacks, which is
    /// worth a great deal — but without knowing which UUID is the app's own framework there is
    /// no way to tell our frames from the system's, let alone hand the offsets to `atos`. The
    /// images do not change within a build, so one line at launch makes every crash stack in
    /// the log readable afterwards.
    ///
    /// The load address and the build number are here for the other kind of stack: the one our own
    /// signal handler writes, which is a list of *runtime* addresses. Turning those into offsets
    /// needs the slide, and picking the dSYM needs the build — and a log that carries neither costs
    /// an afternoon of guessing which build produced it, with a wrong guess resolving to confident
    /// nonsense rather than to an error. The UUID is what settles it: it must match
    /// `dwarfdump --uuid` on the dSYM being used.
    private static func logLoadedImages() {
        guard Logger.shared.logToFile || Logger.shared.logToConsole else {
            return
        }
        var entries: [String] = []
        for index in 0 ..< _dyld_image_count() {
            guard let namePointer = _dyld_get_image_name(index) else {
                continue
            }
            let path = String(cString: namePointer)
            // Only what shipped in the bundle: the system's images are the same for everyone
            // and would make the line unreadable.
            guard path.contains(".app/") else {
                continue
            }
            guard let header = _dyld_get_image_header(index), let uuid = self.uuidOfImage(header) else {
                continue
            }
            let loadAddress = UInt(bitPattern: UnsafeRawPointer(header))
            entries.append("\((path as NSString).lastPathComponent)=\(uuid)@0x\(String(loadAddress, radix: 16))")
        }

        if !entries.isEmpty {
            let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
            Logger.shared.log("Perf", "bundle images: build=\(build) \(entries.joined(separator: " "))")
        }
    }

    private static func uuidOfImage(_ header: UnsafePointer<mach_header>) -> String? {
        let header64 = UnsafeRawPointer(header).assumingMemoryBound(to: mach_header_64.self)
        var cursor = UnsafeRawPointer(header64).advanced(by: MemoryLayout<mach_header_64>.size)
        for _ in 0 ..< Int(header64.pointee.ncmds) {
            let command = cursor.assumingMemoryBound(to: load_command.self)
            if command.pointee.cmd == UInt32(LC_UUID) {
                let value = cursor.assumingMemoryBound(to: uuid_command.self).pointee.uuid
                return String(format: "%02X%02X%02X%02X-%02X%02X-%02X%02X-%02X%02X-%02X%02X%02X%02X%02X%02X", value.0, value.1, value.2, value.3, value.4, value.5, value.6, value.7, value.8, value.9, value.10, value.11, value.12, value.13, value.14, value.15)
            }
            cursor = cursor.advanced(by: Int(command.pointee.cmdsize))
        }
        return nil
    }

    /// Bytes currently held by the malloc heap, across every zone.
    ///
    /// This is the one number that splits a growing footprint in two. The app's own objects —
    /// caches, arrays, retained graphs — live on the malloc heap, so if this tracks resident
    /// memory upward the growth is ours and can be found by reading code. Image backing
    /// stores, IOSurfaces and video decode buffers do not, so if resident climbs while this
    /// stays flat the growth is in graphics memory and the search goes somewhere else
    /// entirely. Without it, a log showing a gigabyte says only that there is a gigabyte.
    /// Live heap, as the allocator sees it. Resident memory is not a substitute: freeing into the
    /// allocator does not hand pages back to the kernel, so a release that worked can read as no
    /// change at all in `getMemoryConsumption()`.
    static func mallocHeap() -> (bytes: Int, blocks: Int)? {
        var statistics = malloc_statistics_t()
        // A nil zone aggregates every zone.
        malloc_zone_statistics(nil, &statistics)
        if statistics.size_in_use == 0 {
            return nil
        }
        return (Int(statistics.size_in_use), Int(statistics.blocks_in_use))
    }

    /// Space the system would let the app use for important data, in megabytes. A tester whose
    /// device is full behaves nothing like one whose device is not, and neither the log nor the
    /// crash report said which one was writing it.
    private static func availableDiskMegabytes() -> Int? {
        guard let values = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]), let capacity = values.volumeAvailableCapacityForImportantUsage else {
            return nil
        }
        return Int(capacity / (1024 * 1024))
    }

    private static func describe(_ state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal:
            return "nominal"
        case .fair:
            return "fair"
        case .serious:
            return "serious"
        case .critical:
            return "critical"
        @unknown default:
            return "unknown(\(state.rawValue))"
        }
    }
}

private final class ForkMetricSubscriber: NSObject, MXMetricManagerSubscriber {
    func didReceive(_ payloads: [MXMetricPayload]) {
        for payload in payloads {
            // A one-line summary of the scalar metrics, so the interesting numbers are greppable
            // without parsing anything. Histograms are deliberately left out — they do not
            // interpolate into anything readable and the full JSON below carries them.
            var parts: [String] = []
            if let cpu = payload.cpuMetrics {
                parts.append("cpuTime=\(cpu.cumulativeCPUTime)")
            }
            if let disk = payload.diskIOMetrics {
                parts.append("logicalWrites=\(disk.cumulativeLogicalWrites)")
            }
            // Exit metrics arrived in iOS 14; the app deploys to 13.
            if #available(iOS 14.0, *) {
                if let exit = payload.applicationExitMetrics {
                    let background = exit.backgroundExitData
                    parts.append("bgExit.cpuLimit=\(background.cumulativeCPUResourceLimitExitCount)")
                    parts.append("bgExit.memLimit=\(background.cumulativeMemoryResourceLimitExitCount)")
                    parts.append("bgExit.watchdog=\(background.cumulativeAppWatchdogExitCount)")
                }
            }
            if !parts.isEmpty {
                Logger.shared.log("Perf", "MetricKit summary: \(parts.joined(separator: " "))")
            }

            // Everything else — launch time, hang time, animation and location metrics — only
            // exists as histograms. The system delivers at most one payload per day, so logging
            // the whole thing costs nothing and keeps the detail available.
            if let json = String(data: payload.jsonRepresentation(), encoding: .utf8) {
                Logger.shared.log("Perf", "MetricKit payload: \(json)")
            }
        }
    }

    /// Diagnostics are the half of MetricKit that says *why* something went wrong, and unlike the
    /// metric payloads they arrive with a call-stack tree attached. This used to log the count and
    /// nothing else, which is the worst of both worlds: a crash loop left a log full of
    /// "1 crash diagnostic(s)" and not one frame to act on, while the system had handed the app
    /// every stack it needed.
    ///
    /// So each diagnostic now gets a one-line summary — termination reason, signal, exception,
    /// build — that is greppable without parsing anything, followed by the payload's own JSON, which
    /// carries the call-stack tree. The metric branch above already logs its payload whole for the
    /// same reason. Diagnostics are rare when the app is healthy and exactly what is wanted when it
    /// is not, so the size is worth it.
    @available(iOS 14.0, *)
    func didReceive(_ payloads: [MXDiagnosticPayload]) {
        for payload in payloads {
            if let hangs = payload.hangDiagnostics, !hangs.isEmpty {
                Logger.shared.log("Perf", "MetricKit: \(hangs.count) hang diagnostic(s)")
                for hang in hangs {
                    Logger.shared.log("Perf", "MetricKit hang: duration=\(hang.hangDuration.value)\(hang.hangDuration.unit.symbol) build=\(hang.metaData.applicationBuildVersion) os=\(hang.metaData.osVersion)")
                }
            }
            if let crashes = payload.crashDiagnostics, !crashes.isEmpty {
                Logger.shared.log("Perf", "MetricKit: \(crashes.count) crash diagnostic(s)")
                for crash in crashes {
                    var parts: [String] = []
                    if let reason = crash.terminationReason {
                        parts.append("reason=\(reason)")
                    }
                    if let signal = crash.signal {
                        parts.append("signal=\(signal)")
                    }
                    if let exceptionType = crash.exceptionType {
                        parts.append("exceptionType=\(exceptionType)")
                    }
                    if let exceptionCode = crash.exceptionCode {
                        parts.append("exceptionCode=\(exceptionCode)")
                    }
                    if let regionInfo = crash.virtualMemoryRegionInfo {
                        // A bad-access crash names the region it touched here, which separates a
                        // wild pointer from a use-after-free without reading the stack at all.
                        parts.append("vmRegion=\(regionInfo.replacingOccurrences(of: "\n", with: " "))")
                    }
                    parts.append("build=\(crash.metaData.applicationBuildVersion)")
                    parts.append("os=\(crash.metaData.osVersion)")
                    Logger.shared.log("Perf", "MetricKit crash: \(parts.joined(separator: " "))")
                }
            }
            if let json = String(data: payload.jsonRepresentation(), encoding: .utf8) {
                Logger.shared.log("Perf", "MetricKit diagnostic payload: \(json)")
            }
        }
    }
}

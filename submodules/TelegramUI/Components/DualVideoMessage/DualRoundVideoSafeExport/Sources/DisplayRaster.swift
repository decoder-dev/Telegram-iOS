import CoreGraphics
import CoreMedia
import CoreVideo
import DualRoundVideoModel
import Foundation

enum SafeExportFailure: Error { case busy, invalidMap, unsupportedTrack, badClock, decode, encode, invalidResult, cancelled, timeout }

/// The map is in coded-file pixels, not view points. Slots can trade on a frame boundary and may be absent.
struct PhysicalMap {
    let back: CGRect
    let front: CGRect?
    init(_ primary: DualRoundVideoDisplayRect, _ secondary: DualRoundVideoDisplayRect?, bounds: CGRect) throws {
        func cell(_ r: DualRoundVideoDisplayRect) throws -> CGRect {
            guard r.w == r.h, r.w >= 40 else { throw SafeExportFailure.invalidMap }
            let visible = CGRect(x: CGFloat(r.x)/10, y: CGFloat(r.y)/10, width: CGFloat(r.w)/10, height: CGFloat(r.h)/10)
            let box = DualRoundVideoLayout.canvas(around: visible)
            let rounded = CGRect(x: box.minX.rounded(), y: box.minY.rounded(), width: box.maxX.rounded()-box.minX.rounded(), height: box.maxY.rounded()-box.minY.rounded())
            guard bounds.contains(rounded), rounded.width >= 4, rounded.height >= 4 else { throw SafeExportFailure.invalidMap }
            return rounded
        }
        back = try cell(primary)
        front = try secondary.map(cell)
        if let other = front, !back.intersection(other).isEmpty { throw SafeExportFailure.invalidMap }
    }
    subscript(_ camera: DualCameraPosition) -> CGRect? { camera == .back ? back : front }
}

private struct SavedFrame { let buffer: CVPixelBuffer; let map: PhysicalMap; let left: DualCameraPosition }

final class DisplayRaster {
    let side: Int
    let clockScale: CMTimeScale
    let geometry: DualRoundVideoFrameGeometry
    private let metadata: DualRoundVideoMetadata
    private let replay: DualRoundVideoLayoutReplay
    private let safetyReplay: DualRoundVideoLayoutReplay
    private var held = DualRoundVideoHeldFrame<SavedFrame>()
    private let maps: [(Int64, PhysicalMap)]
    private var mapIndex = 0
    private var previous: CMTime?
    // Reuse only geometry, never source pixels, across steady-state frames. At most two maps of
    // side² Int32 offsets (~1.13 MiB for 384px). Changing the shape, crop or stride invalidates.
    private struct SamplingMap { let cell: CGRect; let pitch: Int; let offsets: [Int32] }
    private var cachedLayout: DualRoundVideoLayout?
    private var sampling: [DualCameraPosition: SamplingMap] = [:]

    init(events: DualRoundVideoDisplayEvents, scale: CMTimeScale, duration: CMTime, side: Int) throws {
        guard scale > 0, duration.isNumeric, duration.seconds > 0, duration.seconds <= 65,
              (64...640).contains(side), side % 2 == 0, (1...1024).contains(events.events.count),
              (4...2048).contains(events.frameWidth), (4...2048).contains(events.frameHeight),
              events.duration.isFinite, events.duration > 0, abs(events.duration-duration.seconds) < 1.01,
              let metadata = events.metadata(timescale: scale) else { throw SafeExportFailure.invalidMap }
        var maps: [(Int64, PhysicalMap)] = []
        let bounds = CGRect(x: 0, y: 0, width: events.frameWidth, height: events.frameHeight)
        for event in events.events {
            guard CMTime(value: event.pts, timescale: scale) <= duration else { throw SafeExportFailure.badClock }
            if case let .trackMap(primary, secondary) = event.data {
                guard maps.last?.0 != event.pts else { throw SafeExportFailure.invalidMap }
                maps.append((event.pts, try PhysicalMap(primary, secondary, bounds: bounds)))
            }
        }
        guard maps.first?.0 == 0 else { throw SafeExportFailure.invalidMap }
        self.maps = maps; self.clockScale = scale; self.side = side
        self.metadata = metadata; self.geometry = metadata.frame
        self.replay = metadata.makeReplay(); self.safetyReplay = metadata.makeReplay()
    }

    func render(_ source: CVPixelBuffer, elapsed t: CMTime, into out: CVPixelBuffer, isCancelled: () -> Bool) throws {
        guard t.isNumeric, t >= .zero, previous.map({ t > $0 }) ?? (t == .zero) else { throw SafeExportFailure.badClock }
        previous = t
        guard CVPixelBufferGetWidth(source) == geometry.width, CVPixelBufferGetHeight(source) == geometry.height,
              CVPixelBufferGetWidth(out) == side, CVPixelBufferGetHeight(out) == side,
              CVPixelBufferGetPixelFormatType(source) == kCVPixelFormatType_32BGRA,
              CVPixelBufferGetPixelFormatType(out) == kCVPixelFormatType_32BGRA else { throw SafeExportFailure.unsupportedTrack }
        while mapIndex+1 < maps.count, CMTime(value: maps[mapIndex+1].0, timescale: clockScale) <= t { mapIndex += 1 }
        let map = maps[mapIndex].1
        // The model allows a one-pixel rect rounding difference. Ambiguous physical maps were rejected above.
        let left: DualCameraPosition = abs(map.back.midX-geometry.main.midX) <= 1 && abs(map.back.midY-geometry.main.midY) <= 1 ? .back : .front
        let saved = SavedFrame(buffer: source, map: map, left: left)
        let time = t.seconds
        let layout = replay.layout(at: time)
        let prior = held.update(clock: time, time: time, frameTime: time, frame: saved, flips: metadata.flips)
        let hasSecondary = map[left.other] != nil && layout.drawsPicture(of: left.other) && safetyReplay.layout(at: max(0,time-0.005)).drawsPicture(of: left.other)
        let selected = layout.pictureSources(frameLeft: left, heldFrameLeft: prior?.left, frameHasSecondary: hasSecondary)
        let square = DualRoundVideoLayout.square(in: CGRect(x: 0, y: 0, width: side, height: side))

        var locked: [CVPixelBuffer] = []
        defer { for b in locked.reversed() { CVPixelBufferUnlockBaseAddress(b, .readOnly) } }
        func lock(_ b: CVPixelBuffer) throws {
            if !locked.contains(where: { $0 === b }) {
                guard CVPixelBufferLockBaseAddress(b, .readOnly) == kCVReturnSuccess else { throw SafeExportFailure.decode }
                locked.append(b)
            }
        }
        struct Picture {
            let pixels: UnsafePointer<UInt8>?; let pitch: Int; let cell: CGRect
            func pixel(_ local: CGPoint) -> UnsafePointer<UInt8>? {
                // Never do an interpolated sample of the atlas (even at gutters). The input to local is in the
                // un-stretched circle's unit coordinates around its centre. Only a validated cell can be read.
                let u = 0.5 + local.x / DualRoundVideoLayout.canvasScale
                let v = 0.5 + local.y / DualRoundVideoLayout.canvasScale
                guard let pixels, 0 <= u, u < 1, 0 <= v, v < 1 else { return nil }
                return pixels.advanced(by: Int(cell.minY+v*cell.height)*pitch + Int(cell.minX+u*cell.width)*4)
            }
        }
        func picture(_ camera: DualCameraPosition) throws -> Picture {
            guard let choice = selected[camera] else { throw SafeExportFailure.invalidMap }
            let frame: SavedFrame
            if choice.frame == .held {
                guard let prior else { throw SafeExportFailure.invalidMap }; frame = prior
            } else { frame = saved }
            let physical = choice.side == .main ? frame.left : frame.left.other
            guard let declared = frame.map[camera] else { throw SafeExportFailure.invalidMap }
            // Playback may temporarily reuse the other camera on the first frame of a swap. Never bake
            // another person's face into that layer: the exact camera is present, or this layer is matte.
            if physical != camera { return Picture(pixels:nil,pitch:0,cell:declared) }
            let cell = declared
            try lock(frame.buffer)
            guard let pixels = CVPixelBufferGetBaseAddress(frame.buffer) else { throw SafeExportFailure.decode }
            return Picture(pixels: UnsafePointer(pixels.assumingMemoryBound(to: UInt8.self)), pitch: CVPixelBufferGetBytesPerRow(frame.buffer), cell: cell)
        }
        guard CVPixelBufferLockBaseAddress(out, []) == kCVReturnSuccess else { throw SafeExportFailure.encode }
        defer { CVPixelBufferUnlockBaseAddress(out, []) }
        guard let memory = CVPixelBufferGetBaseAddress(out) else { throw SafeExportFailure.encode }
        let pitch = CVPixelBufferGetBytesPerRow(out)
        let dest = memory.assumingMemoryBound(to: UInt8.self)
        memset(dest, 0, pitch*side)
        for y in 0..<side { for x in 0..<side { dest[y*pitch+x*4+3] = 255 } }
        func matte(_ x: Int, _ y: Int) { let d = dest.advanced(by:y*pitch+x*4); d[0]=0; d[1]=0; d[2]=0 }
        func paint(_ x: Int, _ y: Int, _ p: UnsafePointer<UInt8>, _ alpha: CGFloat) {
            let d = dest.advanced(by: y*pitch+x*4)
            if alpha >= 1 { d[0]=p[0]; d[1]=p[1]; d[2]=p[2]; return }
            let w = Int((max(0,min(1,alpha))*255).rounded())
            for k in 0..<3 { d[k] = UInt8((Int(p[k])*w + Int(d[k])*(255-w)+127)/255) }
        }
        if let flip = layout.stickerFlip {
            // Model's inverse surface map, not a crossfade revealing a whole second camera. Front is the
            // outgoing face; the incoming back is nearer wherever they overlap (playback setOrder old, new).
            let center = CGPoint(x: square.midX, y: square.midY)
            let sheet = DualRoundVideoStickerFlipGeometry.Sheet(center: center, radius: square.width/2, shape: layout.shape, progress: flip.progress, direction: flip.direction)
            let old = try picture(flip.oldFace), new = try picture(flip.newFace)
            for y in 0..<side {
                if isCancelled() { throw SafeExportFailure.cancelled }
                for x in 0..<side {
                    let point = CGPoint(x: CGFloat(x)+0.5, y: CGFloat(y)+0.5)
                    for i in 0..<2 {
                        let front = i == 0
                        guard let src = sheet.sourcePoint(of: point, front: front) else { continue }
                        let local = CGPoint(x: (src.x-center.x)/square.width, y: (src.y-center.y)/square.height)
                        let pic = front ? old : new
                        let inset = max(1/square.width, 2*DualRoundVideoLayout.canvasScale/pic.cell.width)
                        let safelyInside = hypot(local.x,local.y) <= 0.5*layout.shape.radius(at: atan2(local.y,local.x))-inset
                        if safelyInside, let px = pic.pixel(local) { paint(x,y,px,1) } else { matte(x,y) }
                    }
                }
            }
        } else {
            if cachedLayout != layout { sampling.removeAll(keepingCapacity:true); cachedLayout=layout }
            for camera in layout.orderedCameras where layout.drawsPicture(of: camera) {
                let item = layout[camera]
                guard item.rotationY == 0, item.scale.isFinite, item.alpha.isFinite else { throw SafeExportFailure.invalidMap }
                let pic = try picture(camera)
                let plan: SamplingMap
                if let cached=sampling[camera], cached.cell==pic.cell, cached.pitch==pic.pitch {
                    plan=cached
                } else {
                    let shape=DualRoundVideoLayout.itemShape(scale:item.scale,shape:layout.shape)
                    let inverse=DualRoundVideoLayout.affine(scale:item.scale,stretch:item.stretch).inverted()
                    let center=CGPoint(x:square.minX+item.center.x*square.width,y:square.minY+item.center.y*square.width)
                    let inset=max(1/(square.width*item.scale),2*DualRoundVideoLayout.canvasScale/pic.cell.width)
                    var offsets=[Int32](repeating:-1,count:side*side)
                    for y in 0..<side {
                        if isCancelled() { throw SafeExportFailure.cancelled }
                        for x in 0..<side {
                            let local=CGPoint(x:(CGFloat(x)+0.5-center.x)/square.width,y:(CGFloat(y)+0.5-center.y)/square.height).applying(inverse)
                            let dist=hypot(local.x,local.y)
                            let r=shape.isCircle ? 1 : shape.radius(at:atan2(local.y,local.x))
                            guard dist <= 0.5*r else { continue }
                            // Inscribe the admitted source pixels; denied edges cover lower layers in black.
                            guard dist <= 0.5*r-inset, let base=pic.pixels, let px=pic.pixel(local),
                                  let offset=Int32(exactly:base.distance(to:px)), offset>=0 else {
                                offsets[y*side+x] = -2; continue
                            }
                            offsets[y*side+x]=offset
                        }
                    }
                    plan=SamplingMap(cell:pic.cell,pitch:pic.pitch,offsets:offsets); sampling[camera]=plan
                }
                for y in 0..<side {
                    if isCancelled() { throw SafeExportFailure.cancelled }
                    for x in 0..<side {
                        let v=plan.offsets[y*side+x]
                        if v == -1 { continue }
                        if v >= 0, let base=pic.pixels { paint(x,y,base.advanced(by:Int(v)),item.alpha) }
                        else { matte(x,y) }
                    }
                }
            }
        }
    }
}

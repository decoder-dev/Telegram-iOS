import AVFoundation
import DualRoundVideoModel
import DualRoundVideoSafeExport
import Foundation
import ImageIO
import XCTest

final class DualRoundVideoSafeExportTests: XCTestCase {
    typealias E = DualRoundVideoDisplayEvent
    private func fixture(_ data:Data = SyntheticAtlas.bytes) throws -> URL {
        let url=FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".mp4")
        try data.write(to:url); addTeardownBlock { try? FileManager.default.removeItem(at:url) }
        return url
    }
    private let big = DualRoundVideoDisplayRect(x:80,y:80,w:800,h:800)
    private let little = DualRoundVideoDisplayRect(x:1000,y:40,w:400,h:400)
    private func timeline(_ scale: Int32) -> DualRoundVideoDisplayEvents {
        func e(_ frame:Int64,_ data:E.Data)->E { E(pts:frame*Int64(scale)/15,isInstant:true,data:data) }
        return DualRoundVideoDisplayEvents(events:[
            e(0,.trackMap(primary:big,secondary:little)),e(0,.layout(swapped:false,pip:false)),e(0,.shape(.circle)),
            e(6,.layout(swapped:false,pip:true)),e(6,.pipCorner(left:true,bottom:true)),
            e(12,.trackMap(primary:little,secondary:big)),e(12,.layout(swapped:true,pip:false)),e(12,.shape(.heart)),
            e(18,.shape(.hexagon)),e(21,.shape(.squircle))
        ],frameWidth:144,frameHeight:144,duration:1.6)
    }
    private func run(_ source:URL,_ events:DualRoundVideoDisplayEvents) throws -> DualRoundVideoExportArtifact {
        let done=expectation(description:"visible artifact verified"); var result: Result<DualRoundVideoExportArtifact,Error>?
        var fractions:[Double]=[]; var callbacks=0
        _ = DualRoundVideoSafeExporter.start(source:source,events:events,progress:{ value in
            XCTAssertTrue(Thread.isMainThread); fractions.append(value)
        },completion:{ r in XCTAssertTrue(Thread.isMainThread); callbacks+=1; result=r; done.fulfill() })
        wait(for:[done],timeout:90)
        XCTAssertEqual(callbacks,1)
        if case .success? = result { XCTAssertEqual(fractions.last,1); XCTAssertEqual(fractions,fractions.sorted()) }
        else { XCTAssertFalse(fractions.contains(1)) }
        return try XCTUnwrap(result).get()
    }
    private struct Colors {
        var red=0,blue=0,magenta=0,green=0,yellow=0,nonBlackCorners=0
        init(_ pixels:UnsafePointer<UInt8>,width:Int,height:Int,pitch:Int) {
            for y in 0..<height { for x in 0..<width {
                let i=y*pitch+4*x, b=Int(pixels[i]),g=Int(pixels[i+1]),r=Int(pixels[i+2])
                if r>100 && r>2*g && r>2*b { red+=1 }
                if b>100 && b>2*g && b>2*r { blue+=1 }
                if g>95 && g>2*b && g>2*r { green+=1 }
                if r>120 && b>100 && r>2*g && b>2*g { magenta+=1 }
                if r>100 && g>95 && 2*b<min(r,g) { yellow+=1 }
                if (x<3 || x>=width-3) && (y<3 || y>=height-3) && max(b,max(g,r))>24 { nonBlackCorners+=1 }
            } }
        }
    }
    private func decodedFrames(_ url:URL) throws -> [(Double,Colors)] {
        let asset=AVURLAsset(url:url), video=try XCTUnwrap(asset.tracks(withMediaType:.video).first)
        let read=try AVAssetReader(asset:asset)
        let out=AVAssetReaderTrackOutput(track:video,outputSettings:[kCVPixelBufferPixelFormatTypeKey as String:kCVPixelFormatType_32BGRA])
        read.add(out); XCTAssertTrue(read.startReading())
        var frames:[(Double,Colors)]=[]
        while let sample=out.copyNextSampleBuffer() {
            let p=try XCTUnwrap(CMSampleBufferGetImageBuffer(sample))
            XCTAssertEqual(CVPixelBufferLockBaseAddress(p,.readOnly),kCVReturnSuccess)
            defer { CVPixelBufferUnlockBaseAddress(p,.readOnly) }
            let data=try XCTUnwrap(CVPixelBufferGetBaseAddress(p)).assumingMemoryBound(to:UInt8.self)
            frames.append((CMSampleBufferGetPresentationTimeStamp(sample).seconds,Colors(UnsafePointer(data),width:CVPixelBufferGetWidth(p),height:CVPixelBufferGetHeight(p),pitch:CVPixelBufferGetBytesPerRow(p))))
        }
        XCTAssertEqual(read.status,.completed); return frames
    }
    private func audio(_ url:URL) throws -> (Double,Double) {
        let asset=AVURLAsset(url:url), track=try XCTUnwrap(asset.tracks(withMediaType:.audio).first), reader=try AVAssetReader(asset:asset)
        let out=AVAssetReaderTrackOutput(track:track,outputSettings:[AVFormatIDKey:kAudioFormatLinearPCM,AVLinearPCMBitDepthKey:16,
            AVLinearPCMIsFloatKey:false,AVLinearPCMIsBigEndianKey:false,AVLinearPCMIsNonInterleaved:false])
        reader.add(out); XCTAssertTrue(reader.startReading()); var count=0,sum=0.0,up=0,last:Int16=0
        while let sample=out.copyNextSampleBuffer() {
            let b=try XCTUnwrap(CMSampleBufferGetDataBuffer(sample)); let n=CMBlockBufferGetDataLength(b)
            var values=[Int16](repeating:0,count:n/2)
            XCTAssertEqual(values.withUnsafeMutableBytes { CMBlockBufferCopyDataBytes(b,atOffset:0,dataLength:n,destination:$0.baseAddress!) },noErr)
            for v in values { if last <= 0 && v>0 { up += 1 }; last=v; sum+=Double(v)*Double(v); count+=1 }
        }
        XCTAssertEqual(reader.status,.completed); XCTAssertGreaterThan(count,70000)
        return (sqrt(sum/Double(max(1,count))),Double(up)*48000/Double(max(1,count)))
    }
    private func leftovers() -> Set<String> {
        Set(((try? FileManager.default.contentsOfDirectory(atPath:FileManager.default.temporaryDirectory.path)) ?? []).filter {
            $0.hasPrefix("visible-round-"+String(ProcessInfo.processInfo.processIdentifier)+"-")
        })
    }
    func testOrdinaryOldPlayerSeesOnlyVisiblePicturesAndHearableAudio() throws {
        let source=try fixture(), track=try XCTUnwrap(AVURLAsset(url:source).tracks(withMediaType:.video).first)
        let art=try run(source,timeline(track.naturalTimeScale))
        defer { art.remove() }
        let imageFrames=try decodedFrames(art.movieURL)
        XCTAssertEqual(imageFrames.count,24); guard imageFrames.count==24 else { return }
        for (index,frame) in imageFrames.enumerated() {
            XCTAssertEqual(frame.0,Double(index)/15,accuracy:0.001)
            XCTAssertEqual(frame.1.nonBlackCorners,0,"frame "+String(index))
            XCTAssertEqual(frame.1.green,0,"raw atlas gutter/edge "+String(index))
            XCTAssertEqual(frame.1.magenta,0,"hidden camera "+String(index))
        }
        XCTAssertGreaterThan(imageFrames[3].1.red,30000); XCTAssertEqual(imageFrames[3].1.blue,0)
        XCTAssertGreaterThan(imageFrames[8].1.blue,600); XCTAssertGreaterThan(imageFrames[8].1.red,24000)
        XCTAssertGreaterThan(imageFrames[14].1.blue,30000); XCTAssertEqual(imageFrames[14].1.red,0)
        XCTAssertGreaterThan(imageFrames[20].1.yellow,30000)
        let src=try audio(source),dst=try audio(art.movieURL)
        XCTAssertGreaterThan(dst.0,400); XCTAssertEqual(dst.0/src.0,1,accuracy:0.25)
        XCTAssertEqual(dst.1,400,accuracy:12); XCTAssertEqual(dst.1,src.1,accuracy:8)
        let cgsrc=try XCTUnwrap(CGImageSourceCreateWithURL(art.thumbnailURL as CFURL,nil))
        let cg=try XCTUnwrap(CGImageSourceCreateImageAtIndex(cgsrc,0,nil))
        XCTAssertEqual(cg.width,192); XCTAssertEqual(cg.height,192)
        let ctx=try XCTUnwrap(CGContext(data:nil,width:192,height:192,bitsPerComponent:8,bytesPerRow:192*4,space:CGColorSpaceCreateDeviceRGB(),
            bitmapInfo:CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue))
        ctx.draw(cg,in:CGRect(x:0,y:0,width:192,height:192))
        let c=Colors(UnsafePointer(try XCTUnwrap(ctx.data).assumingMemoryBound(to:UInt8.self)),width:192,height:192,pitch:192*4)
        XCTAssertEqual(c.nonBlackCorners,0); XCTAssertEqual(c.magenta+c.green+c.blue,0); XCTAssertGreaterThan(c.red,7000)
        art.remove(); XCTAssertFalse(FileManager.default.fileExists(atPath:art.movieURL.path)); XCTAssertFalse(FileManager.default.fileExists(atPath:art.thumbnailURL.path))
    }
    func testMalformedClocksOverlapsAndEmptyNeverYieldAURL() throws {
        let source=try fixture(), initial=leftovers()
        let scale=try XCTUnwrap(AVURLAsset(url:source).tracks(withMediaType:.video).first).naturalTimeScale
        var shapes=[DualRoundVideoDisplayEvents]()
        var bad=timeline(scale); bad.events=[]; shapes.append(bad)
        bad=timeline(scale); bad.events[0].data = .trackMap(primary:big,secondary:big); shapes.append(bad)
        bad=timeline(scale); bad.events[0].pts=1; shapes.append(bad)
        bad=timeline(scale); bad.events.append(E(pts:Int64(scale)*4,isInstant:true,data:.shape(.heart))); shapes.append(bad)
        bad=timeline(scale); bad.frameWidth=145; shapes.append(bad)
        for bad in shapes {
            XCTAssertThrowsError(try run(source,bad)); XCTAssertEqual(initial,leftovers())
        }
    }
    func testVariablePresentationTimesSilenceAndNonzeroEditStart() throws {
        for bytes in [SyntheticAtlas.vfr,SyntheticAtlas.offset] {
            let source=try fixture(bytes), track=try XCTUnwrap(AVURLAsset(url:source).tracks(withMediaType:.video).first)
            if bytes == SyntheticAtlas.offset { XCTAssertGreaterThan(track.timeRange.start.seconds,0.3) }
            let events=DualRoundVideoDisplayEvents(events:[
                E(pts:0,isInstant:true,data:.trackMap(primary:big,secondary:little))
            ],frameWidth:144,frameHeight:144,duration:track.timeRange.duration.seconds)
            let a=try run(source,events); defer { a.remove() }
            let input=try decodedFrames(source), output=try decodedFrames(a.movieURL)
            XCTAssertEqual(input.count,24); XCTAssertEqual(input.count,output.count)
            XCTAssertTrue(AVURLAsset(url:a.movieURL).tracks(withMediaType:.audio).isEmpty)
            let start=try XCTUnwrap(input.first).0
            for (src,dst) in zip(input,output) {
                XCTAssertEqual(src.0-start,dst.0,accuracy:0.0002); XCTAssertEqual(dst.1.magenta+dst.1.green,0)
            }
            let intervals=zip(output.dropFirst(),output).map { Int((($0.0.0-$0.1.0)*1000).rounded()) }
            XCTAssertGreaterThan(Set(intervals).count,1)
        }
    }
    func testAmbiguousRotatedAtlasHasNoRawFallback() throws {
        let url=try fixture(SyntheticAtlas.rotated), before=leftovers()
        let t=try XCTUnwrap(AVURLAsset(url:url).tracks(withMediaType:.video).first)
        XCTAssertNotEqual(t.preferredTransform,.identity)
        let events=DualRoundVideoDisplayEvents(events:[E(pts:0,isInstant:true,data:.trackMap(primary:big,secondary:little))],
            frameWidth:144,frameHeight:144,duration:t.timeRange.duration.seconds)
        XCTAssertThrowsError(try run(url,events)); XCTAssertEqual(before,leftovers())
    }
    func testCancelNeverHandsBackRawOrPartials() throws {
        let source=try fixture(), before=leftovers(), done=expectation(description:"cancelled")
        let job=DualRoundVideoSafeExporter.start(source:source,events:timeline(15000),progress:{ _ in },completion:{ result in
            if case .success = result { XCTFail("cancel returned an artifact") }
            done.fulfill()
        })
        job.cancel(); wait(for:[done],timeout:15)
        XCTAssertEqual(leftovers(),before); XCTAssertTrue(FileManager.default.fileExists(atPath:source.path))
    }
}

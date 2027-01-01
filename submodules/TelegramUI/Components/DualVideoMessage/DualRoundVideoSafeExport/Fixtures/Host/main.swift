import CoreVideo
import CoreMedia
import DualRoundVideoModel
import Foundation
typealias E=DualRoundVideoDisplayEvent
let big=DualRoundVideoDisplayRect(x:80,y:80,w:800,h:800), little=DualRoundVideoDisplayRect(x:1000,y:40,w:400,h:400)
func e(_ f:Int64,_ data:E.Data,_ instant:Bool=true)->E{E(pts:f*1000,isInstant:instant,data:data)}
func eventList(_ l:[E])->DualRoundVideoDisplayEvents{DualRoundVideoDisplayEvents(events:l,frameWidth:144,frameHeight:144,duration:1.6)}
let events=eventList([e(0,.trackMap(primary:big,secondary:little)),e(0,.layout(swapped:false,pip:false)),e(0,.shape(.circle)),e(6,.layout(swapped:false,pip:true)),e(6,.pipCorner(left:true,bottom:true)),e(12,.trackMap(primary:little,secondary:big)),e(12,.layout(swapped:true,pip:false)),e(12,.shape(.heart)),e(18,.shape(.hexagon)),e(21,.shape(.squircle))])
let duration=CMTime(value:24000,timescale:15000)
let side=192, dst=CVPixelBuffer(192,192)
func newRaster(_ ev:DualRoundVideoDisplayEvents) throws -> DisplayRaster{try DisplayRaster(events:ev,scale:15000,duration:duration,side:side)}
func source(_ f:Int)->CVPixelBuffer{
 let src=CVPixelBuffer(144,144);let bytes=src.data.assumingMemoryBound(to:UInt8.self)
 for y in 0..<144 {for x in 0..<144 {
 let d=bytes.advanced(by:y*src.pitch+x*4);var col:(UInt8,UInt8,UInt8)=(0,230,0)
 if x<96 && y<96 && (x-48)*(x-48)+(y-48)*(y-48)<=46*46{col = f<12 ? (195,18,18) : (f<18 ? (22,31,200):(175,140,13))}
 else if x>=96 && y<48 {col = f<6 || f>=12 ? (228,6,211):(22,31,200)}
 d[0]=col.2;d[1]=col.1;d[2]=col.0;d[3]=255
 }};return src}
var checks=0
func expect(_ v: Bool,_ msg: String){precondition(v,msg);checks+=1}
func fail(_ msg:String,_ b:()throws->Void){do{try b();fatalError(msg)}catch{checks+=1}}
let raster=try newRaster(events)
var distinct:[UInt64]=[]
for i in 0..<24 {
 try raster.render(source(i),elapsed:CMTime(value:Int64(i*1000),timescale:15000),into:dst,isCancelled:{false})
 let a=dst.data.assumingMemoryBound(to:UInt8.self);var r=0,b=0,m=0,g=0,yellow=0,opaque=true,corner=true, hash:UInt64=5381
 for y in 0..<side { for x in 0..<side{
 let d=a.advanced(by:y*dst.pitch+x*4),rr=Int(d[2]),gg=Int(d[1]),bb=Int(d[0]);opaque = opaque && d[3]==255
 if rr>100 && rr>2*gg && rr>2*bb{r+=1};if bb>100 && bb>2*rr && bb>2*gg{b+=1};if gg>95 && gg>2*rr && gg>2*bb{g+=1}
 if rr>120 && bb>100 && rr>2*gg && bb>2*gg{m+=1}; if rr>100 && gg>95 && 2*bb<min(rr,gg){yellow+=1}
 if (x<3 || x>=side-3) && (y<3 || y>=side-3) {corner = corner && rr+gg+bb==0}
 hash=hash &* 31 &+ UInt64(max(rr,max(gg,bb))>0 ? 1:0)
 }}
 expect(opaque,"transparent");expect(corner,"corner");expect(g==0,"gutter \(i)");expect(m==0,"hidden \(i)")
 if i==3 {expect(r>7500 && b==0,"single")}; if i==8{expect(b>150 && r>6000,"PiP \(r) \(b)")};if i==14{expect(b>7500 && r==0,"swap")};if i==20{expect(yellow>7500,"hex")}
 if [3,14,20,22].contains(i){distinct.append(hash)}
}
expect(Set(distinct).count==4,"shape envelopes collapsed")
fail("overlap"){_=try newRaster(eventList([e(0,.trackMap(primary:big,secondary:big))]))}
fail("unmapped"){_=try newRaster(eventList([]))}
fail("past"){_=try newRaster(eventList([e(0,.trackMap(primary:big,secondary:little)),e(30,.shape(.heart))]))}
fail("absent active secondary"){let r=try newRaster(eventList([e(0,.trackMap(primary:big,secondary:nil)),e(0,.layout(swapped:true,pip:false))]));try r.render(source(0),elapsed:.zero,into:dst,isCancelled:{false})}
fail("decode clock repeated"){try raster.render(source(23),elapsed:CMTime(value:23000,timescale:15000),into:dst,isCancelled:{false})}
fail("mid scan cancelled"){let r=try newRaster(events);try r.render(source(0),elapsed:.zero,into:dst,isCancelled:{true})}
print("PASS \(checks) assertions; 24 real Swift replay+raster padded BGRA test frames; 4 distinct silhouette masks; no hidden magenta or gutter green; native AV layers not invoked")
// Held outgoing face, uncertain step, no atlas padding during an animated turn. The physical camera
// sides trade exactly on frame 6; magenta marks a hidden secondary after the turn.
let flipEvents=eventList([e(0,.trackMap(primary:big,secondary:little)),e(0,.layout(swapped:false,pip:false)),
    e(6,.trackMap(primary:little,secondary:big)),e(6,.layout(swapped:true,pip:false),false)])
let fr=try newRaster(flipEvents)
for i in 0..<24 {
 let img=source(i)
 let bytes=img.data.assumingMemoryBound(to:UInt8.self)
 for y in 0..<144{for x in 0..<144{
 let d=bytes.advanced(by:y*img.pitch+x*4)
 if x<96 && y<96 {d[0] = i<6 ? 0:180; d[1]=0; d[2] = i<6 ? 180:0}
 else if x>=96 && y<48 {d[0]=220;d[1]=0;d[2]=220}
 }}
 try fr.render(img,elapsed:CMTime(value:Int64(i*1000),timescale:15000),into:dst,isCancelled:{false})
 let p=dst.data.assumingMemoryBound(to:UInt8.self);var green=0,magenta=0,red=0,blue=0
 for y in 0..<side {for x in 0..<side {let d=p.advanced(by:y*dst.pitch+4*x)
 if d[1]>120{green+=1};if d[0]>80 && d[2]>80{magenta+=1};if d[0]>120 && d[2]<10{blue+=1};if d[2]>120 && d[0]<10{red+=1}
 }}
 expect(green==0,"flip gutter");expect(magenta==0,"leaked unshown secondary during flip \(i), \(magenta)")
 if i==0 {expect(red>7500 && blue==0,"start on old face")}
 if i==23 {expect(blue>7500 && red==0,"end on new face")}
}
print("PASS \(checks) total assertions (48 frames including animated fold and held face)")

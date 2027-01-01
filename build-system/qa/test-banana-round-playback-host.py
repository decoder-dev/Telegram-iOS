#!/usr/bin/env python3
"""Exercise the real Foundation-only receive validator, timeline and crop policy on a Swift host.
Extracts declarations (no substitute implementations); the iOS render/VT/GPU paths still need native QA.
Run from the checkout root. Set SWIFTC to a Swift 6 compiler path if needed."""
from pathlib import Path
import tempfile, subprocess, os, re
M=Path("submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoModel/Sources")
def read(f): return (M/("DualRoundVideo"+f+".swift")).read_text()
def body(s, marker):
 a=s.index(marker); start=s.index("{",a); depth=0
 for i in range(start,len(s)):
  if s[i]=="{":depth+=1
  if s[i]=="}":depth-=1
  if not depth:return s[a:i+1]
 raise AssertionError(marker)
def clean(s):return s.replace('import CoreGraphics','').replace('import QuartzCore','')
L=read('Layout'); E=read('DisplayDecoding'); F=read('MessageLayout')
source='import Foundation\n'
source+=body(L,'public enum DualCameraPosition')+'\n'
source+='public enum DualRoundVideoShape: Int, CaseIterable { case circle, heart, hexagon, squircle }\n'
source+='public enum DualRoundVideoLayout {\n'+re.search(r'public static let canvasInset:.*',L)[0]+'\n'+body(L,'public static func canvas(around')+'\n}\n'
source+=clean(read('FrameGeometry'))+'\n'+clean(read('SideTimeline'))+'\n'+clean(read('ShownFrame'))+'\n'+clean(read('DisplayEvents')).split('public extension DualRoundVideoCorner')[0]+'\n'
source+='public enum DualRoundVideoDisplayEncoding { '+re.search(r'public static let maxEvents = .*',read('DisplayEncoding'))[0]+' }\n'
source+='enum DualRoundVideoDisplayDecoding { '+re.search(r'static let maxLength: Double = .*',E)[0]+'\n'+body(E,'static func pixels(')+' }\n'
source+='public extension DualRoundVideoDisplayEvents {\n'+'\n'.join(body(E,k) for k in ['enum Check:','func check()', 'func sides(timescale:', 'private func isWithinLength(', 'var plainRect:','private struct Problem:','private struct Reading','private func read()'])+'\n}\n'
source+='public enum DualRoundVideoMessageLayout { case failed(DualRoundVideoDisplayEvents); case events(DualRoundVideoDisplayEvents)\n'+body(F,'public var obscuresPicture:')+'\n}\n'
# Compile the actual weak registry + writer guards with the fork's Bag, using scalars only in
# place of the two unrelated Apple app types (peer id and metadata payload) in this host runner.
bagpath="submodules/SSignalKit/SwiftSignalKit/Source/Bag.swift"
bag=Path(bagpath).read_text() if Path(bagpath).is_file() else subprocess.check_output(["git","show","HEAD:"+bagpath],text=True)
source += body(bag,"public final class Bag<")+"\n"
source += "public enum EnginePeer { public typealias Id=Int64 }; public typealias DualRoundVideoMetadata=Int\n"
outline=Path("submodules/TelegramUI/Components/Chat/ChatMessageInteractiveInstantVideoNode/Sources/DualRoundVideoStatusOutline.swift").read_text()
source += body(outline,"final class DualRoundVideoShownLayoutTime {")+"\n"
test=r"""
typealias E = DualRoundVideoDisplayEvent
typealias R = DualRoundVideoDisplayRect
let primary = R(x:480,y:480,w:4800,h:4800)
let secondary = R(x:5987,y:227,w:2267,h:2267)
func e(_ t:Int64,_ data:E.Data)->E { E(pts:t,isInstant:true,data:data) }
func table(_ rows:[E])->DualRoundVideoDisplayEvents { DualRoundVideoDisplayEvents(events:rows,frameWidth:848,frameHeight:848,duration:3) }
var checks=0
func must(_ value:Bool,_ what:String) { checks+=1; if !value { fatalError(what) } }
func valid(_ t:DualRoundVideoDisplayEvents)->Bool { if case .valid = t.check() { return true }; return false }
let first=e(0,.trackMap(primary:primary,secondary:secondary))
let swap=e(600,.trackMap(primary:secondary,secondary:primary))
let stream=table([first,e(100,.shape(.hexagon)),e(200,.layout(swapped:true,pip:true)),e(300,.pipMove(x:2000,y:2000)),e(400,.pipCorner(left:true,bottom:true)),swap])
must(valid(stream),"real two-track geometry")
must(stream.plainRect == CGRect(x:48,y:48,width:480,height:480),"tenths of pixels")
for (ts,switchTime) in [(Int32(300),2.0),(600,1.0),(1200,0.5)] {
 let sides=stream.sides(timescale:ts)!
 must(sides.left(at:switchTime-0.01) == .back,"before")
 must(sides.left(at:switchTime+0.01) == .front,"after")
}
must(stream.sides(timescale:0)==nil,"unavailable timescale")
must(stream.sides(timescale:10)==nil,"implausible timeline")
let missing=table([])
let noRect=table([e(0,.shape(.circle))])
let whole=table([e(0,.trackMap(primary:R(x:0,y:0,w:8480,h:8480),secondary:nil))])
let overflow=table([e(0,.trackMap(primary:R(x:Int32.max,y:Int32.max,w:Int32.max,h:Int32.max),secondary:nil))])
for bad in [missing,noRect,whole,overflow] {must(!valid(bad),"reject invalid");must(DualRoundVideoMessageLayout.failed(bad).obscuresPicture,"hide unidentified atlas")}
let broken=table([first,e(1,.pipMove(x:Int32.max,y:0))])
must(!valid(broken),"malformed move");must(!DualRoundVideoMessageLayout.failed(broken).obscuresPicture,"only valid first primary for malformed tail")
for n in [0,1,15,255,1023] { let t=table([first]+(0..<n).map{e(Int64($0),.shape(.heart))});must(valid(t),"bounded vector") }
must(!valid(table([first]+(0..<1024).map{e(Int64($0),.shape(.heart))})),"oversized")
must(!valid(table([first,swap,e(599,.shape(.heart))])),"clock regression")
for shape in [DualRoundVideoShape.circle,.heart,.hexagon,.squircle] {
 must(valid(table([e(0,.trackMap(primary:primary,secondary:nil)),e(0,.shape(shape))])),"single track gallery")
}
var frames=DualRoundVideoShownFrame<Int>()
must(frames.resolve(clock:0,fresh:nil)==nil,"no stale preview")
must(frames.resolve(clock:1,fresh:(3,1.0))?.layoutTime == 1,"exact frame")
must(frames.resolve(clock:2,fresh:nil)?.layoutTime == 1,"stale held frame stays at own layout")
frames.reset();must(frames.resolve(clock:2,fresh:nil)==nil,"released frame")
let one=DualRoundVideoShownLayoutTime.of(accountId:31,peerId:8,stableId:9)
let two=DualRoundVideoShownLayoutTime.of(accountId:32,peerId:8,stableId:9)
must(one !== two,"same stable id/peer in another account")
must(one === DualRoundVideoShownLayoutTime.of(accountId:31,peerId:8,stableId:9),"same account bubble + overlay")
let w=one.beginWriter();one.update(7,writer:w);must(two.time==nil,"no other slot clock")
let next=one.beginWriter();one.update(8,writer:next);one.update(nil,writer:w);must(one.time==8,"retired player cannot unpublish replacement")
weak var evicted:DualRoundVideoShownLayoutTime?
do { let short=DualRoundVideoShownLayoutTime.of(accountId:31,peerId:12,stableId:9);evicted=short;must(short !== one,"same media id in another peer")}
must(evicted==nil,"registry relinquishes detached last owner")
let dense=DualRoundVideoSideTimeline(samples:(0..<1024).map{.init(time:Double($0)/30,left:$0%2==0 ? .front:.back)})
for i in 0..<1024 {must(dense.left(at:Double(i)/30)==(i%2==0 ? .front:.back),"bounded per-frame lookup")}
print("\(checks) host checks passed (compiled production validator, side clock, crop policy and held-frame state).")
"""
with tempfile.TemporaryDirectory() as td:
 t=Path(td);src=t/"main.swift";src.write_text(source+test);exe=t/"run";subprocess.run([os.environ.get('SWIFTC','swiftc'),'-warnings-as-errors',str(src),'-o',str(exe)],check=True);subprocess.run([str(exe)],check=True)

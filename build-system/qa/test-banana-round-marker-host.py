#!/usr/bin/env python3
"""Extract the production .Video attribute/classification and direct-file layout seam. The
small fixtures substitute only TelegramCore/Apple model types; run native XCTest for real files."""
from pathlib import Path
import os, subprocess, tempfile
src=Path("submodules/TelegramUI/Components/DualVideoMessage/DualRoundVideoMessageData/Sources/DualRoundVideoMessageData.swift").read_text()
def declaration(marker):
    start=src.index(marker); i=src.index("{",start); depth=0
    for j in range(i,len(src)):
        depth+=(src[j]=="{")-(src[j]=="}")
        if not depth:return src[start:j+1]
    raise AssertionError(marker)
stubs=r"""
import Foundation
public struct TelegramMediaVideoDisplayMetadata { var isMalformed:Bool; var events:[Int] }
struct Flags:OptionSet { var rawValue:Int; static let instantRoundVideo=Flags(rawValue:1) }
struct Size { var width:Int32=576; var height:Int32=576 }
enum Attribute { case Video(Double,Size,Flags,Int?,Double?,String?,TelegramMediaVideoDisplayMetadata?); case other }
struct Resource { var id:Int }
public struct TelegramMediaFile {
 var attributes:[Attribute]; var fileId=1; var resource=Resource(id:1)
 var isSticker=false; var isVideoSticker=false; var isAnimated=false; var isVoice=false; var isMusic=false
 var nested=false
}
public struct EngineMessage {var attributes:[Any]=[]; var media:[Any]=[]; func _asMessage()->Self { self } }
struct Entry { var data: Data }; struct DerivedDataMessageAttribute { var data:[String:Entry] }
struct DualRoundVideoMetadata { static let derivedDataKey="dualRoundVideo"; var reactions:[Int]=[]; static func decodeIfSupported(_ d:Data)->Self? {nil} }
struct DualRoundVideoDisplayEvent { init(_ e:Int) {} }
struct DualRoundVideoDisplayEncoding {static let maxEvents=1024}
struct DualRoundVideoDisplayEvents {
 var events:[DualRoundVideoDisplayEvent]; var frameWidth:Int; var frameHeight:Int; var duration:Double
 enum Check { case valid; case invalid }
 func check()->Check { .valid }
}
public enum DualRoundVideoMessageLayout {
 case failed(DualRoundVideoDisplayEvents)
 case events(DualRoundVideoDisplayEvents)
 case recorded(DualRoundVideoMetadata)
 var obscuresPicture:Bool { if case let .failed(events)=self { return events.events.isEmpty }; return false }
}
enum VideoRawExportPolicy {
 static func requiresComposition(_ f:TelegramMediaFile)->Bool {
   f.nested || f.attributes.contains { if case let .Video(_,_,_,_,_,_,m)=$0 {return m != nil}; return false }
 }
 static func hasLegacyMarker(_ a:[Any])->Bool{ a.contains { ($0 as? DerivedDataMessageAttribute)?.data["dualRoundVideo"] != nil } }
 static func requiresComposition(_ m:EngineMessage)->Bool { hasLegacyMarker(m.attributes) || m.media.compactMap{$0 as? TelegramMediaFile}.contains(where:requiresComposition) }
}
"""
# Swift public enum payload requires public fixture types.
stubs=stubs.replace("struct DualRoundVideoMetadata","public struct DualRoundVideoMetadata").replace("struct DualRoundVideoDisplayEvents","public struct DualRoundVideoDisplayEvents")
source=stubs+"\n"+"\n".join(declaration(n) for n in ["private var unavailableDisplayLayout:","private struct VideoAttributeInfo","private func videoAttributes(","private func isUnambiguousRound(","public func dualRoundVideoMessageLayout(of file:"])
tests=r"""
let valid=TelegramMediaVideoDisplayMetadata(isMalformed:false,events:[1,2])
let empty=TelegramMediaVideoDisplayMetadata(isMalformed:false,events:[])
let malformed=TelegramMediaVideoDisplayMetadata(isMalformed:true,events:[1,2])
let oversized=TelegramMediaVideoDisplayMetadata(isMalformed:false,events:Array(repeating:1,count:1025))
func video(_ round:Bool,_ m:TelegramMediaVideoDisplayMetadata?)->Attribute {
 .Video(2,Size(),round ? [.instantRoundVideo]:[],nil,nil,nil,m)
}
var checks=0
func expect(_ check:Bool,_ label:String) { checks+=1; precondition(check,label) }
func hidden(_ f:TelegramMediaFile,_ label:String) {
 expect(dualRoundVideoMessageLayout(of:f,in:nil)?.obscuresPicture==true,label)
}
func file(_ attrs:[Attribute])->TelegramMediaFile {TelegramMediaFile(attributes:attrs)}
for m in [empty, malformed, oversized] {
 hidden(file([video(true,m)]),"invalid vector")
}
for m in [valid, empty, malformed, oversized] {
 hidden(file([video(false,m)]),"non-round")
 hidden(file([video(false,nil),video(true,m)]),"plain first")
 hidden(file([video(true,nil),video(true,m)]),"round first")
 hidden(file([video(true,m),video(false,nil)]),"plain last")
 hidden(file([video(true,m),video(true,nil)]),"round last")
}
let old=file([video(true,nil)]);let plain=file([video(false,nil)])
expect(dualRoundVideoMessageLayout(of:old,in:nil)==nil,"ordinary old")
expect(dualRoundVideoMessageLayout(of:plain,in:nil)==nil,"ordinary video")
let good=file([.other,video(true,valid),.other])
expect(dualRoundVideoMessageLayout(of:good,in:nil)?.obscuresPicture==false,"one marked round")
var sticker=good;sticker.isSticker=true;hidden(sticker,"sticker")
var animation=good;animation.isAnimated=true;hidden(animation,"animation")
var voice=good;voice.isVoice=true;hidden(voice,"voice")
var nested=plain;nested.nested=true;hidden(nested,"marker in alternative")
let unrelated=EngineMessage(media:[good])
expect(dualRoundVideoMessageLayout(of:plain,in:unrelated)?.obscuresPicture==true,"cannot borrow another crop")
print("\(checks) host checks passed, production whole-attribute marker gate with scalar fixture models.")
"""
with tempfile.TemporaryDirectory() as td:
 d=Path(td);p=d/'main.swift';p.write_text(source+tests);exe=d/'test'
 subprocess.run([os.environ.get("SWIFTC","swiftc"),"-warnings-as-errors",str(p),"-o",str(exe)],check=True)
 subprocess.run([str(exe)],check=True)

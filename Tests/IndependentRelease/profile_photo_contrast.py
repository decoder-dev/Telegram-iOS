"""Focused actual-sRGB pixel contrast of expanded fixture profile navigation.

This is not a generic OCR or whole-screen HIG checker. Measure only the real
Back icon and Edit label within known native control bounds, excluding rims and
antialiasing. Does not infer contrast from theme constants.
"""
import argparse
from collections import Counter
import json
import math
from pathlib import Path
from statistics import median
import struct
import zlib
from zipfile import ZipFile, BadZipFile

from shard_evidence import EvidenceArchive

PNG_SIG=b"\x89PNG\r\n\x1a\n"
MAX_PNG=32*1024*1024
LINEAR=tuple(v/255/12.92 if v/255<=.04045 else ((v/255+.055)/1.055)**2.4 for v in range(256))


def luminance(rgb):
    return .2126*LINEAR[rgb[0]]+.7152*LINEAR[rgb[1]]+.0722*LINEAR[rgb[2]]


def contrast(a,b):
    return (max(a,b)+.05)/(min(a,b)+.05)


class SRGBPNG:
    """Read the top of actual non-interlaced 8-bit native screenshot, stdlib only."""
    def __init__(self,raw,through_y):
        if not raw.startswith(PNG_SIG) or len(raw)>MAX_PNG:raise ValueError("Invalid native PNG")
        pos=8; chunks=[]; ihdr=None; srgb=False; done=False
        while pos+12<=len(raw):
            n=struct.unpack_from(">I",raw,pos)[0];kind=raw[pos+4:pos+8]
            if pos+12+n>len(raw):raise ValueError("Truncated PNG chunk")
            content=raw[pos+8:pos+8+n]
            if zlib.crc32(kind+content)&0xffffffff!=struct.unpack_from(">I",raw,pos+8+n)[0]:raise ValueError("Invalid PNG CRC")
            if kind==b"IHDR":ihdr=content
            if kind==b"sRGB":srgb=len(content)==1
            if kind==b"IDAT":chunks.append(content)
            if kind==b"IEND":done=True;break
            pos+=12+n
        if not done or not srgb or ihdr is None or len(ihdr)!=13:
            raise ValueError("Expected actual sRGB screenshot, not ambiguous profile")
        self.width,self.height,depth,color,compression,filter_mode,interlace=struct.unpack(">IIBBBBB",ihdr)
        if not 1<=self.width<=4096 or not 1<=self.height<=4096 or depth!=8 or color not in (2,6) or compression or filter_mode or interlace:
            raise ValueError("Unsupported actual screenshot PNG format")
        self.bpp=3 if color==2 else 4
        stride=self.width*self.bpp
        count=min(self.height,max(0,through_y))
        size=count*(stride+1)
        # Bound output: only top rows are needed, even for full-length screenshot.
        data=zlib.decompressobj().decompress(b"".join(chunks),size)
        if len(data)!=size:raise ValueError("Truncated screenshot scanlines")
        self.rows=[]
        prev=bytearray(stride)
        for y in range(count):
            off=y*(stride+1); mode=data[off]; row=bytearray(data[off+1:off+1+stride])
            if mode==1:
                for i in range(self.bpp,stride):row[i]=(row[i]+row[i-self.bpp])&255
            elif mode==2:
                for i in range(stride):row[i]=(row[i]+prev[i])&255
            elif mode==3:
                for i in range(stride):row[i]=(row[i]+((prev[i]+(row[i-self.bpp] if i>=self.bpp else 0))//2))&255
            elif mode==4:
                for i in range(stride):
                    a=row[i-self.bpp] if i>=self.bpp else 0;b=prev[i];c=prev[i-self.bpp] if i>=self.bpp else 0
                    p=a+b-c;pa=abs(p-a);pb=abs(p-b);pc=abs(p-c)
                    predictor=a if pa<=pb and pa<=pc else b if pb<=pc else c
                    row[i]=(row[i]+predictor)&255
            elif mode!=0:raise ValueError("Unsupported PNG scanline filter")
            self.rows.append(row);prev=row

    def region(self,rect):
        x1,y1,x2,y2=rect
        if not 0<=x1<x2<=self.width or not 0<=y1<y2<=len(self.rows):raise ValueError("Pixel sampling outside native screenshot")
        vals=[]
        for y in range(y1,y2):
            row=self.rows[y]
            for x in range(x1,x2):
                i=x*self.bpp
                if self.bpp==4 and row[i+3]!=255:raise ValueError("Nonopaque sampled navigation pixels")
                vals.append(tuple(row[i:i+3]))
        return vals


def frame_tuple(value):
    if isinstance(value,dict):value=tuple(value.get(k) for k in ("x","y","width","height"))
    if not isinstance(value,(list,tuple)) or len(value)!=4 or not all(type(v) in (int,float) and math.isfinite(v) for v in value):
        raise ValueError("Invalid native nav control frame")
    return tuple(value)


def measure_button(image,frame,scale,threshold):
    x,y,w,h=frame_tuple(frame)
    if not 40<=h<=64 or not 40<=w<=180:raise ValueError("Unexpected expanded profile control bounds")
    def region(f):
        a,b,c,d=f
        return image.region(tuple(round(v*scale) for v in (x+a*w,y+b*h,x+c*w,y+d*h)))
    # The four inner backing patches stay off the glyph and outside perimeter
    # sheen, even for round Back and the narrower 55pt Edit pill.
    patches=[region((a,b,c,d)) for a,c in ((.30,.45),(.55,.70)) for b,d in ((.16,.24),(.76,.84))]
    backgrounds=[median(luminance(p) for p in patch) for patch in patches]
    bg_mid=median(backgrounds)
    central=region((.18,.25,.82,.75))
    # Keep only a repeated opaque near-white or near-black ink plateau, not
    # antialiased gradient pixels or the glass rim. The production expanded
    # photo navigation explicitly uses black/white press ink.
    candidates=[]
    for light in (True,False):
        extreme=[p for p in central if (min(p)>=223 if light else max(p)<=32)]
        if not extreme:continue
        color,_=Counter(extreme).most_common(1)[0]
        plateau=[p for p in extreme if max(abs(a-b) for a,b in zip(p,color))<=2]
        if not max(12,round(4*scale*scale))<=len(plateau)<=len(central)*.60:continue
        ink=median(luminance(p) for p in plateau)
        if abs(ink-bg_mid)<.055:continue
        candidates.append((min(contrast(ink,bg) for bg in backgrounds),color,len(plateau),ink))
    if not candidates:raise ValueError("No sufficiently supported solid glyph ink plateau inside actual control")
    # Opposite-polarity background cannot masquerade as ink: reject ambiguous
    # supported polarities rather than choose a favourable extreme.
    if len(candidates)!=1:raise ValueError("Ambiguous actual glyph/background polarity")
    ratio,color,count,ink=candidates[0]
    return {"ratio":ratio,"required":threshold,"passed":ratio>=threshold,"solidInkRGB":list(color),
            "solidInkPixels":count,"backingPatchLuminance":backgrounds}


def measure(raw,viewport,back,edit):
    width,height=viewport
    if not all(type(v) in (int,float) and math.isfinite(v) and v>0 for v in (width,height)):raise ValueError("Invalid actual viewport")
    if not raw.startswith(PNG_SIG) or len(raw)<24:raise ValueError("Missing actual PNG")
    pw,ph=struct.unpack_from(">II",raw,16)
    scale=pw/width
    if scale not in (2,3) or abs(ph-height*scale)>1:raise ValueError("Native PNG/AX viewport scale mismatch")
    back,edit=frame_tuple(back),frame_tuple(edit)
    for x,y,w,h in (back,edit):
        if not 0<=x<x+w<=width or not 30<=y<y+h<=160:raise ValueError("Expected actual top nav control geometry")
    if back[0]+back[2]>=edit[0] or abs(back[1]-edit[1])>2:raise ValueError("Unexpected actual nav back/edit alignment")
    image=SRGBPNG(raw,math.ceil(max(back[1]+back[3],edit[1]+edit[3])*scale)+1)
    return {"back":measure_button(image,back,scale,3.0),"edit":measure_button(image,edit,scale,4.5)}


def nodes(tree):
    if isinstance(tree,list):
        for n in tree:yield from nodes(n)
    elif isinstance(tree,dict) and tree.get("hidden") is not True:
        yield tree
        yield from nodes(tree.get("children",[]))


def geometry(raw):
    tree=list(nodes(json.loads(raw)))
    app=[n for n in tree if n.get("type")=="Application"]
    back=[n for n in tree if n.get("AXLabel") in ("Back","Назад") and n.get("type")=="Button"]
    edit=[n for n in tree if n.get("AXLabel") in ("Edit","Изм.","Изменить") and n.get("type")=="Button"]
    if len(app)!=1 or len(back)!=1 or len(edit)!=1:
        raise ValueError("Exactly one actual AX Application, Back and Edit required")
    if not any("PeerInfo.ProfileMusic.Expanded" in (n.get("AXIdentifier"),n.get("AXUniqueId")) for n in tree):
        raise ValueError("Actual expanded-photo profile AX witness missing")
    _,_,w,h=frame_tuple(app[0].get("frame"))
    return (w,h),frame_tuple(back[0].get("frame")),frame_tuple(edit[0].get("frame"))


def require_route(raw,requested,controller,expanded):
    proof=json.loads(raw)
    expected={"screen":"chat:user:1001:profile","requested":requested,"controller":controller,"viewAttached":True,"expandedRequested":expanded}
    if proof!=expected or proof.get("viewAttached") is not True or proof.get("expandedRequested") is not expanded:
        raise ValueError("Actual attached profile controller route provenance mismatch")


def inspect_profile_contrast(paths):
    """Actual static legacy light/dark and V2 light/dark default/XL captures."""
    results={};issues=[]
    try:
        with ZipFile(paths["static"]) as st,ZipFile(paths["light"]) as light,ZipFile(paths["dark"]) as dark:
            static=EvidenceArchive(st)
            for appearance,z in (("light",light),("dark",dark)):
                archive=EvidenceArchive(z)
                stem="interactions/"+appearance+"-profile-music-expanded-target"
                viewport,back,edit=geometry(archive.read(stem+".json",2**20))
                require_route(archive.read(stem+"-route.json",2**20),"v2","ProfileScreen",True)
                require_route(static.read("traits/"+appearance+"-chat-user-1001-profile-route.json",2**20),"legacy","PeerInfoScreenImpl",False)
                for label,data,v,b,e in (
                    (appearance+"-legacy-expanded",static.read("screens/"+appearance+"-chat-user-1001-profile.png",MAX_PNG+1),viewport,back,edit),
                    (appearance+"-v2-expanded",archive.read(stem+".png",MAX_PNG+1),viewport,back,edit)):
                    if "legacy" in label:
                        traits=json.loads(static.read("traits/"+appearance+"-chat-user-1001-profile.json",2**20))
                        if (traits.get("width"),traits.get("height"))!=viewport or traits.get("screen")!="chat:user:1001:profile":
                            raise ValueError("Static legacy actual geometry differs from native same-device AX")
                    results[label]=measure(data,v,b,e)
                xl="interactions/"+appearance+"-profile-music-expanded-xl-contrast"
                xv,xb,xe=geometry(archive.read(xl+".json",2**20))
                require_route(archive.read(xl+"-route.json",2**20),"v2","ProfileScreen",True)
                traits=json.loads(archive.read(xl+"-traits.json",2**20))
                if traits.get("screen")!="chat:user:1001:profile" or traits.get("largestText") is not True or traits.get("highContrast") is not True or (traits.get("width"),traits.get("height"))!=xv:
                    raise ValueError("Actual expanded XL/contrast traits missing")
                results[appearance+"-v2-expanded-xl-contrast"]=measure(archive.read(xl+".png",MAX_PNG+1),xv,xb,xe)
    except (OSError,ValueError,KeyError,TypeError,AttributeError,struct.error,zlib.error,BadZipFile) as exc:
        issues.append("profile photo contrast evidence: "+str(exc))
    for case,controls in results.items():
        for name,record in controls.items():
            if not record["passed"]:
                issues.append(f"{case} {name}: actual pixel contrast {record['ratio']:.2f}:1 < {record['required']:.1f}:1")
    if len(results)!=6:
        issues.append("missing exact six expanded-photo contrast checkpoints")
    return issues,results


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("screenshot",type=Path)
    ap.add_argument("--ax",type=Path,help="Actual corresponding screenshot AX tree")
    args=ap.parse_args()
    try:
        # Explicit historical diagnostic on the observed iPhone17 fixture only;
        # the aggregate always uses actual AX geometry and static trait binding.
        geom=geometry(args.ax.read_bytes()) if args.ax else ((402,874),(16,64,44,44),(331,64,55,44))
        result=measure(args.screenshot.read_bytes(),*geom)
    except (OSError,ValueError,zlib.error) as exc:
        print(json.dumps({"status":"NOT_VERIFIED","issue":str(exc)}));return 1
    print(json.dumps(result,indent=2))
    return int(not all(x["passed"] for x in result.values()))


if __name__=="__main__":raise SystemExit(main())

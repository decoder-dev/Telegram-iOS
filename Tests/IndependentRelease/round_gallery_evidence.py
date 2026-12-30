"""Strict real round-gallery evidence; inspect exported bytes without sending anything."""
import argparse
import hashlib
import json
import math
from pathlib import Path
import re
import subprocess
import tempfile
import zipfile

from evidence import png
from shard_evidence import EvidenceArchive, HEX64, sha256
from signature_evidence import descendants

LAYOUTS=(("mobile","cream","en",""),("narrow","graphite","ru","layouts/narrow/"),("tablet","cream","en","layouts/tablet/"))
FIXTURE={"accountId":777001,"screen":"round-video-gallery","source":"round-gallery-source.mp4","noNetworkEnqueue":True}
SOURCE_SHA="4ea36ac8b4239b0542453cc23dad422dd0178cfe5c259a1c263b7a17fcfe5399"
ID="banana.roundVideo."
APP_BUNDLE=json.loads((Path(__file__).resolve().parents[2]/"build-system/sideload-configuration.json").read_text())["bundle_id"]
MAX_BYTES=32*1024*1024
SYNTHETIC_PRIVATE_TAGS={
    "location":"+00.0000+000.0000/",
    "location-eng":"+00.0000+000.0000/",
    "make":"Banana Synthetic Fixture",
    "model":"QA-Not-a-Device",
    "title":"synthetic location marker",
}
PRIVATE_KEY_PARTS=("location","iso6709","gps","latitude","longitude","device","serial","make","model","author","artist","title","source","©xyz","©mak","©mod")


def trim_tenths(value,language):
    parsed=re.fullmatch(r"(\d+):([0-5]\d)([.,])(\d)",str(value))
    if not parsed or parsed.group(3)!=("," if language=="ru" else "."):
        raise ValueError("Actual locale-specific round trim tenths missing")
    return (int(parsed.group(1))*60+int(parsed.group(2)))*10+int(parsed.group(4))


def all_media_tags(data):
    if isinstance(data,list):
        for item in data:yield from all_media_tags(item)
    elif isinstance(data,dict):
        for key,value in data.items():
            if key=="tags" and isinstance(value,dict):
                yield from ((str(k),str(v)) for k,v in value.items())
            else:yield from all_media_tags(value)


def verify_private_metadata(before,after,source,encoded):
    # The source must really carry all deliberately fake location/device tags.
    if any(before.get("formatTags",{}).get(k)!=v for k,v in SYNTHETIC_PRIVATE_TAGS.items()):
        raise ValueError("Actual generated source missing deliberately synthetic location/device/title tags")
    # FFprobe scans stream/format/chapter/program metadata. Also reject literal
    # sentinels in raw output bytes even when a tag parser fails to expose the atom.
    sentinels={v.lower() for v in SYNTHETIC_PRIVATE_TAGS.values()}
    for key,value in after.get("tags",[]):
        if any(part in key.lower() for part in PRIVATE_KEY_PARTS) or any(marker in value.lower() for marker in sentinels) or re.search(r"[+-]\d+\.\d+[+-]\d+\.\d+(?:[+-]\d+\.\d+)?/?",value):
            raise ValueError("Actual exported MP4 retains private location/device/source/title metadata")
    raw_lower=encoded.lower()
    if any(marker.encode("utf-8") in raw_lower for marker in sentinels):
        raise ValueError("Actual output retained a raw synthetic private tag sentinel")




def getid(nodes, identifier):
    found=[n for n in nodes if identifier in (n.get("AXIdentifier"),n.get("AXUniqueId"))]
    if len(found)!=1:
        raise ValueError("Expected exactly one actual AX control: "+identifier)
    return found[0]


def bounds(node):
    box=node.get("frame") or {}
    rect=tuple(box.get(k) for k in ("x","y","width","height"))
    if not all(type(v) in (int,float) and math.isfinite(v) for v in rect) or min(rect[2:])<=0:
        raise ValueError("Invalid actual AX frame")
    return rect


def target(node, viewport, minimum=44):
    x,y,w,h=bounds(node)
    if min(w,h)<minimum or not (0<=x<x+w<=viewport[0]+1 and 0<=y<y+h<=viewport[1]+1):
        raise ValueError("Round preview target is clipped or below 44pt: "+str((x,y,w,h)))


def player(nodes, viewport, language):
    n=getid(nodes,ID+"player")
    target(n,viewport)
    _,_,w,h=bounds(n)
    if abs(w-h)>1 or w>280.5 or n.get("AXLabel")!=("Предпросмотр кружка" if language=="ru" else "Circular video preview"):
        raise ValueError("Actual bounded square circular player/label missing")
    # The frame and AX label prove geometry, visual circular clipping is reviewed in PNG/video.
    return n


def probe_media(raw):
    """Independently parse actual returned MP4; no normalized fake metadata allowed."""
    with tempfile.TemporaryDirectory() as directory:
        file=Path(directory)/"media.mp4"
        file.write_bytes(raw)
        proc=subprocess.run(["ffprobe","-v","error","-show_format","-show_streams","-show_chapters","-show_programs",
                             "-of","json",str(file)],capture_output=True,text=True,timeout=30,check=True)
        data=json.loads(proc.stdout)
    video=[s for s in data["streams"] if s.get("codec_type")=="video"]
    audio=[s for s in data["streams"] if s.get("codec_type")=="audio"]
    if len(video)!=1 or len(audio)!=1 or video[0].get("codec_name")!="h264" or "mp4" not in data["format"]["format_name"].split(","):
        raise ValueError("Actual media must contain one H264 video + audio stream in MP4")
    duration=float(data["format"]["duration"])
    if not math.isfinite(duration) or duration<=0 or int(data["format"]["size"])!=len(raw):
        raise ValueError("Actual media duration/size invalid")
    return {"width":int(video[0]["width"]),"height":int(video[0]["height"]),"duration":duration,
            "audio":True,"size":len(raw),"videoCodec":video[0]["codec_name"],"audioCodec":audio[0]["codec_name"],
            "formatTags":data["format"].get("tags",{}),"tags":list(all_media_tags(data))}


def verify(archive,commit,digest,build_id,static_archive,static_digest,static_id):
    if not re.fullmatch("[0-9a-f]{40}",commit) or not HEX64.fullmatch(digest) or sha256(archive)!=digest or not HEX64.fullmatch(static_digest) or sha256(static_archive)!=static_digest:
        raise ValueError("Round/static exact source or digest mismatch")
    if not build_id or not static_id or build_id==static_id:
        raise ValueError("Distinct native round and static build IDs required")
    with zipfile.ZipFile(archive) as zipped, zipfile.ZipFile(static_archive) as base:
        a,b=EvidenceArchive(zipped),EvidenceArchive(base)
        def read(path,limit=2**20,prefix=False):
            content=a.read(path,limit+1)
            if not prefix and len(content)>limit:raise ValueError("Oversized evidence "+path)
            return content[:limit]
        def obj(path):return json.loads(read(path))
        p=obj("shard-provenance.json")
        if read("commit.txt").strip()!=commit.encode() or read("phase.txt").strip()!=b"round-gallery" or read("status.txt").decode().splitlines()!=["stage=complete","status=0"] or p.get("phase")!="round-gallery" or p.get("commit")!=commit or p.get("buildId")!=build_id or not HEX64.fullmatch(str(p.get("ipaSha256",""))):
            raise ValueError("Invalid completed exact native round provenance")
        sp=json.loads(b.read("shard-provenance.json",2**20))
        if sp.get("commit")!=commit or sp.get("buildId")!=static_id or sp.get("phase")!="static":
            raise ValueError("Wrong separately verified static build provenance")
        def stack(raw):return [line for line in raw.decode().splitlines() if line.startswith(("Xcode ","Build version ","iOS "))]
        env=read("environment.txt")
        if env.decode().splitlines()[0]!=commit or not stack(env) or stack(env)!=stack(b.read("environment.txt",2**20)):
            raise ValueError("Different native runtime")
        if read("interaction-status.txt").strip()!=b"0" or not read("simulator-build.log",64,True) or b"Running Tests/Camera/round_video_gallery.py" not in read("preflight.log"):
            raise ValueError("Missing native round execution and source preflight")
        summary=[]
        for layout,theme,language,root in LAYOUTS:
            if read(root+"interaction-scope.txt").strip()!=b"--round-gallery":
                raise ValueError("Incorrect native round scope "+layout)
            prefix=root+"interactions/"
            stem=prefix+theme+"-round-gallery-conversion"
            # Exact native device provenance; the command receipt is not a
            # substitute for the actual gallery/preview UI and media proofs.
            udids=[line.split()[-1] for line in env.decode().splitlines()
                   if line.startswith("round-gallery "+layout+" ")]
            if len(udids)!=1 or not re.fullmatch(r"[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}",udids[0]):
                raise ValueError("Missing exact disposable round simulator provenance")
            grant=obj(prefix+"photo-permission-grant.json")
            if grant!={"udid":udids[0],"bundleId":APP_BUNDLE,"service":"photos",
                       "operation":"grant","afterKeychainReset":True,"sourceSha256":SOURCE_SHA}:
                raise ValueError("Missing scoped post-reset synthetic Photo Library permission receipt")
            cases={theme+"-round-gallery-conversion"}
            if layout=="mobile":cases.add(theme+"-round-gallery-menu-cancel")
            rows=obj(prefix+"results.json")
            if not isinstance(rows,list) or len(rows)!=len(cases) or {r.get("scenario") for r in rows}!=cases:
                raise ValueError("Incorrect exact round case manifest "+layout)
            for r in rows:
                secs=r.get("seconds")
                if r.get("passed") is not True or r.get("failure") is not None or type(secs) not in (int,float) or not math.isfinite(secs) or secs<=0:
                    raise ValueError("Actual native round case failed "+str(r))
            def capture(name):
                if not png(read(name+".png",33,True)):
                    raise ValueError("Missing real native PNG "+name)
                nodes=list(descendants(obj(name+".json")))
                if not nodes:raise ValueError("Missing real native AX tree "+name)
                return nodes
            def video(name):
                capture(name)
                movie=read(name+".mp4",32,True)
                if len(movie)<12 or movie[4:8]!=b"ftyp":raise ValueError("Missing real interaction movie "+name)
            video(stem)
            viewport=None
            export_duration=None
            for stage in ("cancel","export"):
                case=stem+"-"+stage
                marker=obj(case+"-fixture.json")
                if marker!=FIXTURE or marker.get("noNetworkEnqueue") is not True:
                    raise ValueError("Missing app-written guarded synthetic fixture marker")
                traits=obj(case+"-traits.json")
                if traits.get("screen")!="round-video-gallery" or traits.get("tablet") is not (layout=="tablet") or traits.get("largestText") is not (layout!="mobile") or traits.get("highContrast") is not (layout!="mobile"):
                    raise ValueError("Actual round layout traits missing")
                size=traits.get("width"),traits.get("height")
                if not all(type(v) in (int,float) and math.isfinite(v) and v>0 for v in size) or (layout=="narrow" and size[0]>390) or (layout=="mobile" and size[0]<=390):
                    raise ValueError("Actual device geometry wrong")
                if viewport and viewport!=size:raise ValueError("Actual viewport changed between cancel and export")
                viewport=size
                full_end=getid(capture(case+"-initial-end"),ID+"end")
                target(full_end,viewport)
                if trim_tenths(full_end.get("AXValue"),language)!=40:
                    raise ValueError("Actual initial four-second trim extent missing")
                initial=capture(case+"-preview")
                player(initial,viewport,language)
                for suffix in ("send","cancel"):
                    target(getid(initial,ID+suffix),viewport)
                actual={}
                for suffix,limits in (("start",(10,19)),("end",(30,39))):
                    n=getid(capture(case+"-"+suffix),ID+suffix)
                    target(n,viewport)
                    observed=trim_tenths(n.get("AXValue"),language)
                    if not limits[0]<=observed<=limits[1]:raise ValueError("Actual "+suffix+" trim value absent")
                    actual[suffix]=observed
                if stage=="export":
                    export_duration=(actual["end"]-actual["start"])/10
                player(capture(case+"-trimmed-preview"),viewport,language)
            if read(prefix+"round-gallery-cancelled").strip()!=b"cancelled" or obj(prefix+"cancel-observation.json")!={"encodedAbsent":True,"resultAbsent":True}:
                raise ValueError("Cancellation not independently observed without output")
            if any(ID+"player" in (n.get("AXIdentifier"),n.get("AXUniqueId")) for n in capture(stem+"-cancel-dismissed")):
                raise ValueError("Round preview remained after cancel")
            capture(stem+"-export-playing")
            playing=obj(stem+"-play-observation.json")
            target(playing,viewport)
            if ID+"play" not in (playing.get("AXIdentifier"),playing.get("AXUniqueId")) or playing.get("AXLabel")!=("Пауза" if language=="ru" else "Pause"):
                raise ValueError("Actual play operation not observed")
            source=read(prefix+"round-gallery-source.mp4",MAX_BYTES)
            encoded=read(prefix+"round-gallery-encoded.mp4",MAX_BYTES)
            hashes=obj(prefix+"raw-media-sha256.json")
            if hashlib.sha256(source).hexdigest()!=SOURCE_SHA or hashes!={"source":SOURCE_SHA,"encoded":hashlib.sha256(encoded).hexdigest()}:
                raise ValueError("Raw synthetic source/output identity mismatch")
            before=probe_media(source); after=probe_media(encoded)
            if before["width"]!=320 or before["height"]!=240 or abs(before["duration"]-4)>0.1:
                raise ValueError("Unexpected synthetic source actual media")
            verify_private_metadata(before,after,source,encoded)
            native=obj(prefix+"round-gallery-result.json")
            if native.get("round") is not True or native.get("audio") is not True or native.get("enqueued") is not False or native.get("privateMetadata") is not False:
                raise ValueError("Missing native instantRoundVideo flag, no-enqueue or private metadata proof")
            if not (16<=after["width"]==after["height"]<=480 and .3<after["duration"]<3.2 and 0<after["size"]<=MAX_BYTES
                    and after["width"]==native.get("width") and after["height"]==native.get("height") and after["size"]==native.get("size")
                    and type(native.get("duration")) in (int,float) and math.isfinite(native["duration"]) and abs(after["duration"]-native["duration"])<=.25
                    and export_duration is not None and abs(after["duration"]-export_duration)<=.25):
                raise ValueError("Actual decoded export does not match native square/trim/size metadata")
            summary.append({"layout":layout,"theme":theme,"language":language,"native_round_flag":True,
                            "source_private_markers_verified":True,"export_private_metadata":False,"actual_trim_seconds":export_duration,
                            "actual_export":{k:v for k,v in after.items() if k not in ("formatTags","tags")}})
            if layout=="mobile":
                menu=prefix+theme+"-round-gallery-menu-cancel"
                video(menu)
                asset=capture(menu+"-asset")
                route=obj(menu+"-asset-selection.json")
                if route=={"route":"modern-video-cell"}:
                    matches=[n for n in asset if n.get("AXLabel")=="Video" and str(n.get("AXValue") or "").split(", ",1)[0]=="0:04"]
                    if len(matches)!=1:raise ValueError("Actual unique 4-second video cell not proven")
                    target(matches[0],viewport)
                elif route=={"route":"legacy-videos-album"}:
                    if not any(n.get("AXLabel")=="Videos" for n in capture(menu+"-video-album")) or not any(n.get("AXLabel")=="Videos" and n.get("role") in ("AXButton","AXHeading") for n in asset):
                        raise ValueError("Actual Videos album route not proven")
                    getid(asset,"attachments.select-item")
                else:
                    raise ValueError("No actual video-specific gallery selection proof")
                selected=capture(menu+"-selected")
                if getid(selected,"attachments.selected").get("AXLabel")!="1 Selected":
                    raise ValueError("Original gallery did not select only the one synthetic asset")
                menu_nodes=capture(menu+"-menu")
                if not any(str(n.get("AXLabel","")).casefold()=="send as video message" for n in menu_nodes):
                    raise ValueError("Original gallery More round action missing")
                full_end=getid(capture(menu+"-initial-end"),ID+"end")
                target(full_end,viewport)
                if trim_tenths(full_end.get("AXValue"),language)!=40:
                    raise ValueError("Actual original synthetic gallery video extent missing")
                player(capture(menu+"-preview"),viewport,language)
                returned=capture(menu+"-returned")
                if getid(returned,"attachments.selected").get("AXLabel")!="1 Selected" or any(ID+"player" in (n.get("AXIdentifier"),n.get("AXUniqueId")) for n in returned):
                    raise ValueError("Original gallery cancel changed selection/kept round preview")
    return {"status":"VERIFIED_OFFLINE_ROUND_FIXTURE","commit":commit,"buildId":build_id,
            "conversion_cases":summary,"original_gallery_menu_cancel_verified":True,"real_network_send_verified":False}


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("archive",type=Path);ap.add_argument("--commit",required=True);ap.add_argument("--sha256",required=True);ap.add_argument("--build-id",required=True)
    ap.add_argument("--static",type=Path,required=True);ap.add_argument("--static-sha256",required=True);ap.add_argument("--static-build-id",required=True)
    args=ap.parse_args()
    try:result=verify(args.archive,args.commit,args.sha256,args.build_id,args.static,args.static_sha256,args.static_build_id)
    except (OSError,ValueError,KeyError,TypeError,AttributeError,IndexError,subprocess.SubprocessError,zipfile.BadZipFile) as exc:
        result={"status":"NOT_VERIFIED","issue":str(exc)}
    print(json.dumps(result,ensure_ascii=False,indent=2))
    return int(result["status"]!="VERIFIED_OFFLINE_ROUND_FIXTURE")


if __name__=="__main__":raise SystemExit(main())

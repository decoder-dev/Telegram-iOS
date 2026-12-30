"""Verify actual other-contact Saved pane scrolling (native AX, PNG and recording)."""
import argparse
import json
import math
from pathlib import Path
import re
from statistics import median
import zipfile

from evidence import png
from shard_evidence import EvidenceArchive, HEX64, sha256
from signature_evidence import descendants

SAVED="Избранное"
MEDIA=("Media","Медиа")
AVATAR="profile.avatar"
SCREEN="chat:user:1001:profile"
ROW=re.compile(r"\bSaved scroll item (3[0-6]|[12][0-9]|[1-9])\b")


def box(node):
    vals=tuple((node.get("frame") or {}).get(k) for k in ("x","y","width","height"))
    if not all(type(v) in (int,float) and math.isfinite(v) for v in vals) or min(vals[2:])<=0:
        return None
    return vals


def tab_node(nodes,name,selected=None):
    labels=(name,) if isinstance(name,str) else name
    for n in nodes:
        if n.get("type")!="RadioButton" or n.get("AXLabel") not in labels or str(n.get("AXValue")) not in ("0","1"):continue
        if selected is not None and (str(n.get("AXValue"))=="1") is not selected:continue
        if box(n):yield n


def tab(nodes,name,viewport,visible=True,selected=None):
    for n in tab_node(nodes,name,selected):

        f=box(n)
        if f is None:continue
        x,y,w,h=f
        if not visible or (0<=x<x+w<=viewport[0]+1 and 0<=y<y+h<=viewport[1]+1 and h>=36):
            return f
    return None


def avatar(nodes,viewport):
    for n in nodes:
        if AVATAR not in (n.get("AXUniqueId"),n.get("AXIdentifier")):continue
        f=box(n)
        if not f:continue
        x,y,w,h=f
        if min(w,h)>=50 and 0<=x+w/2<=viewport[0] and 0<=y+h/2<=viewport[1]:return f
    return None


def rows(nodes,viewport,tab_name=SAVED):
    t=tab(nodes,tab_name,viewport,selected=True)
    if not t:return {}
    boundary=t[1]+t[3]
    seen={}
    for n in nodes:
        identifier=n.get("AXUniqueId") or n.get("AXIdentifier") or ""
        if not str(identifier).startswith("message.777001.0."):continue
        f=box(n)
        if not f:continue
        text=" ".join(str(n.get(k) or "") for k in ("AXLabel","AXValue","title"))
        match=ROW.search(text)
        if not match:continue
        x,y,w,h=f
        if 0<x+w/2<viewport[0] and boundary+2<y+h/2<viewport[1]-12:
            seen[int(match.group(1))]=(identifier,f)
    if len({v[0] for v in seen.values()})!=len(seen):raise ValueError("Nonunique real Saved message identifiers")
    return seen


def move(before,after,viewport):
    a,b=rows(before,viewport),rows(after,viewport)
    ta,tb=tab(before,SAVED,viewport,selected=True),tab(after,SAVED,viewport,selected=True)
    if len(a)<2 or len(b)<2 or ta is None or tb is None or abs(ta[1]-tb[1])>5:
        raise ValueError("Missing pinned actual Saved history before/after swipe")
    if not (b.keys()-a.keys()) or not (a.keys()-b.keys()):raise ValueError("No actual visible Saved rows departed/arrived")
    change=median(b)-median(a)
    if abs(change)<1:raise ValueError("Actual history ordinals did not move")
    return change


def collapsed(expanded,pinned,viewport):
    a,b=avatar(expanded,viewport),avatar(pinned,viewport)
    t1,t2=tab(expanded,SAVED,viewport,False,selected=True),tab(pinned,SAVED,viewport,selected=True)
    if a is None or t2 is None:raise ValueError("Missing real expanded contact avatar or pinned Saved tab")
    if not (b is None or abs(a[1]-b[1])>=24 or min(a[2:])-min(b[2:])>=24):raise ValueError("Actual contact header did not collapse")
    if t1 is not None and t1[1]-t2[1]<28:raise ValueError("Actual Saved tab did not move between expanded and pinned stops")


def verify(archive,commit,digest,build_id,static_archive,static_digest,static_id):
    if not re.fullmatch("[0-9a-f]{40}",commit) or not HEX64.fullmatch(digest) or sha256(archive)!=digest or not HEX64.fullmatch(static_digest) or sha256(static_archive)!=static_digest:
        raise ValueError("Saved/static source or digest mismatch")
    if not build_id or not static_id or build_id==static_id:raise ValueError("Distinct native build IDs required")
    with zipfile.ZipFile(archive) as zipped,zipfile.ZipFile(static_archive) as base:
        a,b=EvidenceArchive(zipped),EvidenceArchive(base)
        def read(path,limit=2**20,prefix=False):
            raw=a.read(path,limit+1)
            if len(raw)>limit and not prefix:raise ValueError("Oversized Saved profile evidence")
            return raw[:limit]
        def obj(path):return json.loads(read(path))
        p=obj("shard-provenance.json")
        if read("commit.txt").strip()!=commit.encode() or read("phase.txt").strip()!=b"saved-profile" or read("status.txt").decode().splitlines()!=["stage=complete","status=0"] or p.get("phase")!="saved-profile" or p.get("commit")!=commit or p.get("buildId")!=build_id or not HEX64.fullmatch(str(p.get("ipaSha256",""))):
            raise ValueError("Invalid exact native Saved profile build provenance")
        sp=json.loads(b.read("shard-provenance.json",2**20))
        if sp.get("phase")!="static" or sp.get("commit")!=commit or sp.get("buildId")!=static_id:
            raise ValueError("Wrong separately verified static build provenance")
        def stack(raw):return [l for l in raw.decode().splitlines() if l.startswith(("Xcode ","Build version ","iOS "))]
        env=read("environment.txt")
        if env.decode().splitlines()[0]!=commit or not stack(env) or stack(env)!=stack(b.read("environment.txt",2**20)):
            raise ValueError("Saved profile native runtime differs from static")
        if read("interaction-status.txt").strip()!=b"0" or not read("simulator-build.log",64,True) or not read("preflight.log",64,True):
            raise ValueError("Missing actual Saved profile build/preflight")
        summary=[]
        for layout,appearance,prefix in (("mobile","light",""),("narrow","dark","layouts/narrow/")):
            if read(prefix+"interaction-scope.txt").strip()!=b"--saved-profile":raise ValueError("Wrong Saved profile scope")
            stem=prefix+"interactions/"+appearance+"-saved-profile-scroll"
            rr=obj(prefix+"interactions/results.json")
            if not isinstance(rr,list) or len(rr)!=1:raise ValueError("Wrong exact profile case manifest")
            row=rr[0];secs=row.get("seconds")
            if row.get("scenario")!=appearance+"-saved-profile-scroll" or row.get("passed") is not True or row.get("failure") is not None or type(secs) not in (int,float) or not math.isfinite(secs) or secs<=0:
                raise ValueError("Actual native Saved profile case failed")
            traits=obj(stem+"-traits.json")
            if traits.get("screen")!=SCREEN or traits.get("tablet") is not False or traits.get("largestText") is not (layout=="narrow") or traits.get("highContrast") is not (layout=="narrow"):
                raise ValueError("Actual Russian profile route/device accessibility traits missing")
            viewport=(traits.get("width"),traits.get("height"))
            if not all(type(v) in (int,float) and math.isfinite(v) and v>0 for v in viewport) or (layout=="narrow" and viewport[0]>390) or (layout=="mobile" and viewport[0]<=390):
                raise ValueError("Wrong actual phone class")
            def capture(suffix):
                name=stem+suffix
                if not png(read(name+".png",33,True)):raise ValueError("Missing PNG "+name)
                nodes=list(descendants(obj(name+".json")))
                if not nodes:raise ValueError("Missing actual AX tree "+name)
                return nodes
            capture("")
            movie=read(stem+".mp4",32,True)
            if len(movie)<12 or movie[4:8]!=b"ftyp":raise ValueError("Missing actual interaction recording")
            if not rows(capture("-saved-opened"),viewport):raise ValueError("Actual opened Saved thread not visible")
            exp=capture("-expanded");a1=capture("-pinned-before")
            collapsed(exp,a1,viewport)
            a2=capture("-history-up");a3=capture("-history-down")
            delta,reverse=move(a1,a2,viewport),move(a2,a3,viewport)
            if delta*reverse>=0:raise ValueError("Actual visible rows did not reverse on opposite swipe")
            alt=capture("-media")
            if not tab(alt,MEDIA,viewport,selected=True) or not tab(alt,SAVED,viewport,False,selected=False) or rows(alt,viewport,MEDIA):
                raise ValueError("Actual Media radio selection did not replace visible Saved history")
            returned=capture("-saved-return");after=capture("-return-scroll")
            again=move(returned,after,viewport)
            collapsed(capture("-expanded-return"),after,viewport)
            case=dict(layout=layout,appearance=appearance,language="ru",actual_up_ordinal_delta=delta,actual_down_ordinal_delta=reverse,actual_return_scroll_delta=again)
            if layout=="narrow":
                for i in range(1,6):
                    chat=capture(f"-pop-{i}-chat")
                    if avatar(chat,viewport) is not None or not any("chat.title" in (n.get("AXUniqueId"),n.get("AXIdentifier")) for n in chat):
                        raise ValueError("Repeated actual normal pop did not return the chat")
                    if avatar(capture(f"-pop-{i}-profile"),viewport) is None:
                        raise ValueError("Repeated actual profile reopen missing visible avatar")
                if avatar(capture("-edge-before"),viewport) is None or avatar(capture("-edge-return"),viewport) is None:
                    raise ValueError("Short real edge drag did not retain profile")
                case["actual_pop_roundtrips"]=5
                case["short_edge_drag_retained_profile"]=True
                case["post_pop_saved_scroll_delta"]=move(capture("-pop-saved-before"),capture("-pop-saved-after"),viewport)
                case["animation_timing_not_verified"]=True
            summary.append(case)
    return {"status":"VERIFIED_SAVED_PROFILE_SCROLL","commit":commit,"buildId":build_id,"cases":summary,"real_account_or_send":False}


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("archive",type=Path);ap.add_argument("--commit",required=True);ap.add_argument("--sha256",required=True);ap.add_argument("--build-id",required=True)
    ap.add_argument("--static",type=Path,required=True);ap.add_argument("--static-sha256",required=True);ap.add_argument("--static-build-id",required=True)
    args=ap.parse_args()
    try:result=verify(args.archive,args.commit,args.sha256,args.build_id,args.static,args.static_sha256,args.static_build_id)
    except (OSError,ValueError,KeyError,TypeError,AttributeError,IndexError,zipfile.BadZipFile) as exc:result={"status":"NOT_VERIFIED","issue":str(exc)}
    print(json.dumps(result,ensure_ascii=False,indent=2))
    return int(result["status"]!="VERIFIED_SAVED_PROFILE_SCROLL")


if __name__=="__main__":raise SystemExit(main())

"""Independently verify native disposable gift checkout fixture, NOT real payment."""
import argparse
import json
import math
from pathlib import Path
import re
import zipfile
from evidence import png
from shard_evidence import EvidenceArchive, sha256, HEX64
from signature_evidence import descendants

LAYOUTS=(("mobile","light","en",""),("narrow","dark","ru","layouts/narrow/"),("tablet","light","en","layouts/tablet/"))
STATES=("insufficient","sufficient","unknown")
COPY={
    "en":dict(title="Gift preview",unsent="Not sent yet",price="Price",balance="Balance",insuff="Get more Stars",unknown="Check Stars balance",unavailable="Balance unavailable",confirm="Confirm sending?",recipient="Recipient:",gift="Star gift",currency="50 Stars",approve=("Confirm send",),cancel=("Cancel",),ok=("OK",)),
    "ru":dict(title="Предпросмотр подарка",unsent="Ещё не отправлен",price="Стоимость",balance="Баланс",insuff="Пополнить баланс звёзд",unknown="Проверить баланс",unavailable="Баланс неизвестен",confirm="Подтвердить отправку?",recipient="Получатель:",gift="Подарок за звёзды",currency="50 звёзд",approve=("Подтвердить отправку",),cancel=("Отмена","Cancel"),ok=("OK","ОК","Хорошо")),
}


def text(node):
    return " ".join(str(node.get(k) or "") for k in ("AXLabel","AXValue","title"))


def nums(node):
    return {int(v) for v in re.findall(r"(?<![0-9])[0-9]+(?![0-9])",text(node))}


def bounds(node):
    f=node.get("frame") or {}
    values=tuple(f.get(k) for k in ("x","y","width","height"))
    if not all(type(v) in (int,float) and math.isfinite(v) for v in values):
        raise ValueError("Invalid gift AX frame")
    if min(values[2:])<=0:
        raise ValueError("Nonpositive gift AX frame")
    return values


def getid(nodes,id):
    matches=[n for n in nodes if id in (n.get("AXIdentifier"),n.get("AXUniqueId"))]
    if len(matches)!=1:
        raise ValueError("Expected exactly one actual gift AX control: "+id)
    return matches[0]


def actual_button(nodes,identifier):
    node=getid(nodes,identifier)
    if node.get("role")=="AXButton" and node.get("enabled") is not False:
        return node
    if node.get("role")!="AXGroup":
        raise ValueError("Gift identifier is not an actionable native button: "+identifier)
    def label(n):return " ".join(str(n.get("AXLabel") or "").replace("#","★").split())
    buttons=[n for n in nodes if n.get("role")=="AXButton" and n.get("enabled") is not False and label(n)==label(node)
             and all(abs(a-b)<=1 for a,b in zip(bounds(n),bounds(node)))]
    if len(buttons)!=1:raise ValueError("Missing genuine native gift button: "+identifier)
    return buttons[0]


def labels(nodes, choices):
    return any(n.get("AXLabel") in choices and min(bounds(n)[2:])>0 for n in nodes if n.get("AXLabel") in choices)


def verify_review(nodes,copy,state,viewport):
    title,preview,summary=[getid(nodes,id) for id in ("gift.title","gift.preview","gift.checkout.summary")]
    action,close=[actual_button(nodes,id) for id in ("gift.checkout.action","gift.close")]
    for n in (title,preview,summary,action,close):
        x,y,w,h=bounds(n)
        if not (0<=x<x+w<=viewport[0]+1 and 0<=y<y+h<=viewport[1]+1):
            raise ValueError("Gift review element is clipped outside actual viewport")
    if any(min(bounds(n)[2:])<44 for n in (action,close)):
        raise ValueError("Gift review target below 44pt")
    if copy["title"] not in text(title) or not all(v in text(preview) for v in (copy["unsent"],copy["gift"],"Мария")):
        raise ValueError("Missing localized title or explicitly unsent gift preview")
    _,ty,_,th=bounds(title);_,py,_,ph=bounds(preview);_,sy,_,sh=bounds(summary);_,ay,_,_=bounds(action)
    if py<ty+th-1 or py+ph>sy+1 or sy+sh>ay+1:
        raise ValueError("Gift title/preview/summary/action overlaps")
    if copy["price"] not in text(summary) or 50 not in nums(summary):
        raise ValueError("Missing exact price")
    if state=="insufficient" and (nums(summary)!={41,50,9} or copy["balance"] not in text(summary) or copy["insuff"] not in text(action)):
        raise ValueError("Insufficient gift state must display 41/50/9 and top-up only")
    if state=="sufficient" and (nums(summary)!={80,50} or copy["balance"] not in text(summary) or nums(action)!={50}):
        raise ValueError("Sufficient gift state must display 80/50 and price-labelled action")
    if state=="unknown" and (nums(summary)!={50} or copy["unavailable"] not in text(summary) or copy["unknown"] not in text(action)):
        raise ValueError("Unknown gift state must not imply a balance or payable action")
    return preview


def verify(path,commit,digest,build_id,static_path,static_digest,static_id):
    if not re.fullmatch("[0-9a-f]{40}",commit) or not HEX64.fullmatch(digest) or sha256(path)!=digest or not HEX64.fullmatch(static_digest) or sha256(static_path)!=static_digest:
        raise ValueError("Gift/static exact source or checksum mismatch")
    if not build_id or not static_id or build_id==static_id:
        raise ValueError("Distinct external native gift and static build IDs required")
    with zipfile.ZipFile(path) as z, zipfile.ZipFile(static_path) as base:
        a=EvidenceArchive(z); b=EvidenceArchive(base)
        def read(member,limit=2**20,prefix=False):
            raw=a.read(member,limit+1)
            if not prefix and len(raw)>limit:
                raise ValueError("Oversized gift artifact metadata: "+member)
            return raw[:limit]
        def obj(member): return json.loads(read(member))
        p=obj("shard-provenance.json")
        if read("commit.txt").decode().strip()!=commit or read("phase.txt").strip()!=b"gift" or read("status.txt").decode().splitlines()!=["stage=complete","status=0"] or p.get("phase")!="gift" or p.get("commit")!=commit or p.get("buildId")!=build_id or not HEX64.fullmatch(str(p.get("ipaSha256",""))):
            raise ValueError("Missing complete exact native gift provenance")
        sp=json.loads(b.read("shard-provenance.json",2**20))
        if sp.get("commit")!=commit or sp.get("buildId")!=static_id or sp.get("phase")!="static":
            raise ValueError("Wrong separately verified static build provenance")
        def stack(raw):return [line for line in raw.decode().splitlines() if line.startswith(("Xcode ","Build version ","iOS "))]
        env=read("environment.txt")
        if env.decode().splitlines()[0]!=commit or not stack(env) or stack(env)!=stack(b.read("environment.txt",2**20)):
            raise ValueError("Gift native runtime differs from static")
        if read("interaction-status.txt").strip()!=b"0" or not read("simulator-build.log",64,True) or b"Running Tests/Customization/banana_gift_checkout.py" not in read("preflight.log"):
            raise ValueError("Missing native execution/preflight evidence")
        summary=[]
        for layout,appearance,language,prefix in LAYOUTS:
            if read(prefix+"interaction-scope.txt").strip()!=b"--gift":
                raise ValueError("Wrong gift execution scope: "+layout)
            results=obj(prefix+"interactions/results.json")
            wanted={appearance+"-gift-"+state for state in STATES}
            if not isinstance(results,list) or len(results)!=3 or {r.get("scenario") for r in results}!=wanted:
                raise ValueError("Wrong exact gift manifest "+layout)
            for row in results:
                secs=row.get("seconds")
                if row.get("passed") is not True or row.get("failure") is not None or type(secs) not in (int,float) or not math.isfinite(secs) or secs<=0:
                    raise ValueError("Gift native scenario failed "+str(row))
            c=COPY[language]
            for state in STATES:
                stem=prefix+"interactions/"+appearance+"-gift-"+state
                traits=obj(stem+"-traits.json")
                proof=obj(stem+"-fixture.json")
                expected=dict(accountId=777001,recipientId=1001,price=50,balance={"insufficient":41,"sufficient":80,"unknown":None}[state],noNetworkCheckout=True,screen="gift-preview-"+state)
                if not isinstance(proof,dict) or any(k not in proof or proof[k]!=v for k,v in expected.items()) or proof.get("noNetworkCheckout") is not True:
                    raise ValueError("Missing exact app-written disposable gift fixture safety proof")
                if traits.get("screen")!="gift-preview-"+state or traits.get("tablet") is not (layout=="tablet") or traits.get("largestText") is not (layout!="mobile") or traits.get("highContrast") is not (layout!="mobile"):
                    raise ValueError("Missing exact actual gift traits")
                viewport=traits.get("width"),traits.get("height")
                if not all(type(v) in (int,float) and math.isfinite(v) and v>0 for v in viewport) or (layout=="narrow" and viewport[0]>390) or (layout=="mobile" and viewport[0]<=390):
                    raise ValueError("Wrong actual gift viewport")
                def capture(suffix):
                    path=stem+suffix
                    if not png(read(path+".png",33,True)):raise ValueError("Missing real gift PNG "+path)
                    nodes=list(descendants(obj(path+".json")))
                    if not nodes:raise ValueError("Missing real gift AX tree "+path)
                    return nodes
                capture("")
                movie=read(stem+".mp4",32,True)
                if len(movie)<12 or movie[4:8]!=b"ftyp":
                    raise ValueError("Missing real gift recording")
                verify_review(capture("-review"),c,state,viewport)
                if state=="insufficient":
                    alert=capture("-topup")
                    if not labels(alert,c["ok"]) or not any(n.get("AXLabel")==c["unsent"] or n.get("AXValue")==c["unsent"] for n in alert):
                        raise ValueError("Missing actual safe fixture top-up alert")
                    verify_review(capture("-returned"),c,state,viewport)
                elif state=="sufficient":
                    keyboard=capture("-keyboard")
                    def actual_key(n):
                        return (n.get("AXLabel") or "").lower() in ("q","й") and 0<bounds(n)[1]<bounds(n)[1]+bounds(n)[3]<=viewport[1]
                    if min(bounds(actual_button(keyboard,"gift.keyboard.done"))[2:])<44 or "QA unsent gift" not in text(getid(keyboard,"gift.message")) or not any(actual_key(n) for n in keyboard):
                        raise ValueError("Missing real keyboard Done target and typed draft")
                    done=capture("-done")
                    preview=verify_review(done,c,state,viewport)
                    if any("gift.keyboard.done" in (n.get("AXIdentifier"),n.get("AXUniqueId")) for n in done) or "QA unsent gift" not in text(preview) or any(actual_key(n) for n in done):
                        raise ValueError("Keyboard Done did not simply preserve unsent draft")
                    for phase in ("cancel","fixture-confirm"):
                        alert=capture("-"+phase+"-alert")
                        if not labels(alert,c["approve"]) or not labels(alert,c["cancel"]) or not any(all(v in text(n) for v in (c["confirm"],c["recipient"],c["price"],c["gift"],"Мария",c["currency"])) for n in alert):
                            raise ValueError("Missing separate price confirmation/cancel controls")
                        if "QA unsent gift" not in text(verify_review(capture("-"+phase+"-returned"),c,state,viewport)):
                            raise ValueError("Checkout review did not retain actual unsent draft")
                else:
                    verify_review(capture("-retry"),c,state,viewport)
                closed=capture("-closed")
                if any(any(str(n.get(k) or "").startswith("gift.") for k in ("AXIdentifier","AXUniqueId")) for n in closed):
                    raise ValueError("Gift sheet remained after close")
                summary.append({"layout":layout,"appearance":appearance,"language":language,"state":state})
    return {"status":"VERIFIED_OFFLINE_FIXTURE","commit":commit,"buildId":build_id,"cases":summary,"real_purchase_or_gift_send_verified":False}


def main():
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("archive",type=Path);ap.add_argument("--commit",required=True);ap.add_argument("--sha256",required=True);ap.add_argument("--build-id",required=True)
    ap.add_argument("--static",type=Path,required=True);ap.add_argument("--static-sha256",required=True);ap.add_argument("--static-build-id",required=True)
    args=ap.parse_args()
    try:result=verify(args.archive,args.commit,args.sha256,args.build_id,args.static,args.static_sha256,args.static_build_id)
    except (OSError,ValueError,KeyError,TypeError,AttributeError,IndexError,zipfile.BadZipFile) as exc:result={"status":"NOT_VERIFIED","issue":str(exc)}
    print(json.dumps(result,ensure_ascii=False,indent=2))
    return int(result["status"]!="VERIFIED_OFFLINE_FIXTURE")


if __name__=="__main__":raise SystemExit(main())

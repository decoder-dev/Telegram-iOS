#!/usr/bin/env python3
"""Verify the additive, real simulator Archive/Saved and individual-lock shard.

This does not substitute for the original native 91+8+2 release matrix, the
Mac ArchiveLock session suite, or actual forum/multiple-account interactions.
"""
import argparse
import hashlib
import json
import math
from pathlib import Path
import re
import struct
from zipfile import ZipFile, BadZipFile

ARCHIVE = "Archived Chats"
SAVED = "Saved Messages"
PEER = "Мария Козлова"
ARCHIVED = "Заметки о поездке"
ARCHIVE_SECRETS = (ARCHIVED, "Robin", "Фотографии с поездки — в альбоме.", "Offline search fixture")
SAVED_SECRETS = ("https://example.com/design", "Эскиз интерфейса", "Список чатов: системная типографика")
INDIVIDUAL_SECRETS = ("Жду фотографий с поездки", "Как идёт работа над новым дизайном")
CASES = ("archive-scope-containment", "individual-preview-containment")
ARCHIVE_CHECKPOINTS = (
    "before", "ordinary-archive", "cold-hidden", "settings-hidden", "settings-revealed",
    "revealed", "tap-locked", "tap-cancelled", "preview-locked", "preview-cancelled",
    "unlocked", "relocked", "saved-locked", "saved-cancelled", "saved-unlocked", "saved-relocked",
    "management-menu", "management-prompt", "management-removed",
)
INDIVIDUAL_CHECKPOINTS = (
    "before", "redacted", "reference-menu", "remove-locked", "remove-cancelled", "unlocked", "relocked",
)


def descendants(tree):
    if isinstance(tree, list):
        for node in tree:
            yield from descendants(node)
    elif isinstance(tree, dict) and tree.get("hidden") is not True:
        yield tree
        yield from descendants(tree.get("children", []))


def visible(tree):
    return [n for n in descendants(tree) if isinstance(n.get("frame"), dict)
            and all(type(n["frame"].get(k)) in (int,float) and math.isfinite(n["frame"][k])
                    and n["frame"][k] > 0 for k in ("width","height"))]


def text(node):
    return " ".join(str(node.get(k) or "") for k in ("AXLabel","AXValue","title","AXHint"))


def label(tree, expected):
    if not any(n.get("AXLabel")==expected for n in visible(tree)):
        raise ValueError("Missing visible actual AX label "+expected)


def forbid(tree, markers):
    if any(marker in text(n) for n in descendants(tree) for marker in markers):
        raise ValueError("Protected fixture content appears in native AX")


def row(tree, expected):
    matches=[n for n in visible(tree) if n.get("type")=="Button" and (n.get("AXLabel") or "").split("\n")[0]==expected]
    if len(matches)!=1 or matches[0].get("enabled") is not True or min(matches[0]["frame"][k] for k in ("width","height"))<44:
        raise ValueError("Missing, duplicated or invalid real row "+expected)
    return matches[0]


def no_row(tree, expected):
    if any(n.get("type")=="Button" and (n.get("AXLabel") or "").split("\n")[0]==expected for n in visible(tree)):
        raise ValueError("Hidden protected row is still present: "+expected)


def control(tree, ident, roles):
    matches=[n for n in visible(tree) if ident in (n.get("AXIdentifier"),n.get("AXUniqueId")) and n.get("type") in roles]
    if len(matches)!=1 or min(matches[0]["frame"][k] for k in ("width","height"))<44:
        raise ValueError("Missing or invalid native protection control "+ident)
    return matches[0]


def password_screen(tree, heading):
    label(tree,heading)
    control(tree,"archive.unlock.password",("TextField","SecureTextField"))
    submit=control(tree,"archive.unlock.submit",("Button",))
    control(tree,"archive.unlock.close",("Button",))
    reset=control(tree,"archive.unlock.reset",("Button",))
    if reset.get("AXLabel")!="Reset Password" or reset.get("enabled") is not True:
        raise ValueError("Missing enabled native Reset Password control")
    reset_y=reset["frame"].get("y")
    submit_y=submit["frame"].get("y")
    if (not all(type(y) in (int,float) and math.isfinite(y) for y in (reset_y,submit_y))
            or reset_y<submit_y+submit["frame"]["height"]):
        raise ValueError("Reset Password target overlaps native Unlock control")


def verify_reveal_input(log, settings_tree):
    """Bind the native UI checkpoint to ten counted physical input receipts.

    Host receipt timing measures the driver, not in-app recognition: the full
    native revealed-row/password/cancel/relock checkpoints remain mandatory.
    """
    lines=log.splitlines()
    number=r"[0-9]+(?:\.[0-9]+)?"
    frame_match=re.fullmatch(r"target=Settings RadioButton frame=\(("+number+r"), ("+number+r"), ("+number+r"), ("+number+r")\)",lines[0] if lines else "")
    if (len(lines)<15 or frame_match is None
            or lines[1]!="steps=10 cache=perBatch native_tap_style=simulator"
            or lines[2]!="step=tap --label Settings --element-type RadioButton --tap-style simulator --post-delay 0.08"):
        raise ValueError("Incorrect native rapid reveal target or command")
    selected=[n for n in visible(settings_tree) if n.get("AXLabel")=="Settings" and n.get("type")=="RadioButton"]
    apps=[n for n in visible(settings_tree) if n.get("type")=="Application"]
    if len(selected)!=1 or selected[0].get("enabled") is not True or len(apps)!=1:
        raise ValueError("Missing enabled exact native Settings tab or application frame")
    label(settings_tree,"Devices")
    if any(n.get("AXLabel")==SAVED for n in visible(settings_tree)):
        raise ValueError("Saved Messages already visible before native reveal input")
    forbid(settings_tree,ARCHIVE_SECRETS+SAVED_SECRETS)
    observed=tuple(float(g) for g in frame_match.groups())
    def geometry(node):
        f=node["frame"]
        coords=tuple(f.get(k) for k in ("x","y","width","height"))
        if any(type(c) not in (int,float) or not math.isfinite(c) for c in coords):
            raise ValueError("Invalid Settings geometry in native AX")
        return coords
    x,y,w,h=geometry(selected[0])
    ax,ay,aw,ah=geometry(apps[0])
    if (any(not math.isfinite(c) for c in observed)
            or any(abs(a-b)>0.5 for a,b in zip(observed,(x,y,w,h)))
            or min(w,h,observed[2],observed[3])<44 or ax>x or ay>y
            or x+w>ax+aw or y+h>ay+ah or y+h/2<ay+ah*0.75):
        raise ValueError("Rapid reveal target does not match native bottom Settings tab")
    starts=[]
    receipts=[]
    completed=[]
    prev=-1.0
    for item in lines[3:-1]:
        entry=re.fullmatch(r"([0-9]+\.[0-9]{3}) (.*)",item)
        if entry is None:
            raise ValueError("Invalid native reveal transcript timestamp")
        elapsed=int(entry[1].replace(".",""))
        if elapsed<prev:
            raise ValueError("Non-monotonic native reveal transcript")
        prev=elapsed
        if "Performing HID event..." in entry[2]:
            if completed or len(starts)!=len(receipts) or entry[2].count("Performing HID event...")!=1:
                raise ValueError("Out-of-order or duplicated native reveal dispatch")
            starts.append(elapsed)
        if "HID event performed successfully." in entry[2]:
            if completed or len(starts)!=len(receipts)+1 or entry[2].count("HID event performed successfully.")!=1:
                raise ValueError("Out-of-order or duplicated native reveal receipt")
            receipts.append(elapsed)
        if entry[2].strip()=="✓ Batch completed successfully (10 steps)":
            if len(starts)!=10 or len(receipts)!=10 or completed:
                raise ValueError("Out-of-order or duplicated native reveal batch completion")
            completed.append(elapsed)
    if len(starts)!=10 or len(receipts)!=10 or len(completed)!=1 or completed[0]<receipts[-1]:
        raise ValueError("Incomplete, duplicate or invalid native reveal receipts")
    gap_match=re.fullmatch(r"host_receipt_gaps_seconds=([0-9]+\.[0-9]{3}(?:,[0-9]+\.[0-9]{3}){8})",lines[-1])
    if gap_match is None:
        raise ValueError("Missing exact native reveal driver cadence")
    gaps=[int(value.replace(".","")) for value in gap_match[1].split(",")]
    # Receipt timestamps and gaps were independently rounded to milliseconds.
    if any(abs(g-(b-a))>2 for g,a,b in zip(gaps,receipts,receipts[1:])):
        raise ValueError("Native reveal driver cadence does not match counted receipts")
    # Only the elapsed interval after a complete HID submission and before
    # the next true dispatch is a conservative driver-idle witness.
    return (x,y,w,h),max(start-end for end,start in zip(receipts,starts[1:]))


def verify_archive(trees):
    before=trees["before"]
    if ARCHIVED not in text(row(before,ARCHIVE)) or SAVED_SECRETS[0] not in text(row(before,SAVED)):
        raise ValueError("Missing actual unprotected lookup/preview positive control")
    row(trees["ordinary-archive"],ARCHIVED)
    for key in ("cold-hidden","relocked"):
        tree=trees[key]
        row(tree,PEER)
        no_row(tree,ARCHIVE)
        no_row(tree,SAVED)
        forbid(tree,ARCHIVE_SECRETS+SAVED_SECRETS)
    for key in ("settings-hidden","saved-relocked"):
        tree=trees[key]
        label(tree,"Devices")
        no_row(tree,SAVED)
        forbid(tree,SAVED_SECRETS)
    row(trees["settings-revealed"],SAVED)
    for key in ("revealed","tap-cancelled","preview-cancelled"):
        tree=trees[key]
        native=row(tree,ARCHIVE)
        if native.get("AXLabel")!=ARCHIVE or native.get("AXValue") not in (None,""):
            raise ValueError("Archive is not title-only while revealed and locked")
        no_row(tree,SAVED)
        forbid(tree,ARCHIVE_SECRETS+SAVED_SECRETS)
    for key in ("tap-locked","preview-locked"):
        tree=trees[key]
        password_screen(tree,"Archive Is Locked")
        forbid(tree,ARCHIVE_SECRETS+SAVED_SECRETS)
    row(trees["unlocked"],ARCHIVED)
    password_screen(trees["saved-locked"],"Saved Messages Are Protected")
    forbid(trees["saved-locked"],SAVED_SECRETS)
    label(trees["saved-cancelled"],"Devices")
    forbid(trees["saved-cancelled"],SAVED_SECRETS)
    # The real Saved Messages surface is either its chat or the native profile
    # with Chats/Links panes. Its outer Settings row alone is not proof.
    saved=visible(trees["saved-unlocked"])
    if not (any("chat.title" in (n.get("AXIdentifier"),n.get("AXUniqueId")) and n.get("AXLabel")==SAVED for n in saved)
            or any(n.get("AXLabel")=="Links" for n in saved)):
        raise ValueError("Missing actual unlocked Saved Messages surface")
    label(trees["management-menu"],"Remove Archive Password")
    label(trees["management-prompt"],"Remove Archive Password")
    if not any(n.get("type") in ("TextField","SecureTextField") and "archive.password.input" in (n.get("AXIdentifier"),n.get("AXUniqueId")) for n in visible(trees["management-prompt"])):
        raise ValueError("Missing actual native Archive password removal input")
    forbid(trees["management-prompt"],ARCHIVE_SECRETS+SAVED_SECRETS)
    removed=trees["management-removed"]
    if ARCHIVED not in text(row(removed,ARCHIVE)) or SAVED_SECRETS[0] not in text(row(removed,SAVED)):
        raise ValueError("Actual password removal did not restore ordinary previews")


def verify_individual(trees):
    if INDIVIDUAL_SECRETS[0] not in text(row(trees["before"],PEER)):
        raise ValueError("Missing native individual pre-lock preview positive control")
    for key in ("redacted","remove-cancelled","relocked"):
        row(trees[key],PEER)
        forbid(trees[key],INDIVIDUAL_SECRETS)
    label(trees["reference-menu"],"Remove Chat Lock")
    forbid(trees["reference-menu"],INDIVIDUAL_SECRETS)
    password_screen(trees["remove-locked"],"Locked Chat")
    forbid(trees["remove-locked"],INDIVIDUAL_SECRETS)
    if not any(str(n.get("AXUniqueId") or "").startswith("message.") and INDIVIDUAL_SECRETS[0] in text(n) for n in visible(trees["unlocked"])):
        raise ValueError("Missing real previously protected chat history after authentication")


def verify_route(route, tablet=False):
    if (route.get("screen")!="chats" or route.get("accountId")!=777001 or route.get("controller")!="ChatListV2Screen"
            or route.get("viewAttached") is not True or route.get("rootTabSelected") is not True
            or not all(type(route.get(k)) in (float,int) and math.isfinite(route[k]) and route[k]>0 for k in ("width","height"))
):
        raise ValueError("Native root V2 renderer not proven")


def verify_tablet(first, second):
    for tree,master,detail in ((first,"Виктор Кравцов",PEER),(second,PEER,"Виктор Кравцов")):
        source=row(tree,master)
        titles=[n for n in visible(tree) if "chat.title" in (n.get("AXIdentifier"),n.get("AXUniqueId")) and n.get("AXLabel")==detail]
        if len(titles)!=1:
            raise ValueError("Native tablet detail selection not proven")
        if source["frame"]["x"]+source["frame"]["width"]>titles[0]["frame"]["x"]+2:
            raise ValueError("Native tablet master/detail not side by side")
    if not any(str(n.get("AXUniqueId") or "").startswith("message.") and "Спасибо, посмотрю вечером" in text(n) for n in visible(second)):
        raise ValueError("Second actual tablet chat history absent")


def verify(artifact,digest,commit,build_id):
    if not re.fullmatch("[0-9a-f]{40}",commit) or not re.fullmatch("[0-9a-f]{64}",digest) or not build_id.strip():
        raise ValueError("Expected full commit, archive SHA256 and external native build ID")
    hasher=hashlib.sha256()
    with Path(artifact).open("rb") as source:
        for chunk in iter(lambda:source.read(1024*1024),b""):
            hasher.update(chunk)
    if hasher.hexdigest()!=digest:
        raise ValueError("Archive digest mismatch")
    with ZipFile(artifact) as z:
        if len(z.namelist())!=len(set(z.namelist())):
            raise ValueError("Duplicate native archive paths")
        def read(name,limit=4*1024*1024):
            info=z.getinfo(name)
            if not 0<info.file_size<=limit:
                raise ValueError("Invalid evidence size "+name)
            return z.read(name)
        def prefix(name,count):
            if z.getinfo(name).file_size<count:
                raise ValueError("Truncated "+name)
            with z.open(name) as f:
                return f.read(count)
        def obj(name):
            return json.loads(read(name))
        def png(name):
            header=prefix(name,33)
            if header[:16]!=b"\x89PNG\r\n\x1a\n\0\0\0\rIHDR" or not all(struct.unpack(">II",header[16:24])):
                raise ValueError("Invalid native PNG "+name)
        def ax(name):
            png(name+".png")
            tree=obj(name+".json")
            if not visible(tree):
                raise ValueError("Missing real native accessibility tree "+name)
            return tree
        if (read("commit.txt").decode().strip()!=commit or read("phase.txt").decode().strip()!="archive-containment"
                or read("status.txt").decode().splitlines()!=["stage=complete","status=0"]
                or read("interaction-scope.txt").decode().strip()!="--archive-containment"
                or read("interaction-status.txt").decode().strip()!="0"):
            raise ValueError("Wrong source, scope or incomplete native shard")
        provenance=obj("shard-provenance.json")
        if (provenance.get("commit")!=commit or provenance.get("buildId")!=build_id
                or provenance.get("phase")!="archive-containment" or not re.fullmatch("[0-9a-f]{64}",str(provenance.get("ipaSha256")))):
            raise ValueError("Native build provenance mismatch")
        if not read("environment.txt").decode().splitlines()[0]==commit or not prefix("simulator-build.log",64) or not prefix("preflight.log",64):
            raise ValueError("Missing exact native environment evidence")
        expected={f"{appearance}-{case}" for appearance in ("light","dark") for case in CASES}
        results=obj("interactions/results.json")
        if not isinstance(results,list) or len(results)!=len(expected) or {r.get("scenario") for r in results}!=expected:
            raise ValueError("Incorrect native protection scenario inventory")
        for result in results:
            seconds=result.get("seconds")
            if result.get("passed") is not True or result.get("failure") is not None or type(seconds) not in (int,float) or not math.isfinite(seconds) or seconds<=0:
                raise ValueError("Failed native protection scenario")
            stem="interactions/"+result["scenario"]
            ax(stem)
            if prefix(stem+".mp4",12)[4:8]!=b"ftyp":
                raise ValueError("Invalid native scenario video")
        for appearance in ("light","dark"):
            for stem,stages in (("archive-containment",("initial","cold")),("individual-containment",("initial",))):
                for stage in stages:
                    route=obj(f"interactions/{appearance}-{stem}-{stage}-route.json")
                    verify_route(route)
            archive_trees={k:ax(f"interactions/{appearance}-archive-containment-{k}") for k in ARCHIVE_CHECKPOINTS}
            for checkpoint in ("archive","saved","management"):
                trace=f"interactions/{appearance}-archive-containment-{checkpoint}-reveal-input"
                fresh_frame,fresh_idle=verify_reveal_input(read(trace+".log").decode(),obj(trace+".ax.json"))
                stalled=trace+"-timing-invalid"
                preserved={name for name in z.namelist() if name.startswith(stalled)}
                if preserved:
                    required={stalled+".log",stalled+".ax.json",stalled+".after.ax.json",stalled+".wait.json"}
                    if preserved!=required:
                        raise ValueError("Incomplete or repeated timing-invalid native trial evidence")
                    failed_wait=obj(stalled+".wait.json")
                    if (not isinstance(failed_wait,dict)
                            or set(failed_wait)!={"reason","elapsed_ms","hidden_reads","other_reads"}
                            or failed_wait["reason"]!="revealed actual Saved Messages Settings row did not appear"
                            or type(failed_wait["elapsed_ms"]) is not int or failed_wait["elapsed_ms"]<15000
                            or type(failed_wait["hidden_reads"]) is not int or failed_wait["hidden_reads"]<1
                            or type(failed_wait["other_reads"]) is not int or failed_wait["other_reads"]!=0):
                        raise ValueError("Missing complete clean hidden-row wait evidence")
                    failed_log=read(stalled+".log").decode()
                    failed_frame,idle=verify_reveal_input(failed_log,obj(stalled+".ax.json"))
                    after_frame,_=verify_reveal_input(failed_log,obj(stalled+".after.ax.json"))
                    if (idle<=402 or fresh_idle>402 or failed_frame!=after_frame or failed_frame!=fresh_frame
                            or obj(stalled+".after.ax.json")!=obj(trace+".ax.json")):
                        raise ValueError("Invalid recovery: no proven driver stall on the same hidden Settings target")
            verify_archive(archive_trees)
            verify_individual({k:ax(f"interactions/{appearance}-individual-containment-{k}") for k in INDIVIDUAL_CHECKPOINTS})
        layout="layouts/tablet/"
        if not any(re.fullmatch(r"archive-containment tablet com\.apple\.CoreSimulator\.SimDeviceType\.iPad[^ ]* [0-9A-Fa-f-]{36}",line) for line in read("environment.txt").decode().splitlines()):
            raise ValueError("Actual selected iPad simulator model not proven")
        if read(layout+"interaction-scope.txt").decode().strip()!="--archive-containment-tablet":
            raise ValueError("Wrong tablet interaction scope")
        tablet_results=obj(layout+"interactions/results.json")
        if not isinstance(tablet_results,list) or len(tablet_results)!=1:
            raise ValueError("Incorrect tablet interaction inventory")
        result=tablet_results[0]
        seconds=result.get("seconds")
        if result.get("scenario")!="light-archive-tablet-master-selection" or result.get("passed") is not True or result.get("failure") is not None or type(seconds) not in (int,float) or not math.isfinite(seconds) or seconds<=0:
            raise ValueError("Failed tablet interaction")
        stem=layout+"interactions/"+result["scenario"]
        ax(stem)
        if prefix(stem+".mp4",12)[4:8]!=b"ftyp":
            raise ValueError("Invalid native tablet video")
        verify_route(obj(layout+"interactions/light-archive-containment-tablet-route.json"),tablet=True)
        verify_tablet(ax(layout+"interactions/tablet-master-first"),ax(layout+"interactions/tablet-master-second"))
    return {"status":"VERIFIED_ARCHIVE_CONTAINMENT","commit":commit,"build_id":build_id,"native_interactions":len(expected)+1}


if __name__=="__main__":
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("artifact",type=Path)
    parser.add_argument("--sha256",required=True)
    parser.add_argument("--commit",required=True)
    parser.add_argument("--build-id",required=True)
    args=parser.parse_args()
    try:
        output=verify(args.artifact,args.sha256,args.commit,args.build_id)
    except (OSError,ValueError,KeyError,TypeError,IndexError,BadZipFile) as error:
        output={"status":"NOT_VERIFIED","issue":str(error)}
    print(json.dumps(output))
    raise SystemExit(0 if output["status"]=="VERIFIED_ARCHIVE_CONTAINMENT" else 1)

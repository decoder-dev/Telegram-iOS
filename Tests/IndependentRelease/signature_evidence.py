#!/usr/bin/env python3
"""Verify all three baseline native shards plus a separate Signature shard."""
import argparse
import json
import math
import re
import sys
from pathlib import Path
import zipfile
from shard_evidence import inspect_shards, PHASES, EvidenceArchive, sha256, HEX64
from evidence import png
from profile_photo_contrast import inspect_profile_contrast
from static_capture_guard import inspect_static_guard
from system_settings_toggle import verify_toggle_evidence, verify_original_capture, capture_name, verify_dispatch
# Recheck the immutable archived native trees, not the interaction PASS marker.
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "tools"))
from signature_profile_accessibility import verify_gallery_scope, verify_profile_surface

CASES = ("signature-adaptive-navigation", "signature-profile-transitions",
         "signature-studio-roundtrip", "signature-shelf-routes")
CHECKPOINTS = {
    "signature-nav-expanded": ("chat.title", "chat.input"),
    "signature-nav-compact": ("chat.title", "chat.input"),
    "signature-nav-restored": ("chat.title", "chat.input"),
    "signature-dialogue-pinned": ("chat.title","chat.pinned","chat.pinned.dismiss","chat.input"),
    "signature-dialogue-pinned-jump": ("chat.title","chat.input"),
    "signature-profile-open": ("PeerInfo.ProfileMusic",),
    "signature-chat-photo": ("gallery.back",),
    "signature-profile-expanded": ("profile.photo.expanded",),
    "signature-profile-photo": ("gallery.back",),
    "signature-profile-dismissed": ("profile.photo.expanded","PeerInfo.ProfileMusic.Expanded"),
    "signature-profile-return": ("chat.title",),
    "signature-studio-cream-choice": ("studio.theme.3.selected",),
    "signature-studio-graphite-choice": ("studio.theme.4.selected",),
    "signature-studio-cream": (),
    "signature-studio-graphite": (),
    **{f"signature-studio-merge-{stage}": () for stage in ("reset","cancel","apply")},
    **{f"signature-studio-controls-{stage}-preview": () for stage in ("reset","cancel","apply")},
    "signature-studio-applied": ("theme.selected",),
    "signature-shelf-important-default-off": ("search.open",),
    "signature-shelf-important": ("banana.shelf.important","search.open"),
    "signature-shelf-important-disabled": ("banana.shelf.drafts","banana.shelf.replyLater","search.open"),
    "signature-shelf-privacy-enabled": ("banana.shelf.important","banana.shelf.drafts","banana.shelf.replyLater","search.open"),
    "signature-shelf-important-restored-off": ("search.open",),
    "signature-shelf-drafts": ("banana.shelf.drafts",),
    "signature-shelf-reply-later": ("banana.shelf.replyLater",),
    "signature-shelf-search-hidden": ("search.field",),
    "signature-shelf-protected": (),
}


def descendants(tree):
    if isinstance(tree, list):
        for node in tree:
            yield from descendants(node)
    elif isinstance(tree, dict) and tree.get("hidden") is not True:
        yield tree
        yield from descendants(tree.get("children", []))


def native_target_rect(tree,ident):
    matches=[n for n in descendants(tree) if ident in (n.get("AXIdentifier"),n.get("AXUniqueId"))]
    if len(matches)!=1 or matches[0].get("type")!="Button" or not matches[0].get("AXLabel"):
        raise ValueError("Expected one labelled native button: "+ident)
    r=tuple((matches[0].get("frame") or {}).get(k) for k in ("x","y","width","height"))
    if not all(type(v) in (int,float) and math.isfinite(v) for v in r) or min(r[2:])<44:
        raise ValueError("Invalid real button geometry: "+ident)
    return r


def verify_pin_native(tree):
    a=native_target_rect(tree,"chat.pinned");b=native_target_rect(tree,"chat.pinned.dismiss")
    if min(a[0]+a[2],b[0]+b[2])>max(a[0],b[0]) and min(a[1]+a[3],b[1]+b[3])>max(a[1],b[1]):
        raise ValueError("Overlapping native pinned targets")
    return a


def verify_search_shelf(tree):
    field=native_target_rect(tree,"search.open")
    shelf=native_target_rect(tree,"banana.shelf.important")
    if field[1]+field[3]>shelf[1]+.01:
        raise ValueError("Search is not above the live shelf")


def verify_important_off(tree, *, expect_other=False):
    if any("banana.shelf.important" in (n.get("AXIdentifier"), n.get("AXUniqueId")) for n in descendants(tree)):
        raise ValueError("Disabled Important remains an accessibility target")
    search=native_target_rect(tree,"search.open")
    if expect_other:
        for identifier in ("banana.shelf.drafts","banana.shelf.replyLater"):
            other=native_target_rect(tree,identifier)
            if search[1]+search[3]>other[1]+.01:
                raise ValueError("Search overlaps another shelf action after disabling Important")


def verify_shelf_redaction(before, after):
    # This name and these strings belong only to the disposable simulator fixture.
    def row(tree):
        rows = [n for n in descendants(tree) if n.get("type") == "Button"
                and (n.get("AXLabel") or "").split("\n")[0] == "Мария Козлова"]
        if len(rows) != 1 or not rows[0].get("enabled"):
            raise ValueError("Expected one actual enabled draft peer row")
        rect = rows[0].get("frame") or {}
        if not all(type(rect.get(k)) in (int, float) and math.isfinite(rect[k]) and rect[k] >= 44 for k in ("width", "height")):
            raise ValueError("Invalid draft peer row geometry")
        return rows[0]
    if "signature shelf draft" not in (row(before).get("AXValue") or ""):
        raise ValueError("Missing unprotected draft control")
    row(after)
    if any(secret in str(n.get(k) or "") for n in descendants(after)
           for k in ("AXLabel", "AXValue", "title", "AXHint")
           for secret in ("signature shelf draft", "Как идёт работа над новым дизайном")):
        raise ValueError("Protected preview exposed in native chat list")


def verify_adaptive_geometry(trees):
    def one(nodes,identifier):
        found=[n for n in descendants(nodes) if identifier in (n.get("AXIdentifier"),n.get("AXUniqueId"))]
        if len(found)!=1:raise ValueError("Expected one real native "+identifier)
        return found[0]
    def rect(n):
        f=n.get("frame") or {}
        values=tuple(f.get(k) for k in ("x","y","width","height"))
        if not all(type(v) in (int,float) and math.isfinite(v) for v in values) or min(values[2:])<=0:
            raise ValueError("Invalid native adaptive geometry")
        return values
    titles=[];editors=[]
    for tree in trees:
        title=one(tree,"chat.title");editor=one(tree,"chat.input");attachment=one(tree,"chat.attachment")
        if editor.get("role") not in ("AXTextArea","AXTextField") and editor.get("type") not in ("TextArea","TextField"):
            raise ValueError("Signature composer is not the native editable field")
        t,e,a=rect(title),rect(editor),rect(attachment)
        if min(t[2:])<44 or min(a[2:])<44:
            raise ValueError("Native title or attachment below 44pt")
        for n in descendants(tree):
            if "chat.ai-editor" in (n.get("AXIdentifier"),n.get("AXUniqueId")):
                ai=rect(n)
                if min(ai[2:])<44 or (min(a[0]+a[2],ai[0]+ai[2])>max(a[0],ai[0]) and min(a[1]+a[3],ai[1]+ai[3])>max(a[1],ai[1])):
                    raise ValueError("Native AI overlaps attachment or is below 44pt")
        titles.append(t);editors.append(e)
    if titles[1][2]>titles[0][2]-4 or abs(titles[2][2]-titles[0][2])>1 or any(any(abs(x-y)>1 for x,y in zip(editors[0],e)) for e in editors[1:]):
        raise ValueError("Native navigation compact/restore or stable composer geometry not proven")
    def anchor(tree):
        found=[n for n in descendants(tree) if str(n.get("AXUniqueId") or "").startswith("message.") and any("Жду фотографий с поездки" in str(n.get(k) or "") for k in ("AXLabel","AXValue","title"))]
        if len(found)!=1:raise ValueError("Actual latest fixture message not unique")
        return found[0].get("AXUniqueId"),rect(found[0])
    original,restored=anchor(trees[0]),anchor(trees[2])
    if original[0]!=restored[0] or abs(original[1][1]-restored[1][1])>32:
        raise ValueError("Native bottom history anchor did not return")


def inspect_signature(paths, commit, sums, ids):
    phases = (*PHASES, "signature")
    if any(set(x) != set(phases) for x in (paths, sums, ids)):
        return ["all four exact shards/checksums/build IDs required"], {}
    if len(set(ids.values())) != 4 or any(not str(x).strip() for x in ids.values()):
        return ["four distinct external native build IDs required"], {}
    issues, summary = inspect_shards(*(
        {p: x[p] for p in PHASES} if isinstance(x, dict) else x
        for x in (paths, commit, sums, ids)))
    try:
        if not HEX64.fullmatch(sums["signature"]) or sha256(paths["signature"]) != sums["signature"]:
            raise ValueError("signature published SHA mismatch")
        with zipfile.ZipFile(paths["signature"]) as z, zipfile.ZipFile(paths["static"]) as baseline:
            archive = EvidenceArchive(z)
            def read(path, limit=2**20, prefix=False):
                raw=archive.read(path, limit+1)
                if len(raw)>limit and not prefix:
                    raise ValueError("oversized metadata "+path)
                return raw[:limit]
            def report(path):
                return json.loads(read(path))
            def ax(path, required_ids=()):
                tree=report(path)
                nodes=list(descendants(tree))
                if not nodes:
                    issues.append("signature missing actual AX tree "+path)
                for identifier in required_ids:
                    if not any(identifier in (n.get("AXIdentifier"),n.get("AXUniqueId")) and
                               all(type((n.get("frame") or {}).get(k)) in (float,int) and (n.get("frame") or {})[k]>0
                                   for k in ("width","height")) for n in nodes):
                        issues.append("signature missing visible AX "+identifier+" in "+path)
            def shot(path):
                if not png(read(path,33,True)):
                    issues.append("signature invalid PNG "+path)
            p=report("shard-provenance.json")
            if (read("commit.txt").decode().strip()!=commit or read("phase.txt").decode().strip()!="signature"
                or sorted(read("status.txt").decode().splitlines()) != ["stage=complete","status=0"]
                or not isinstance(p,dict) or p.get("commit")!=commit or p.get("phase")!="signature"
                or p.get("buildId")!=ids["signature"] or not HEX64.fullmatch(str(p.get("ipaSha256","")))):
                issues.append("signature invalid phase, status or build provenance")
            if read("interaction-scope.txt").strip()!=b"--signature" or read("interaction-status.txt").strip()!=b"0":
                issues.append("signature wrong scope or failed interaction process")
            for name in ("preflight.log","simulator-build.log"):
                if not read(name,64,True):
                    issues.append("signature missing native "+name)
            env=read("environment.txt").decode().splitlines()
            base_env=EvidenceArchive(baseline).read("environment.txt",2**20).decode().splitlines()
            def stack(lines):
                return [l for l in lines if l.startswith(("Xcode ","Build version ","iOS "))]
            if not env or env[0]!=commit or stack(env)!=stack(base_env):
                issues.append("signature runtime/source inconsistent with baseline shards")
            rows=report("interactions/results.json")
            expected={a+"-"+n for a in ("light","dark") for n in CASES}
            if not isinstance(rows,list) or len(rows)!=len(expected):
                raise ValueError("signature expected eight real scenario results")
            seen=set()
            for r in rows:
                name=r.get("scenario")
                if name not in expected or name in seen:
                    issues.append("signature unexpected/duplicate scenario "+str(name));continue
                seen.add(name)
                secs=r.get("seconds")
                if r.get("passed") is not True or r.get("failure") is not None or type(secs) not in (float,int) or not math.isfinite(secs) or secs<=0:
                    issues.append("signature failed/incomplete "+name)
                stem="interactions/"+name
                shot(stem+".png")
                ax(stem+".json")
                movie=read(stem+".mp4",32,True)
                if len(movie)<12 or movie[4:8]!=b"ftyp":
                    issues.append("signature invalid video "+name)
            if seen!=expected:
                issues.append("signature missing scenarios")
            for a in ("light","dark"):
                try:
                    verify_adaptive_geometry([report(f"interactions/{a}-signature-nav-{stage}.json") for stage in ("expanded","compact","restored")])
                    verify_pin_native(report(f"interactions/{a}-signature-dialogue-pinned.json"))
                    verify_important_off(report(f"interactions/{a}-signature-shelf-important-default-off.json"))
                    verify_search_shelf(report(f"interactions/{a}-signature-shelf-important.json"))
                    verify_important_off(report(f"interactions/{a}-signature-shelf-important-disabled.json"),expect_other=True)
                    verify_search_shelf(report(f"interactions/{a}-signature-shelf-privacy-enabled.json"))
                    verify_important_off(report(f"interactions/{a}-signature-shelf-important-restored-off.json"))
                    verify_shelf_redaction(report(f"interactions/{a}-signature-shelf-drafts.json"), report(f"interactions/{a}-signature-shelf-protected.json"))
                except ValueError as exc:
                    issues.append("Signature actual adaptive proof "+a+": "+str(exc))
                try:
                    def profile(stage):
                        return report(f"interactions/{a}-signature-{stage}.json")
                    verify_gallery_scope(profile("chat-photo"))
                    verify_profile_surface(profile("profile-open"),expanded=False)
                    expanded=profile("profile-expanded")
                    verify_profile_surface(expanded,expanded=True)
                    verify_gallery_scope(profile("profile-photo"),profile_before=expanded)
                    verify_profile_surface(profile("profile-dismissed"),expanded=True)
                except ValueError as exc:
                    issues.append("Signature actual profile accessibility "+a+": "+str(exc))
                for stage in ("initial","enabled","cold","disabled","privacy-enabled","restored-off"):
                    route=report(f"interactions/{a}-signature-shelf-{stage}-route.json")
                    if (route.get("screen")!="chats" or route.get("accountId")!=777001 or
                        route.get("controller")!="ChatListV2Screen" or route.get("viewAttached") is not True or
                        route.get("rootTabSelected") is not True or not all(type(route.get(k)) in (int,float) and math.isfinite(route[k]) and route[k]>0 for k in ("width","height"))):
                        issues.append("Signature shelf did not mount actual V2 selected root "+a+" "+stage)
                for checkpoint,required in CHECKPOINTS.items():
                    stem=f"interactions/{a}-{checkpoint}"
                    shot(stem+".png")
                    ax(stem+".json",required)
            if (read("settings-preflight/source-commit.txt").decode().strip()!=commit
                    or read("settings-preflight/axe-archive.sha256").decode().strip()!="456772eeec29cc3a4bcdf7f8fa46dfea39aa5e21350feea027e7e7c2f1c76922"
                    or not read("settings-preflight.log",64,True)):
                raise ValueError("Missing exact pinned Settings-only preflight provenance")
            def verify_settings_pair(base,device_udid):
                for label in ("Reduce Motion","Reduce Transparency"):
                    setting=base+"native-settings-"+label.lower().replace(" ","-")
                    for name in (setting+"-before",setting):
                        shot(name+".png");ax(name+".json")
                    receipt=report(setting+".state.json")
                    before_tree=report(setting+"-before.json")
                    before_png=read(setting+"-before.png",32*1024*1024)
                    after_tree=report(setting+".json")
                    after_png=read(setting+".png",32*1024*1024)
                    verify_toggle_evidence(label,before_tree,before_png,after_tree,after_png,receipt)
                    verify_dispatch(label,receipt["before"],before_png,report(setting+".dispatch.json"),
                                    read(setting+".dispatch.log").decode(),device_udid)
                    for stage,tree,raw in (("preceding",None,None),("before",before_tree,before_png),("after",after_tree,after_png)):
                        record=receipt[stage]
                        capture=base+capture_name(record,label)
                        visual=record["mode"]!="AX"
                        original_first=report(capture+".ax-before.json")
                        original_last=report(capture+".ax-after.json")
                        original_png=read(capture+".png",32*1024*1024)
                        verify_original_capture(label,original_first,original_last,original_png,
                            record,report(capture+".status.json"),tree if tree is not None else original_last,
                            raw if raw is not None else original_png,
                            report(capture+".ocr.json") if visual else None,
                            report(capture+".ocr.raw.txt") if visual else None)
            layouts={}
            settings_devices=set()
            for layout,appearance in (("narrow","light"),("tablet","dark")):
                prefix=f"layouts/{layout}/"
                device_rows=[(m.group(1),m.group(2)) for line in env if (m:=re.fullmatch(
                    r"signature "+layout+r" (com\.apple\.CoreSimulator\.SimDeviceType\.[^ ]+) ([0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12})",line))]
                if len(device_rows)!=1:
                    raise ValueError("Missing exact native Signature layout device identity")
                layout_model,layout_udid=device_rows[0]
                runtime_rows=[m.group(1) for line in env if (m:=re.fullmatch(
                    r"signature-settings "+layout+r" (com\.apple\.CoreSimulator\.SimRuntime\.iOS-[^ ]+) "
                    +re.escape(layout_model)+" "+re.escape(layout_udid),line))]
                if len(runtime_rows)!=1:
                    raise ValueError("Missing exact native Signature layout runtime")
                layout_runtime=runtime_rows[0]
                prebase=f"settings-preflight/{layout}/"
                pre=report(prebase+"result.json")
                actual_pre=report(prebase+"device.json")
                actual_pre_device=actual_pre.get("device",{}) if isinstance(actual_pre,dict) else {}
                if (not isinstance(pre,dict) or pre.get("scope")!="settings-only" or pre.get("layout")!=layout
                        or pre.get("appearance")!=appearance or pre.get("passed") is not True
                        or pre.get("commit")!=commit or pre.get("buildId")!=ids["signature"] or pre.get("model")!=layout_model
                        or not re.fullmatch(r"[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}",str(pre.get("udid")))
                        or pre["udid"].casefold()==layout_udid.casefold() or pre["udid"].casefold() in settings_devices or layout_udid.casefold() in settings_devices
                        or actual_pre_device.get("udid")!=pre["udid"]
                        or actual_pre_device.get("deviceTypeIdentifier")!=layout_model or actual_pre_device.get("state")!="Booted"
                        or report(prebase+"cleanup.json")!={"udid":pre["udid"],"absent":True}
                        or pre.get("runtime")!=layout_runtime or actual_pre.get("runtime")!=layout_runtime):
                    raise ValueError("Missing distinct genuine Settings-only preflight provenance")
                settings_devices.update((pre["udid"].casefold(),layout_udid.casefold()))
                pre_movie=read(prebase+"settings-preflight.mp4",32,True)
                if len(pre_movie)<12 or pre_movie[4:8]!=b"ftyp":
                    raise ValueError("Missing Settings-only preflight native recording")
                verify_settings_pair(prebase,pre["udid"])
                if read(prefix+"interaction-scope.txt").strip()!=b"--signature-layout":
                    issues.append("signature wrong layout scope "+layout)
                rr=report(prefix+"interactions/results.json")
                case=appearance+"-signature-layout"
                if not isinstance(rr,list) or len(rr)!=1 or rr[0].get("scenario")!=case or rr[0].get("passed") is not True or rr[0].get("failure") is not None or type(rr[0].get("seconds")) not in (float,int) or not math.isfinite(rr[0]["seconds"]) or rr[0]["seconds"]<=0:
                    issues.append("signature failed actual layout "+layout)
                stem=prefix+"interactions/"+case
                shot(stem+".png");ax(stem+".json")
                movie=read(stem+".mp4",32,True)
                if len(movie)<12 or movie[4:8]!=b"ftyp":
                    issues.append("signature invalid layout video "+layout)
                shot(stem+"-preview.png");ax(stem+"-preview.json")
                verify_settings_pair(prefix+"interactions/",layout_udid)
                traits=report(prefix+"interactions/layout-traits.json")
                if (not isinstance(traits,dict) or traits.get("screen")!="customization" or traits.get("largestText") is not True or traits.get("highContrast") is not True or traits.get("reduceMotion") is not True or traits.get("reduceTransparency") is not True
                    or type(traits.get("width")) not in (float,int) or type(traits.get("height")) not in (float,int)
                    or not math.isfinite(traits["width"]) or not math.isfinite(traits["height"]) or min(traits["width"],traits["height"])<=0
                    or (layout=="narrow" and (traits["width"]>390 or traits.get("tablet") is not False))
                    or (layout=="tablet" and traits.get("tablet") is not True)):
                    issues.append("signature invalid actual layout traits "+layout)
                shot(stem+"-dialogue.png");ax(stem+"-dialogue.json",("chat.title","chat.pinned","chat.input"))
                verify_pin_native(report(stem+"-dialogue.json"))
                chat_traits=report(prefix+"interactions/dialogue-traits.json")
                if (not isinstance(chat_traits,dict) or chat_traits.get("screen")!="chat:user:1002"
                    or not all(chat_traits.get(k) is True for k in ("largestText","highContrast","reduceMotion","reduceTransparency"))
                    or any(chat_traits.get(k)!=traits.get(k) for k in ("tablet","width","height"))):
                    issues.append("signature actual dialogue fallback trait mismatch "+layout)
                layouts[layout]=traits
                if layout=="narrow":
                    constrained=report(prefix+"interactions/constrained-composer.json")
                    state=constrained.get("status")
                    bounds=(constrained.get("width"),constrained.get("height"))
                    if (constrained.get("screen")!="chat:user:1001:ai-composer"
                        or state not in ("orientation-not-reproduced","keyboard-not-reproduced","direct-and-menu","fallback-menu")
                        or not all(type(v) in (int,float) and math.isfinite(v) and v>0 for v in bounds)):
                        issues.append("invalid actual constrained composer record")
                    stem=prefix+"interactions/"+case+"-constrained"
                    shot(stem+".png");ax(stem+".json")
                    if state in ("direct-and-menu","fallback-menu"):
                        if bounds[0]<=bounds[1] or constrained.get("directEditorVisible") is not (state=="direct-and-menu"):
                            issues.append("invalid actual constrained composer orientation/branch")
                        nodes=list(descendants(report(stem+".json")))
                        def target(id):
                            return any(id in (n.get("AXIdentifier"),n.get("AXUniqueId")) and
                                       all(type((n.get("frame") or {}).get(k)) in (float,int) and (n["frame"])[k]>=44 for k in ("width","height")) for n in nodes)
                        if not target("chat.attachment") or (state=="direct-and-menu" and not target("chat.ai-editor")):
                            issues.append("invalid constrained native accessibility targets")
                        actual_editor=any("chat.ai-editor" in (n.get("AXIdentifier"),n.get("AXUniqueId")) and
                                          all(type((n.get("frame") or {}).get(k)) in (float,int) and n["frame"][k]>0 for k in ("width","height")) for n in nodes)
                        actual_keyboard=any(str(n.get("AXLabel","")).lower()=="q" and type((n.get("frame") or {}).get("y")) in (int,float) and
                                            type((n.get("frame") or {}).get("height")) in (int,float) and
                                            0<n["frame"]["y"]<n["frame"]["y"]+n["frame"]["height"]<=bounds[1] for n in nodes)
                        if actual_editor!=(state=="direct-and-menu") or not actual_keyboard:
                            issues.append("constrained composer AX did not prove keyboard and expected editor presence")
                        shot(stem+"-menu.png");ax(stem+"-menu.json")
                        if not any(n.get("AXLabel")=="Rewrite with AI" for n in descendants(report(stem+"-menu.json"))):
                            issues.append("missing actual rewrite menu label")
                        shot(stem+"-editor.png");ax(stem+"-editor.json")
                        if not any(n.get("AXLabel")=="Fix" for n in descendants(report(stem+"-editor.json"))):
                            issues.append("missing actual AI Editor action")
                    # Report direct-only and unreproduced branches explicitly; no claim
                    # of fall-back success unless hidden direct action + actual menu.
                    layouts[layout]["constrainedComposer"]=state
            summary["signature"]={"layouts":layouts,"observed":len(rows),"passed":sum(r.get("passed") is True and r.get("failure") is None for r in rows),
                                  "buildId":ids["signature"],"artifactSha256":sums["signature"],"ipaSha256":p.get("ipaSha256")}
    except (OSError,KeyError,ValueError,TypeError,AttributeError,zipfile.BadZipFile) as exc:
        issues.append("signature: "+str(exc))
    contrast_issues,contrast_results=inspect_profile_contrast(paths)
    issues.extend(contrast_issues)
    summary["profilePhotoContrast"]=contrast_results
    guard_issues,guard_proof=inspect_static_guard(paths["static"])
    issues.extend(guard_issues)
    # An inconclusive OCR does not become evidence of a clean screenshot.
    summary["narrowChatsCaptureGuard"]=guard_proof
    return issues,summary


def main():
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--commit",required=True)
    phases=(*PHASES,"signature")
    for phase in phases:
        cli.add_argument("--"+phase,type=Path,required=True)
        cli.add_argument("--"+phase+"-sha256",required=True)
        cli.add_argument("--"+phase+"-build-id",required=True)
    a=cli.parse_args()
    issues,summary=inspect_signature({p:getattr(a,p) for p in phases},a.commit,
        {p:getattr(a,p+"_sha256") for p in phases},{p:getattr(a,p+"_build_id") for p in phases})
    print(json.dumps({"expected_cases":93+2*len(CASES),"expected_static_captures":177,
                      "artifact_structure_ok":not issues,"shards":summary,"issues":issues},indent=2))
    return int(bool(issues))


if __name__=="__main__":
    raise SystemExit(main())

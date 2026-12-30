#!/usr/bin/env python3
"""Verify all three baseline native shards plus a separate Signature shard."""
import argparse
import json
import math
from pathlib import Path
import zipfile
from shard_evidence import inspect_shards, PHASES, EvidenceArchive, sha256, HEX64
from evidence import png
from profile_photo_contrast import inspect_profile_contrast
from static_capture_guard import inspect_static_guard

CASES = ("signature-adaptive-navigation", "signature-profile-transitions",
         "signature-studio-roundtrip", "signature-shelf-routes")
CHECKPOINTS = {
    "signature-nav-expanded": ("chat.title", "chat.input"),
    "signature-nav-compact": ("chat.title", "chat.input"),
    "signature-nav-restored": ("chat.title", "chat.input"),
    "signature-dialogue-pinned": ("chat.title","chat.pinned","chat.input"),
    "signature-dialogue-pinned-jump": ("chat.title","chat.input"),
    "signature-profile-open": ("PeerInfo.ProfileMusic",),
    "signature-chat-photo": ("gallery.back",),
    "signature-profile-expanded": ("profile.photo.expanded",),
    "signature-profile-photo": ("gallery.back",),
    "signature-profile-return": ("chat.title",),
    "signature-studio-cream-choice": ("studio.theme.3.selected",),
    "signature-studio-graphite-choice": ("studio.theme.4.selected",),
    "signature-studio-cream": (),
    "signature-studio-graphite": (),
    **{f"signature-studio-merge-{stage}": () for stage in ("reset","cancel","apply")},
    **{f"signature-studio-controls-{stage}-preview": () for stage in ("reset","cancel","apply")},
    "signature-studio-applied": ("theme.selected",),
    "signature-shelf-important": ("banana.shelf.important",),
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
                for checkpoint,required in CHECKPOINTS.items():
                    stem=f"interactions/{a}-{checkpoint}"
                    shot(stem+".png")
                    ax(stem+".json",required)
            layouts={}
            for layout,appearance in (("narrow","light"),("tablet","dark")):
                prefix=f"layouts/{layout}/"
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
                for name in ("native-settings-reduce-motion","native-settings-reduce-transparency"):
                    shot(prefix+"interactions/"+name+".png");ax(prefix+"interactions/"+name+".json")
                traits=report(prefix+"interactions/layout-traits.json")
                if (not isinstance(traits,dict) or traits.get("screen")!="customization" or traits.get("largestText") is not True or traits.get("highContrast") is not True or traits.get("reduceMotion") is not True or traits.get("reduceTransparency") is not True
                    or type(traits.get("width")) not in (float,int) or type(traits.get("height")) not in (float,int)
                    or not math.isfinite(traits["width"]) or not math.isfinite(traits["height"]) or min(traits["width"],traits["height"])<=0
                    or (layout=="narrow" and (traits["width"]>390 or traits.get("tablet") is not False))
                    or (layout=="tablet" and traits.get("tablet") is not True)):
                    issues.append("signature invalid actual layout traits "+layout)
                shot(stem+"-dialogue.png");ax(stem+"-dialogue.json",("chat.title","chat.pinned","chat.input"))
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

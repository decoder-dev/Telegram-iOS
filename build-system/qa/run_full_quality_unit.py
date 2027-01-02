#!/usr/bin/env python3
"""Run one additive native target on the free public GitHub ARM64 runner.
No upload/dispatch/signing/real account activity. A successful runner receipt
still requires provider terminal status, archive integrity, and broader QA.
"""
import argparse
import json
import os
from pathlib import Path
import platform
import re
import shutil
import signal
import subprocess
import sys
import time

from round_native_evidence import ROOT, BAZEL_SHA, FLAGS, HEX40, require, sha256, expected_command, json_text
from run_round_native import capture, preflight, run, copy_evidence, dump, make_archive, MAX_EVIDENCE
from full_quality_unit_receipts import TARGETS, CLASS_FILTERS, source_inventory, verify_receipts, observed_simulator, native_target, SHARE_ITEMS, SHARE_SCREEN, SHARE_GROUPING_CORE, SHARE_BATCHES_CORE, COMPONENT_FLOW, GLASS_BACKGROUND, STORY_FOOTER, AUDIO, ITEM_LIST_LAYOUT, DISPLAY_PRIVACY

MANIFEST = ROOT / "build-system/qa/full_quality_unit_inventory.json"
WORKFLOW = ".github/workflows/banana136-full-quality-arm64.yml"
LANES = {
    "appearance": "//submodules/TelegramPresentationData:LiquidThemeTests",
    "calls": "//submodules/TelegramCallsUI:TelegramCallsUITests",
    "voip": "//submodules/TelegramVoip:TelegramVoipTests",
    "settings": "//submodules/SettingsUI:SettingsUITests",
    "composer": "//submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode:ChatTextInputPanelNodeTests",
    "intents": "//Telegram:IntentsExtensionTests",
    "proxycore": "//submodules/TelegramCore:TelegramCoreTests",
    "shareitems": SHARE_ITEMS,
    "sharescreen": SHARE_SCREEN,
    "sharecore-grouping": SHARE_GROUPING_CORE,
    "sharecore-batches": SHARE_BATCHES_CORE,
    "component-accessibility": COMPONENT_FLOW,
    "glass-accessibility": GLASS_BACKGROUND,
    "story-footer": STORY_FOOTER,
    "audio": AUDIO,
    "item-list-layout": ITEM_LIST_LAYOUT,
    "display-privacy": DISPLAY_PRIVACY,
}
require(len(LANES) == len(TARGETS) and set(LANES.values()) == set(TARGETS), "uncatalogued supplemental scope")

def provider(lane):
    env = os.environ
    repo = "decoder-dev/Telegram-iOS"
    commit = env.get("GITHUB_SHA", "")
    require(HEX40.fullmatch(commit) and env.get("GITHUB_ACTIONS") == "true" and
            env.get("GITHUB_SERVER_URL") == "https://github.com" and
            env.get("GITHUB_REPOSITORY") == repo and env.get("GITHUB_REF") == "refs/heads/main" and
            env.get("GITHUB_WORKFLOW_REF") == repo + "/" + WORKFLOW + "@refs/heads/main" and
            env.get("GITHUB_EVENT_NAME") == "workflow_dispatch" and env.get("GITHUB_JOB") == "native" and
            env.get("RUNNER_ENVIRONMENT") == "github-hosted" and env.get("RUNNER_OS") == "macOS" and
            env.get("RUNNER_ARCH") == "ARM64" and env.get("BANANA_NATIVE_RUNNER_LABEL") == "macos-26" and
            platform.system() == "Darwin" and platform.machine() == "arm64",
            "not the scoped standard public ARM64 workflow")
    event = json_text(Path(env["GITHUB_EVENT_PATH"]).read_text())
    require(event["repository"].get("private") is False and event["repository"].get("visibility") == "public" and
            event["repository"].get("full_name") == repo and event.get("ref") in ("main","refs/heads/main"),
            "not a verified public main dispatch")
    run_id, attempt = env.get("GITHUB_RUN_ID",""), env.get("GITHUB_RUN_ATTEMPT","")
    require(re.fullmatch(r"[1-9]\d{0,19}", run_id) and re.fullmatch(r"[1-9]\d{0,5}", attempt) and
            env.get("BANANA_QA_EXPECTED_COMMIT") == commit and capture(["git","rev-parse","HEAD"]) == commit,
            "wrong exact commit or provider identity")
    return {"repository":repo,"workflow":WORKFLOW,"commit":commit,"runId":run_id,"attempt":attempt,
            "lane":lane,"target":native_target(LANES[lane]),"runner":"macos-26","public":True}

def pinned_preflight(lane):
    result = preflight(lane, "github")
    require(result.get("xcode", "").splitlines() == ["Xcode 26.6", "Build version 17F113"],
            "exact Xcode 26.6 build 17F113 required")
    return result

def clean(manifest, after_prepare=False):
    changed = capture(["git","status","--porcelain","--untracked-files=no","--ignore-submodules=all"]).splitlines()
    require(not changed or after_prepare and all(line.strip()=="M .gitmodules" for line in changed),
            "tracked checkout changed")
    require(source_inventory(ROOT)==manifest,"frozen supplemental test sources differ")
    for target in TARGETS:
        p = target.removeprefix("//").split(":")[0] + ("/SiriIntentsTests" if target == "//Telegram:IntentsExtensionTests" else "/Tests")
        require(not capture(["git","status","--porcelain","--untracked-files=all","--",p]),
                "untracked or changed native test input: " + p)

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--lane",choices=LANES,required=True)
    p.add_argument("--check-provider",action="store_true")
    p.add_argument("--preflight-only",action="store_true")
    args=p.parse_args()
    lane=args.lane
    receipt=provider(lane)
    if args.check_provider or args.preflight_only:
        print(json.dumps(receipt if args.check_provider else pinned_preflight(lane),indent=2));return 0
    commit=receipt["commit"]
    build_id="full_"+receipt["runId"]+"_"+receipt["attempt"]+"_"+lane
    out=ROOT/"full-quality-unit-artifacts"/lane
    out.mkdir(parents=True,exist_ok=False)
    artifacts=ROOT/"artifacts"; artifacts.mkdir(exist_ok=True)
    archive=artifacts/("BananaGram-"+commit+"-full-quality-unit-"+lane+".zip")
    user_root=Path("/private/var/tmp")/("_bazel_banana_"+build_id)
    cache=Path.home()/"banana-bazel-qa-actions"
    deadline=time.monotonic()+300*60
    stage="preflight";success=False;native_attempted=False
    binary=ROOT/"build-input/bazel-9.2.0-darwin-arm64"
    def interrupted(_sig,_frame): raise InterruptedError("supplemental native run interrupted")
    signal.signal(signal.SIGTERM,interrupted)
    dump(out/"provenance.json",receipt)
    try:
        manifest=json_text(MANIFEST.read_text())
        clean(manifest)
        shutil.copyfile(MANIFEST,out/"inventory.json")
        dump(out/"environment.json",pinned_preflight(lane))
        require(json.loads((ROOT/"versions.json").read_text())["bazel"]=="9.2.0:"+BAZEL_SHA,"different Bazel pin")
        user_root.mkdir(exist_ok=False);cache.mkdir(parents=True,exist_ok=True)
        os.environ["LIBXRAY_CACHE"]=str(Path.home()/"banana-libxray-verified")
        os.environ["BAZEL_REPO_CACHE"]=str(Path.home()/"banana-bazel-qa-repositories")
        for key in ("LIBXRAY_CACHE","BAZEL_REPO_CACHE"): Path(os.environ[key]).mkdir(parents=True,exist_ok=True)
        stage="verifier-host-controls"
        require(run(["python3","-m","unittest","discover","-s","Tests/NativeRoundQA"],out/"verifier-host.log",deadline)==0,
                "host control tests failed")
        stage="prepare"
        require(run(["bash","build-system/codemagic-prepare.sh"],out/"prepare.log",deadline)==0,
                "native prerequisites failed")
        clean(manifest,after_prepare=True)
        stage="native-test"
        selection=LANES[lane];target=native_target(selection);events=out/"events.jsonl"
        cmd=expected_command(ROOT,user_root,cache,events,target,CLASS_FILTERS.get(selection))
        started=time.time();native_attempted=True;rc=run(cmd,out/"invocation.log",deadline)
        label,name=target.removeprefix("//").split(":")
        raw_log=ROOT/"bazel-testlogs"/label/name/"test.log"
        if raw_log.exists():copy_evidence(raw_log,out/"test.log",user_root,started)
        require(rc==0,"native Bazel invocation failed")
        require(binary.is_file() and sha256(binary)==BAZEL_SHA,"actual Bazel digest mismatch")
        require(events.is_file() and events.stat().st_mtime>=started-2 and events.stat().st_size<=MAX_EVIDENCE,
                "missing, stale, or oversized event stream")
        proof=verify_receipts(manifest,selection,events,raw_log)
        proof["observedSimulator"] = observed_simulator((out/"test.log").read_text())
        require(proof["log_sha256"]==sha256(out/"test.log"),"copy of real XCTest log differs")
        dump(out/"receipt.json",proof | {"command":cmd,"flags":list(FLAGS),"exitCode":rc,"bazelSha256":BAZEL_SHA,
                                      "checkout":str(ROOT),"bazelUserRoot":str(user_root),"cache":str(cache),"events":str(events),
                                      "native_provenance_from_actual_runner":receipt,"externalTerminalSuccessStillRequired":True})
        clean(manifest,after_prepare=True)
        require(capture(["git","rev-parse","HEAD"])==commit,"commit changed during test")
        require(all(q.stat().st_size<=MAX_EVIDENCE for q in out.rglob("*") if q.is_file()),"oversized evidence")
        stage="complete";success=True
    except (ValueError,KeyError,TypeError,OSError,subprocess.SubprocessError) as exc:
        print("NOT VERIFIED",stage,str(exc),file=sys.stderr)
        (out/"failure.txt").write_text(str(exc)+"\n")
    finally:
        dump(out/"status.json",{"stage":stage,"exitCode":0 if success else 1,"nativeAttempted":native_attempted,"nativePassed":success})
        make_archive(out,archive,success)
        if user_root.is_dir() and binary.is_file() and sha256(binary)==BAZEL_SHA:
            try:subprocess.run([str(binary),"--output_user_root="+str(user_root),"shutdown"],cwd=ROOT,timeout=20,
                               stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,check=False)
            except (OSError,subprocess.SubprocessError):pass
    return 0 if success else 1
if __name__=="__main__": raise SystemExit(main())

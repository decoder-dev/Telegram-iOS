#!/usr/bin/env python3
"""Run one bounded Apple XCTest lane. No deployment, signing, network fixture or CI dispatch."""
import argparse
import json
import os
from pathlib import Path
import platform
import shutil
import signal
import subprocess
import sys
import time
import zipfile

from round_native_evidence import (ROOT, INVENTORY, INVENTORY_SHA, BAZEL_SHA, LANES, FLAGS, HEX40, ID, require, inventory,
                                   expected_command, sha256, verify_bep, verify_xctest, verify_native_artifact, source_contract,
                                   github_provider_receipt, native_provenance, GITHUB_REF)

BUDGET = 105 * 60
GITHUB_BUDGET = 300 * 60
MAX_EVIDENCE = 96 * 1024 * 1024

def dump(path, value):
    path.write_text(json.dumps(value, indent=2, sort_keys=True) + "\n")

def capture(args):
    return subprocess.check_output(args, cwd=ROOT, text=True, timeout=90).strip()

def provider_context(lane, provider):
    if provider=="codemagic":
        build_id=os.environ.get("CM_BUILD_ID","")
        commit=os.environ.get("CM_COMMIT","")
        require(HEX40.fullmatch(commit) and ID.fullmatch(build_id), "Codemagic immutable full commit and unique build ID required")
        require(os.environ.get("CM_WORKFLOW_ID","bananagram-round-native-"+lane)=="bananagram-round-native-"+lane,
                "wrong Codemagic workflow for test lane")
        provenance=native_provenance(commit,build_id,lane)
    else:
        env=os.environ
        require(env.get("GITHUB_ACTIONS")=="true" and env.get("GITHUB_SERVER_URL")=="https://github.com"
                and env.get("RUNNER_ENVIRONMENT")=="github-hosted" and env.get("RUNNER_ARCH")=="ARM64"
                and env.get("RUNNER_OS")=="macOS" and env.get("GITHUB_JOB")=="native"
                and env.get("GITHUB_EVENT_NAME") in ("push","workflow_dispatch")
                and env.get("BANANA_NATIVE_RUNNER_LABEL")=="macos-26", "only standard public GitHub-hosted ARM64 macos-26 is allowed")
        event=json.loads(Path(env["GITHUB_EVENT_PATH"]).read_text())
        repo=event["repository"]
        require(repo.get("private") is False and repo.get("full_name")==env.get("GITHUB_REPOSITORY")
                and repo.get("visibility","public")=="public", "GitHub repo is not verified PUBLIC; refusing charged/private jobs")
        commit=env["GITHUB_SHA"]
        if env["GITHUB_EVENT_NAME"]=="push":
            require(event.get("ref")==GITHUB_REF and event.get("after")==commit,"different GitHub push commit/ref")
        else:
            require(event.get("ref") in (GITHUB_REF,GITHUB_REF.removeprefix("refs/heads/")),"different manual GitHub QA branch")
        receipt=github_provider_receipt(env["GITHUB_REPOSITORY"],env["GITHUB_REF"],commit,env["GITHUB_RUN_ID"],
                    env["GITHUB_RUN_ATTEMPT"],lane,env["GITHUB_WORKFLOW_REF"],native=True)
        build_id=receipt["buildId"]
        provenance=native_provenance(commit,build_id,lane,receipt)
    require(capture(["git","rev-parse","HEAD"])==commit,"checkout commit differs from provider")
    require(os.environ.get("BANANA_QA_EXPECTED_COMMIT",commit)==commit,"checkout differs from requested QA candidate")
    return commit,build_id,provenance

def preflight(lane, provider="codemagic"):

    native = {"platform":platform.system(), "arch":platform.machine()}
    require(native == {"platform":"Darwin","arch":"arm64"}, "Apple Silicon macOS is required; no Linux/native substitution")
    if provider=="github":
        native.update({"runnerEnvironment":os.environ.get("RUNNER_ENVIRONMENT"),"runnerArchitecture":os.environ.get("RUNNER_ARCH"),
                       "runnerOS":os.environ.get("RUNNER_OS"),"runnerLabel":os.environ.get("BANANA_NATIVE_RUNNER_LABEL"),
                       "repositoryPrivate":False,"runnerImageVersion":os.environ.get("ImageVersion","")})
    native["xcode"] = capture(["xcodebuild","-version"])
    require(native["xcode"].splitlines()[0] == "Xcode 26.6", "exact pinned Xcode 26.6 is required")
    if lane != "mac":
        runtimes = json.loads(capture(["xcrun","simctl","list","runtimes","-j"]))["runtimes"]
        devices = json.loads(capture(["xcrun","simctl","list","devicetypes","-j"]))["devicetypes"]
        exact = [r for r in runtimes if r.get("identifier") == "com.apple.CoreSimulator.SimRuntime.iOS-26-5" and r.get("version") == "26.5" and r.get("isAvailable") is True]
        models = {d["identifier"] for d in devices if d["name"] == "iPhone 17"}
        require(len(exact) == 1 and len(models) == 1, "required iOS 26.5 / iPhone 17 model unavailable")
        supported = {d["identifier"] for d in exact[0].get("supportedDeviceTypes", [])}
        require(models <= supported, "pinned simulator runtime does not support iPhone 17")
        native.update(runtime="26.5", deviceType="iPhone 17", runtimeIdentifier=exact[0]["identifier"],
                      deviceIdentifier=next(iter(models)))
    return native

def terminate(p):
    # Only this invocation's new process group; never kill other host sessions or simulators.
    try:
        os.killpg(p.pid, signal.SIGTERM)
        p.wait(timeout=20)
    except ProcessLookupError:
        pass
    except subprocess.TimeoutExpired:
        try:
            os.killpg(p.pid, signal.SIGKILL)
        except ProcessLookupError:
            pass
        p.wait(timeout=10)

def run(args, log, deadline):
    remaining=deadline-time.monotonic()
    require(remaining > 0, "native lane soft deadline exceeded")
    # Log file is evidence, not a shell pipeline that can hide return codes. No shell env overrides.
    with log.open("wb") as f:
        process = subprocess.Popen(args,cwd=ROOT,stdout=f,stderr=subprocess.STDOUT,start_new_session=True)
        try:
            return process.wait(timeout=remaining)
        except BaseException:
            terminate(process)
            raise

def tracked_clean(after_prepare=False):
    lines=capture(["git","status","--porcelain","--untracked-files=no","--ignore-submodules=all"]).splitlines()
    # The repository's existing prepare script deliberately repairs .gitmodules URLs.
    require(not lines or after_prepare and all(l.strip() == "M .gitmodules" for l in lines),
            "tracked checkout changed unexpectedly: "+str(lines[:10]))
    paths=sorted({target.removeprefix("//").split(":")[0]+"/Tests" for runs in LANES.values() for _,target,_ in runs})
    require(not capture(["git","status","--porcelain","--untracked-files=all","--",*paths]),
            "unexpected changed/untracked XCTest input")


def copy_evidence(path, destination, user_root, started):
    real=path.resolve()
    require(real.is_file() and user_root.resolve() in real.parents and real.stat().st_mtime >= started-2,
            "missing fresh XCTest log in this build's own Bazel root")
    require(real.stat().st_size <= MAX_EVIDENCE, "XCTest evidence exceeds safe size bound")
    shutil.copyfile(real, destination)

def make_archive(out, destination, success):
    omitted=[]
    with zipfile.ZipFile(destination, "x", compression=zipfile.ZIP_DEFLATED, compresslevel=5) as z:
        for path in sorted(out.rglob("*")):
            if path.is_file():
                require(not path.is_symlink(), "unsafe evidence file")
                relative=path.relative_to(out).as_posix()
                if path.stat().st_size > MAX_EVIDENCE:
                    require(not success,"successful artifact has oversized evidence")
                    omitted.append({"path":relative,"bytes":path.stat().st_size})
                    continue
                z.write(path,relative)
        if omitted:
            z.writestr("oversized-failed-evidence.json",json.dumps(omitted))
    destination.with_name(destination.name+".sha256").write_text(sha256(destination)+"  "+destination.name+"\n")

def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--lane",choices=LANES,required=True)
    parser.add_argument("--provider",choices=("codemagic","github"),default="codemagic")
    parser.add_argument("--check-provider",action="store_true",help="Public hosted provenance check before selecting Xcode")
    parser.add_argument("--preflight-only",action="store_true",help="Exact actual Xcode/runtime preflight; no build")
    args=parser.parse_args()
    lane=args.lane
    commit,build_id,provenance=provider_context(lane,args.provider)
    require(platform.system()=="Darwin" and platform.machine()=="arm64","standard ARM64 Apple host is required")
    if args.check_provider or args.preflight_only:
        print(json.dumps(provenance if args.check_provider else preflight(lane,args.provider),indent=2))
        return 0
    out=ROOT/"round-native-artifacts"/lane
    out.mkdir(parents=True,exist_ok=False)
    artifacts=ROOT/"artifacts"; artifacts.mkdir(exist_ok=True)
    archive=artifacts/("BananaGram-"+commit+"-round-native-"+lane+".zip")
    stage="preflight"; success=False
    def interrupted(_signum,_frame):
        raise InterruptedError("native workflow interrupted")
    signal.signal(signal.SIGTERM,interrupted)
    deadline=time.monotonic()+(GITHUB_BUDGET if args.provider=="github" else BUDGET)
    user_root=Path("/private/var/tmp")/("_bazel_banana_round_"+build_id)
    cache=Path.home()/"banana-bazel-qa-actions"
    dump(out/"provenance.json",provenance)
    shutil.copyfile(INVENTORY,out/"inventory.json")
    try:
        tracked_clean()
        plans=inventory()
        gate_receipt=source_contract()
        dump(out/"source-contract.json",gate_receipt)
        dump(out/"environment.json",preflight(lane,args.provider))
        user_root.mkdir(parents=True,exist_ok=False)
        cache.mkdir(parents=True,exist_ok=True)
        os.environ["LIBXRAY_CACHE"]=str(Path.home()/"banana-libxray")
        os.environ["BAZEL_REPO_CACHE"]=str(Path.home()/"banana-bazel-qa-repositories")
        Path(os.environ["LIBXRAY_CACHE"]).mkdir(parents=True,exist_ok=True)
        Path(os.environ["BAZEL_REPO_CACHE"]).mkdir(parents=True,exist_ok=True)
        stage="verifier-host-controls"
        require(run(["python3","-m","unittest","discover","-s","Tests/NativeRoundQA"],out/"verifier-host.log",deadline)==0,
                "synthetic verifier controls failed (not Apple XCTest)")
        stage="prepare"
        require((ROOT/"versions.json").is_file() and json.loads((ROOT/"versions.json").read_text())["bazel"]=="9.2.0:"+BAZEL_SHA,
                "Bazel source pin changed")
        require(run(["bash","build-system/codemagic-prepare.sh"],out/"prepare.log",deadline)==0,
                "existing native build prerequisite failed")
        tracked_clean(after_prepare=True)
        for run_id,target,test_filter in LANES[lane]:
            stage="test:"+run_id
            print("Running",target,"filter",test_filter,flush=True)
            directory=out/"runs"/run_id; directory.mkdir(parents=True,exist_ok=False)
            events=directory/"events.jsonl"
            cmd=expected_command(ROOT,user_root,cache,events,target,test_filter)
            started=time.time()
            rc=run(cmd,directory/"invocation.log",deadline)
            label,name=target.removeprefix("//").split(":")
            test_dir=ROOT/"bazel-testlogs"/label/name
            # May be absent on a compile or timeout failure; never treat another shard's stale log as success.
            if rc!=0:
                if (test_dir/"test.log").exists():
                    copy_evidence(test_dir/"test.log",directory/"test.log",user_root,started)
                raise ValueError("Bazel invocation failed: "+run_id)
            copy_evidence(test_dir/"test.log",directory/"test.log",user_root,started)
            require(events.is_file() and events.stat().st_size <= MAX_EVIDENCE, "missing/oversized Bazel events")
            binary=ROOT/"build-input/bazel-9.2.0-darwin-arm64"
            require(binary.is_file() and sha256(binary)==BAZEL_SHA,"actual Bazel binary digest differs")
            verify_bep(events.read_text(),target,output=test_dir/"test.log")
            passes=verify_xctest((directory/"test.log").read_text(),plans[(lane,run_id)],test_filter)
            dump(directory/"receipt.json",{"target":target,"filter":test_filter,"command":cmd,
                "checkout":str(ROOT),"bazelUserRoot":str(user_root),"cache":str(cache),"events":str(events),
                "flags":list(FLAGS),"exitCode":rc,"bazelSha256":BAZEL_SHA,"bepSha256":sha256(events),"logSha256":sha256(directory/"test.log"),
                "actualMethods":passes})
        tracked_clean(after_prepare=True)
        inventory()
        require(source_contract()==gate_receipt,"production source contract changed")
        require(capture(["git","rev-parse","HEAD"])==commit,"commit changed during execution")
        require(all(p.stat().st_size<=MAX_EVIDENCE for p in out.rglob("*") if p.is_file()),"oversized evidence")
        stage="complete"; success=True
    except (ValueError,KeyError,TypeError,OSError,subprocess.SubprocessError) as e:
        print("NOT VERIFIED", stage, str(e),file=sys.stderr)
        (out/"failure.txt").write_text(str(e)+"\n")
    finally:
        dump(out/"status.json",{"stage":stage,"exitCode":0 if success else 1,"nativeExecuted":success})
        make_archive(out,archive,success)
        # Only this lane's dedicated Bazel server. No shared shutdown/cleanup.
        binary=ROOT/"build-input/bazel-9.2.0-darwin-arm64"
        if user_root.is_dir() and binary.is_file() and sha256(binary)==BAZEL_SHA:
            try:
                subprocess.run([str(binary),"--output_user_root="+str(user_root),"shutdown"],cwd=ROOT,timeout=20,
                               stdout=subprocess.DEVNULL,stderr=subprocess.DEVNULL,check=False)
            except (OSError,subprocess.SubprocessError):
                pass
    if success:
        print(json.dumps(verify_native_artifact(archive,sha256(archive),commit,build_id,lane,provenance)
                         | {"externalTerminalSuccessStillRequired":True},indent=2))
    return 0 if success else 1

if __name__=="__main__":
    raise SystemExit(main())

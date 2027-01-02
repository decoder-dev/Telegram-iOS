#!/usr/bin/env python3
"""Check downloaded supplemental XCTest evidence against an independent provider
record and the exact candidate checkout. No fetching or release promotion here.
The provider record must be obtained from the actual GitHub job/artifact API.
"""
import argparse
import hashlib
import json
from pathlib import Path, PurePosixPath
import re
from urllib.parse import unquote, urlsplit
import zipfile

from round_native_evidence import (ROOT, BAZEL_SHA, FLAGS, HEX40, HEX64, Archive, CASE,
                                   checkout_exact, expected_command, json_text, parse_identity,
                                   require, sha256, verify_bep, verify_xctest)
from full_quality_unit_receipts import TARGETS, CLASS_FILTERS, source_inventory, observed_simulator, native_target
from run_full_quality_unit import LANES, MANIFEST, WORKFLOW

# Independent operator inputs: raw (never extracted/repacked) REST artifact ZIP;
# ordinary inner evidence ZIP; record including verbatim REST fields from a run
# attempt, its job, and this exact artifact. Upload names include run attempt;
# upload-artifact v7 names are immutable and unique within a workflow run.
# No network request and no extraction to caller-controlled filesystem paths.
MAX_ENVELOPE = 512 * 1024**2
def bind_provider_download(raw, inner, record, lane, commit):
    require(raw.is_file() and not raw.is_symlink() and 0 < raw.stat().st_size <= MAX_ENVELOPE
            and inner.is_file() and not inner.is_symlink() and 0 < inner.stat().st_size <= MAX_ENVELOPE,
            "raw provider download and bounded inner ZIP required")
    info, job, run = record["apiArtifact"], record["apiJob"], record["apiRun"]
    require(all(isinstance(n,int) and not isinstance(n,bool) and n > 0 for n in
                (info["id"],job["id"],run["id"],run["run_attempt"])), "bad provider numeric ids")
    require(str(info["id"]) == record["artifactId"] and info["name"] == record["artifactName"]
            and info["digest"] == record["artifactDigest"] == "sha256:" + sha256(raw)
            and info["size_in_bytes"] == raw.stat().st_size and info["expired"] is False
            and str(info["workflow_run"]["id"]) == record["runId"] and info["workflow_run"]["head_sha"] == commit
            and info["workflow_run"]["head_branch"] == "main", "provider download digest or owning run differs")
    require(str(run["id"]) == record["runId"] and str(run["run_attempt"]) == record["attempt"]
            and run["head_sha"] == commit and run["head_branch"] == "main"
            and run["path"] in (WORKFLOW, WORKFLOW+"@refs/heads/main") and run["event"] == "workflow_dispatch"
            and run["repository"]["full_name"] == record["repository"]
            and run["repository"]["private"] is False, "wrong provider workflow run attempt")
    require(str(job["id"]) == record["jobId"] and str(job["run_id"]) == record["runId"]
            and ("run_attempt" not in job or str(job["run_attempt"]) == record["attempt"])
            and record["apiJobsURL"] == "https://api.github.com/repos/"+record["repository"]+"/actions/runs/"+record["runId"]+"/attempts/"+record["attempt"]+"/jobs"
            and job["head_sha"] == commit
            and job["name"] == "Native "+lane and job["status"] == "completed" and job["conclusion"] == "success"
            and "macos-26" in job["labels"], "wrong provider job/runner/attempt")
    uploads = [step for step in job["steps"] if step["name"] == "Upload only exact evidence ZIP and SHA256"]
    require(len(uploads) == 1 and uploads[0]["status"] == "completed" and uploads[0]["conclusion"] == "success",
            "missing successful upload in the correct provider job")
    expected = "BananaGram-"+commit+"-full-quality-unit-"+lane+".zip"
    with zipfile.ZipFile(raw) as provider_zip:
        outer = Archive(provider_zip)
        require(outer.names == {expected, expected+".sha256"}, "unexpected provider ZIP members")
        meta = provider_zip.getinfo(expected)
        require(not meta.is_dir() and not meta.flag_bits & 1 and meta.file_size == inner.stat().st_size
                and provider_zip.getinfo(expected+".sha256").file_size <= 512, "invalid inner member or receipt size")
        h=hashlib.sha256()
        with provider_zip.open(meta) as member:
            for block in iter(lambda:member.read(1024*1024),b""): h.update(block)
        digest=h.hexdigest()
        require(digest == record["sha256"] == sha256(inner)
                and outer.bytes(expected+".sha256") == (digest+"  "+expected+"\n").encode(),
                "inner evidence is not the byte-identical member of this provider download")

def evidence_record(record, commit, lane, archive):
    require(HEX40.fullmatch(commit) and lane in LANES, "invalid exact commit/lane")
    ident = re.compile(r"[1-9]\d{0,19}\Z")
    require(record["repository"] == "decoder-dev/Telegram-iOS" and record["repositoryPrivate"] is False
            and record["workflow"] == WORKFLOW and record["ref"] == "refs/heads/main"
            and record["commit"] == commit and record["jobName"] == "Native " + lane
            and record["status"] == "success" and record["runnerEnvironment"] == "github-hosted"
            and record["runnerArchitecture"] == "ARM64"
            and all(ident.fullmatch(record[k]) for k in ("runId","attempt","jobId","artifactId"))
            and re.fullmatch(r"sha256:[0-9a-f]{64}",record["artifactDigest"])
            and record["artifactName"] == "BananaGram-full-quality-unit-"+lane+"-"+commit+"-"+record["attempt"]
            and HEX64.fullmatch(record["sha256"]) and sha256(archive) == record["sha256"],
            "wrong independently verified provider artifact/terminal job record")
    return {"repository":"decoder-dev/Telegram-iOS","workflow":WORKFLOW,"commit":commit,
            "runId":record["runId"],"attempt":record["attempt"],"lane":lane,"target":native_target(LANES[lane]),
            "runner":"macos-26","public":True}

def verify(archive, record, commit, lane, root=ROOT, *, provider_download):
    bind_provider_download(provider_download, archive, record, lane, commit)
    expected_provenance = evidence_record(record, commit, lane, archive)
    checkout_exact(root, commit)
    manifest_path = root/"build-system/qa/full_quality_unit_inventory.json"
    manifest = json_text(manifest_path.read_text())
    require(source_inventory(root) == manifest, "exact frozen source inventory not matching")
    selection = LANES[lane]
    target = native_target(selection)
    methods = [m for f in manifest[selection]["files"] for m in f["methods"]]
    expected = set(methods)
    require(len(methods)==len(expected)==manifest[selection]["method_count"],"non-exact test inventory")
    with zipfile.ZipFile(archive) as z:
        a=Archive(z)
        require(a.json("provenance.json")==expected_provenance, "archive provider provenance differs")
        require(a.json("status.json")=={"stage":"complete","exitCode":0,"nativeAttempted":True,"nativePassed":True},
                "native target did not complete")
        require(a.bytes("inventory.json")==manifest_path.read_bytes(), "archive source manifest differs")
        env=a.json("environment.json")
        require(env.get("platform")=="Darwin" and env.get("arch")=="arm64"
                and env.get("xcode","").splitlines()==["Xcode 26.6","Build version 17F113"]
                and env.get("runtimeIdentifier")=="com.apple.CoreSimulator.SimRuntime.iOS-26-5"
                and env.get("deviceIdentifier")=="com.apple.CoreSimulator.SimDeviceType.iPhone-17"
                and env.get("runtime")=="26.5" and env.get("deviceType")=="iPhone 17"
                and env.get("runnerEnvironment")=="github-hosted" and env.get("runnerArchitecture")=="ARM64"
                and env.get("runnerOS")=="macOS" and env.get("runnerLabel")=="macos-26"
                and env.get("repositoryPrivate") is False,"wrong actual native environment")
        receipt=a.json("receipt.json")
        require(receipt["target"]==target and receipt.get("selectedClass")==CLASS_FILTERS.get(selection) and receipt["method_count"]==len(expected)
                and receipt["receipt_check"]=="PASS" and receipt["exitCode"]==0
                and receipt["bazelSha256"]==BAZEL_SHA and receipt["flags"]==list(FLAGS)
                and receipt["native_provenance_from_actual_runner"]==expected_provenance
                and receipt["externalTerminalSuccessStillRequired"] is True,
                "native invocation receipt differs")
        paths=[Path(receipt[k]) for k in ("checkout","bazelUserRoot","cache","events")]
        checkout,user_root,cache,events=paths
        require(all(p.is_absolute() and ".." not in p.parts for p in paths)
                and user_root==Path("/private/var/tmp")/("_bazel_banana_full_"+record["runId"]+"_"+record["attempt"]+"_"+lane)
                and events==checkout/"full-quality-unit-artifacts"/lane/"events.jsonl"
                and receipt["command"]==expected_command(checkout,user_root,cache,events,target,CLASS_FILTERS.get(selection)),
                "wrong isolated command/path")
        bep=a.text("events.jsonl"); log=a.text("test.log")
        require(receipt["observedSimulator"] == observed_simulator(log), "actual simulator receipt mismatch")
        require(receipt["bep_sha256"]==hashlib.sha256(a.bytes("events.jsonl")).hexdigest()
                and receipt["log_sha256"]==hashlib.sha256(a.bytes("test.log")).hexdigest(),
                "artifact evidence bytes differ")
        uri=urlsplit(verify_bep(bep,target))
        logfile=PurePosixPath(unquote(uri.path))
        require(uri.netloc in ("","localhost") and PurePosixPath(str(user_root)) in logfile.parents
                and logfile.as_posix().endswith("/testlogs/"+target.removeprefix("//").replace(":","/")+"/test.log"),
                "BEP points to another test log")
        events_data=[json_text(line) for line in bep.splitlines() if line.strip()]
        require(events_data[-1].get("lastMessage") is True and sum(e.get("lastMessage") is True for e in events_data)==1,
                "truncated or appended event stream")
        began, passed=set(),set()
        for m in CASE.finditer(log):
            identity,status=parse_identity(m[1]),m[2].lower()
            if status=="started":
                require(identity not in began,"repeated test start");began.add(identity)
            elif status=="passed":
                require(identity in began and identity not in passed,"reordered test pass");passed.add(identity)
        observed=verify_xctest(log,expected,CLASS_FILTERS.get(selection))
        require(set(observed)==expected,"actual XCTest case set differs")
        a.bytes("prepare.log");a.bytes("verifier-host.log");a.bytes("invocation.log")
        return {"lane":lane,"target":target,"commit":commit,"required":len(expected),"observed":len(observed),
                "scope":("XCTest class "+CLASS_FILTERS[selection]+" only") if selection in CLASS_FILTERS else "complete selected target",
                "status":"SUPPLEMENTAL_APPLE_XCTEST_ARTIFACT_VERIFIED",
                "provider_record_source":"INDEPENDENT_OPERATOR_REQUIRED","release_gate":"NOT_SATISFIED_BY_THIS_ALONE"}

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("--archive",type=Path,required=True)
    p.add_argument("--provider-download",type=Path,required=True,help="raw GitHub REST ZIP (not gh run download extracted files)")
    p.add_argument("--provider-record",type=Path,required=True)
    p.add_argument("--commit",required=True)
    p.add_argument("--lane",choices=LANES,required=True)
    a=p.parse_args()
    print(json.dumps(verify(a.archive,json_text(a.provider_record.read_text()),a.commit,a.lane,provider_download=a.provider_download),indent=2))
if __name__=="__main__": main()

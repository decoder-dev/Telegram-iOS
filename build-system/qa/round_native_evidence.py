#!/usr/bin/env python3
"""Strict evidence for the additive round-video Apple XCTest lanes.

Never replace device/legacy/client/signed-upgrade proof or production feature gates.
No remote actions; external successful build records/checksums must be supplied by
the release operator from Codemagic. Source and synthetic fixtures are not tests run.
"""
import argparse
from collections import Counter
import hashlib
import json
from pathlib import Path, PurePosixPath
from urllib.parse import urlsplit, unquote
import re
import stat
import shlex
import subprocess
import sys
import zipfile

ROOT = Path(__file__).resolve().parents[2]
INVENTORY = Path(__file__).with_name("round_native_inventory.json")
BAZEL_SHA = "dd466352a3e4d3581b8898740ee1ff208866ccbe25f8d367c5dcb950219587e6"
INVENTORY_SHA = "7a345646aab167328347490c9c31d2308131c719840840403eec8952bc0ffa7d"
VIDEO_ONLY_SCHEMA_SHA = "fb4223ae82f2c34beea325d1e8120e7b03e71d838f5ccb0c6f5540e7a29fa0df"
PREFIX = "//submodules/TelegramUI/Components/DualVideoMessage/"
def dual(name):
    return PREFIX + name + ":" + name + "Tests"

# Label, exact XCTest class/method filter or no filter. No wildcard/filter override.
LANES = {
    "mac": (
        ("model", dual("DualRoundVideoModel"), None),
        ("file", dual("DualRoundVideoFile"), None),
        ("rendering", dual("DualRoundVideoRendering"), None),
        ("export", dual("DualRoundVideoSafeExport"), None),
    ),
    "playback": (
        ("playback", dual("DualRoundVideoPlayback"), None),
        ("chat", "//submodules/TelegramUI/Components/Chat/ChatMessageInteractiveInstantVideoNode:ChatMessageInteractiveInstantVideoNodeTests", None),
    ),
    "camera": (("camera", dual("DualVideoMessageCamera"), None),),
    "media": (
        ("player", "//submodules/MediaPlayer:UniversalMediaPlayerTests", "MediaPlayerFrameOutputTests"),
        ("list", "//submodules/ChatListUI:ChatListUITests", "ChatListDualRoundVideoThumbnailTests"),
        ("notification", "//Telegram/NotificationService:NotificationServiceTests", "NotificationMediaAttachmentTests/testLegacyDisplayMarkSuppressesAnUnmarkedPayloadThumbnail"),
    ),
    "core": (
        ("metadata", "//submodules/TelegramCore:TelegramCoreTests", "VideoDisplayMetadataTests"),
        ("raw-policy", "//submodules/TelegramCore:TelegramCoreTests", "VideoRawExportPolicyTests"),
        ("wire", "//submodules/TelegramApi:TelegramApiTests", "VideoDisplayMetadataWireTests"),
    ),
}
EXISTING = {
    p: "bananagram-sim-qa-" + p
    for p in ("static", "light", "dark", "signature", "archive-containment", "gift", "round-gallery", "saved-profile")
} | {"signature-unit": "bananagram-signature-native-unit"}

FLAGS = ("--test_output=all", "--cache_test_results=no", "--local_test_jobs=1",
         "--runs_per_test=1", "--flaky_test_attempts=1", "--test_sharding_strategy=disabled")
HEX40 = re.compile(r"[0-9a-f]{40}\Z")
HEX64 = re.compile(r"[0-9a-f]{64}\Z")
ID = re.compile(r"[A-Za-z0-9_-]{1,128}\Z")
METHOD = re.compile(r"[A-Za-z_]\w*/test\w+\Z")
MAX_FILE = 96 * 1024 * 1024
GITHUB_REF = "refs/heads/banana-136-native-qa"
GITHUB_NATIVE_FILE = ".github/workflows/banana136-native-arm64.yml"
GITHUB_EXISTING_FILE = ".github/workflows/banana136-signature-arm64.yml"
GITHUB_NATIVE_WORKFLOW = "banana136-native-arm64"
GITHUB_EXISTING_WORKFLOW = "banana136-signature-arm64"
GITHUB_REPO = re.compile(r"[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+\Z")
GITHUB_NUMBER = re.compile(r"[1-9]\d{0,19}\Z")


def require(ok, message):
    if not ok:
        raise ValueError(message)

def sha256(path):
    h = hashlib.sha256()
    with Path(path).open("rb") as f:
        for block in iter(lambda: f.read(1024 * 1024), b""):
            h.update(block)
    return h.hexdigest()

def json_text(data):
    def unique(pairs):
        out = {}
        for k, v in pairs:
            require(k not in out, "duplicate JSON key")
            out[k] = v
        return out
    return json.loads(data, object_pairs_hook=unique)

def inventory(root=ROOT):
    require(sha256(INVENTORY) == INVENTORY_SHA, "inventory bytes differ from independently reviewed 606-case freeze")
    manifest = json_text(INVENTORY.read_text())
    seen, paths = set(), set()
    for f in manifest["files"]:
        path = PurePosixPath(f["path"])
        require(not path.is_absolute() and ".." not in path.parts and path.suffix == ".swift" and "Tests" in path.parts,
                "unsafe inventory path")
        require(f["path"] not in paths, "duplicate inventory file")
        paths.add(f["path"])
        if root is not None:
            real = root / path
            require(real.is_file() and not real.is_symlink() and sha256(real) == f["sha256"],
                    "inventory source differs: " + f["path"])
        for method in f["methods"]:
            key = (f["target"], method)
            require(METHOD.fullmatch(method) and key not in seen, "duplicate/invalid case identifier")
            seen.add(key)
    require(len(paths) == 95 and len(seen) == 606, "incorrect frozen inventory")
    # Reject omitted or overlapping filters, including accidental partial class names.
    planned = Counter()
    result = {}
    for lane, runs in LANES.items():
        for run, label, pattern in runs:
            if root is not None:
                pkg, target = label.removeprefix("//").split(":")
                build = (root / pkg / "BUILD").read_text()
                rule = "swift_test" if lane == "mac" else "ios_unit_test"
                match = re.search(r"(?m)^"+rule+r'\(\s*name\s*=\s*"'+re.escape(target)+r'"', build)
                require(match is not None, "declared Bazel target does not match native plan: "+label)
                if lane != "mac":
                    # Match exact runner bound to this target, not just any simulator in the file.
                    body=build[match.start():].split("\n)",1)[0]
                    runner=re.search(r'runner\s*=\s*":(\w+)"',body)
                    require(runner is not None,"missing iOS runner: "+label)
                    declaration=re.search(r'(?m)^ios_test_runner\(\s*name\s*=\s*"'+re.escape(runner[1])+r'"([^)]*)\)', build)
                    require(declaration is not None and 'device_type = "iPhone 17"' in declaration[1]
                            and 'os_version = "26.5"' in declaration[1], "different native runner pin: "+label)
            methods = {method for target, method in seen if target == label and matches(method, pattern)}
            require(methods, "no methods in " + lane + "/" + run)
            result[(lane, run)] = methods
            planned.update((label, m) for m in methods)
    require(set(planned) == seen and set(planned.values()) == {1}, "606 cases not covered exactly once")
    return result

def matches(method, pattern):
    return pattern is None or method == pattern or ("/" not in pattern and method.split("/")[0] == pattern)

def parse_identity(raw):
    raw = raw.removeprefix("-[").removesuffix("]")
    # Objective-C XCTest: -[Module.Class method]. Swift: Class.method or Module.Class/method.
    if " " in raw:
        owner, method = raw.rsplit(" ", 1)
    elif "/" in raw:
        owner, method = raw.rsplit("/", 1)
    elif "." in raw:
        owner, method = raw.rsplit(".", 1)
    else:
        raise ValueError("unrecognized XCTest identity")
    result = owner.rsplit(".", 1)[-1] + "/" + method
    require(METHOD.fullmatch(result), "unrecognized XCTest method: " + raw)
    return result

CASE = re.compile(r"^\s*Test Case ['\"](.+?)['\"]\s+(started|passed|failed|skipped)\b.*$", re.M | re.I)
SUMMARY = re.compile(r"Executed\s+(\d+)\s+tests?,\s+with\s+(?:(\d+)\s+tests?\s+skipped\s+and\s+)?(\d+)\s+failures?\b", re.I)

def verify_xctest(log, expected, test_filter):
    starts, passes = Counter(), Counter()
    for m in CASE.finditer(log):
        method, status = parse_identity(m[1]), m[2].lower()
        require(matches(method, test_filter), "unexpected case outside selected class/method")
        require(status in ("started", "passed"), "actual XCTest " + status + ": " + method)
        (starts if status == "started" else passes)[method] += 1
    require(expected <= set(passes), "missing actual XCTest methods: " + ", ".join(sorted(expected - set(passes))))
    require(set(starts) == set(passes) and set(starts.values()) == {1} and set(passes.values()) == {1},
            "missing starts/passes or repeated XCTest execution")
    summaries = [(int(m[1]), int(m[2] or 0), int(m[3])) for m in SUMMARY.finditer(log)]
    require(summaries and all(s == 0 and f == 0 for _, s, f in summaries), "missing/failing/skipped XCTest summary")
    require(max(n for n, _, _ in summaries) == len(passes), "actual aggregate XCTest count differs from method receipts")
    return sorted(passes)

def verify_bep(log, target, *, output=None):
    events = [json_text(line) for line in log.splitlines() if line.strip()]
    starts = [e["started"] for e in events if "started" in e]
    finished = [e["finished"] for e in events if "finished" in e]
    require(len(starts) == len(finished) == 1 and starts[0].get("command") == "test" and starts[0].get("buildToolVersion") == "9.2.0",
            "missing actual pinned Bazel test start/finish")
    exit_code = finished[0].get("exitCode") or {}
    require(exit_code.get("name") == "SUCCESS" and exit_code.get("code", 0) == 0, "Bazel did not finish successfully")
    require(any(e.get("lastMessage") is True for e in events), "incomplete Bazel event stream")
    results = [e for e in events if "testResult" in e]
    summaries = [e for e in events if "testSummary" in e]
    require(len(results) == len(summaries) == 1, "unexpected runs/shards/attempts or missing target results")
    rid = results[0].get("id", {}).get("testResult", {})
    sid = summaries[0].get("id", {}).get("testSummary", {})
    r, s = results[0]["testResult"], summaries[0]["testSummary"]
    require(rid.get("label") == sid.get("label") == target and rid.get("configuration") is not None
            and rid.get("configuration") == sid.get("configuration"), "unexpected/mismatched target/configuration")
    require(rid.get("run", 1) == rid.get("attempt", 1) == 1 and rid.get("shard", 0) in (0, 1), "repeated/invalid run")
    require(r.get("status") == s.get("overallStatus") == "PASSED" and s.get("totalRunCount") == 1,
            "nonpassing/flaky or uncounted Bazel results")
    require(not r.get("cachedLocally", False) and not (r.get("executionInfo") or {}).get("cachedRemotely", False)
            and not s.get("totalNumCached", 0), "cached native result forbidden")
    logs = [f for f in r.get("testActionOutput", []) if f.get("name") == "test.log"]
    require(len(logs) == 1 and logs[0].get("uri", "").startswith("file://"), "Bazel did not emit a real local XCTest log")
    if output is not None:
        from urllib.parse import urlsplit, unquote
        u = urlsplit(logs[0]["uri"])
        require(u.netloc in ("", "localhost") and Path(unquote(u.path)).resolve() == output.resolve(), "Bazel output path differs")
    return logs[0]["uri"]

def expected_command(root, user_root, cache, events, target, test_filter):
    command = ["python3", "-u", str(root / "build-system/Make/Make.py"),
               "--bazelUserRoot=" + str(user_root), "--cacheDir=" + str(cache),
               "--bazelArguments=" + shlex.join((*FLAGS, "--build_event_json_file=" + str(events))),
               "test", "--configurationPath=build-system/sideload-configuration.json", "--disableProvisioningProfiles",
               "--target=" + target]
    if test_filter:
        command.append("--testFilter=" + test_filter)
    return command

def sha_or_fail(path, sha):
    require(isinstance(sha, str) and HEX64.fullmatch(sha) and sha256(path) == sha, "artifact SHA256 mismatch")

class Archive:
    def __init__(self, z):
        self.z = z
        infos = z.infolist()
        names = [i.filename for i in infos]
        require(len(names) == len(set(names)) and len(names) <= 200, "duplicate/oversized ZIP member inventory")
        for i in infos:
            p = PurePosixPath(i.filename)
            require(not p.is_absolute() and ".." not in p.parts and "\\" not in i.filename
                    and not stat.S_ISLNK(i.external_attr >> 16), "unsafe artifact member")
        self.names = set(names)
    def bytes(self, name):
        require(name in self.names, "missing exact artifact member: " + name)
        info = self.z.getinfo(name)
        require(info.file_size <= MAX_FILE and not info.is_dir(), "oversized/non-file artifact member")
        return self.z.read(info)
    def text(self, name):
        return self.bytes(name).decode("utf-8", errors="strict")
    def json(self, name):
        return json_text(self.text(name))

def source_contract(root=ROOT):
    files={
        "capture": "submodules/TelegramUI/Components/DualVideoMessage/DualVideoMessageCamera/Sources/Capture/BananaDualVideoCapturePolicy.swift",
        "export": "submodules/SaveToCameraRoll/Sources/ComposedRoundVideoExport.swift",
        "gallery": "submodules/MediaPickerUI/Sources/BananaGalleryShapeSanitizer.swift",
        "schema": "submodules/TelegramApi/swift_scheme.tl",
        "protocol": "submodules/TelegramCore/Sources/State/Serialization.swift",
        "versions": "versions.json",
    }
    raw=(root/files["capture"]).read_text()
    export=(root/files["export"]).read_text()
    gallery=(root/files["gallery"]).read_text()
    layer=(root/files["protocol"]).read_text()
    versions=json_text((root/files["versions"]).read_text())
    require(versions["app"] == "13.6" and versions["xcode"] == "26.6" and versions["bazel"] == "9.2.0:"+BAZEL_SHA,
            "different pinned application/toolchain version")
    require(re.findall(r"(?m)^\s*public static let rawAtlasDeliveryVerified\s*=\s*(\w+)\s*$",raw)==["false"]
            and re.findall(r"(?m)^private let composedExportHasNativeProof\s*=\s*(\w+)\s*$",export)==["false"],
            "production capture/export proof gate unexpectedly enabled")
    require(re.findall(r"(?m)^\s*static let nativeExportVerified\s*=\s*(\w+)\s*$",gallery)==["false"],
            "production gallery proof gate unexpectedly enabled")
    require(sha256(root/files["schema"])==VIDEO_ONLY_SCHEMA_SHA,
            "closed video QA must use exact video-only codec, never the incompatible offline Layer 240 schema")
    require(re.findall(r"func currentLayer\(\) -> UInt\s*\{\s*return\s+(\d+)\s*\}",layer)==["236"],
            "closed video lane must retain layer236; separate layer240 candidate is not for network")
    return {"app":"13.6","protocolLayer":236,"rawAtlasDeliveryVerified":False,"composedExportHasNativeProof":False,
            "galleryNativeExportVerified":False,"videoOnlySchemaSha256":VIDEO_ONLY_SCHEMA_SHA,
            "sourceSha256":{k:sha256(root/v) for k,v in files.items()}}

def checkout_exact(root, commit):
    require(subprocess.check_output(["git","-C",str(root),"rev-parse","HEAD"], text=True).strip() == commit,
            "native verifier must run from the exact candidate checkout")

def github_provider_receipt(repository, ref, commit, run_id, attempt, phase, workflow_ref, *, native):
    require(isinstance(repository,str) and GITHUB_REPO.fullmatch(repository) and ".." not in repository.split("/")
            and repository.split("/")[0] != "." and repository.split("/")[1] != ".", "invalid GitHub repository")
    require(ref == GITHUB_REF and HEX40.fullmatch(commit) and GITHUB_NUMBER.fullmatch(run_id)
            and GITHUB_NUMBER.fullmatch(attempt), "invalid GitHub branch/run/attempt/commit")
    require(phase in (LANES if native else EXISTING), "invalid GitHub native lane or QA phase")
    file = GITHUB_NATIVE_FILE if native else GITHUB_EXISTING_FILE
    require(workflow_ref == repository+"/"+file+"@"+GITHUB_REF, "GitHub workflow ref differs")
    return {"provider":"github","repository":repository,"ref":ref,"commit":commit,"phase":phase,
            "buildId":"github-"+run_id+"-"+attempt+"-"+phase,"runId":run_id,"attempt":attempt,
            "runnerEnvironment":"github-hosted","runnerArchitecture":"ARM64","workflowRef":workflow_ref,"repositoryPrivate":False}

def expected_github_record(row, phase, *, native):
    # The external release reviewer must obtain this exact terminal-success job
    # record from GitHub. Local artifact JSON is not independently authenticated.
    workflow = GITHUB_NATIVE_WORKFLOW if native else GITHUB_EXISTING_WORKFLOW
    require(row["provider"]=="github" and row["status"]=="success" and row["workflow"]==workflow
            and row["repositoryPrivate"] is False and GITHUB_NUMBER.fullmatch(row["jobId"])
            and row["jobName"]==("Native " if native else "Signature ")+phase
            and GITHUB_NUMBER.fullmatch(row["artifactId"])
            and re.fullmatch(r"sha256:[0-9a-f]{64}",row["artifactDigest"]),
            "missing independently verified public terminal-success GitHub job")
    receipt = github_provider_receipt(row["repository"],row["ref"],row["commit"],row["runId"],row["attempt"],
                                        phase,row["workflowRef"],native=native)
    require(row["buildId"]==receipt["buildId"] and row["runnerEnvironment"]==receipt["runnerEnvironment"]
            and row["runnerArchitecture"]==receipt["runnerArchitecture"], "GitHub external run/attempt/runner identity differs")
    return receipt

def native_provenance(commit, build_id, lane, github_receipt=None):
    base = {"commit":commit,"buildId":build_id,"lane":lane,"workflow":"bananagram-round-native-"+lane,
            "inventorySha256":INVENTORY_SHA,"kind":"APPLE_XCTEST"}
    if github_receipt is None:
        return base  # preserve exact original Codemagic receipt format
    require(github_receipt["commit"]==commit and github_receipt["buildId"]==build_id
            and github_receipt["phase"]==lane, "GitHub native provenance identity differs")
    return base | github_receipt | {"workflow":GITHUB_NATIVE_WORKFLOW,"repositoryPrivate":False}

def verify_native(path, sha, commit, build_id, lane, github_record=None):
    receipt = None
    if github_record is not None:
        receipt = expected_github_record(github_record,lane,native=True)
        require(github_record["commit"]==commit and github_record["buildId"]==build_id
                and github_record["sha256"]==sha and Path(github_record["archive"]).resolve()==Path(path).resolve(),
                "independent GitHub artifact record differs from requested native artifact")
    return verify_native_artifact(path,sha,commit,build_id,lane,native_provenance(commit,build_id,lane,receipt))

def verify_native_artifact(path, sha, commit, build_id, lane, provenance_expected):
    require(HEX40.fullmatch(commit) and ID.fullmatch(build_id) and lane in LANES, "invalid external commit/build/lane")
    sha_or_fail(path, sha)
    checkout_exact(ROOT, commit)
    planned = inventory()
    with zipfile.ZipFile(path) as z:
        a = Archive(z)
        provenance = a.json("provenance.json")
        require(provenance == provenance_expected, "native source/provider/build/lane provenance differs")
        require(a.json("status.json") == {"stage": "complete", "exitCode": 0, "nativeExecuted": True}, "native lane did not complete")
        require(hashlib.sha256(a.bytes("inventory.json")).hexdigest() == INVENTORY_SHA, "different included inventory")
        require(a.json("source-contract.json")==source_contract(),"actual production layer/feature gate receipt differs")
        env = a.json("environment.json")
        require(env["platform"] == "Darwin" and env["arch"] == "arm64" and env["xcode"].splitlines()[0] == "Xcode 26.6",
                "wrong host/Xcode")
        if lane != "mac":
            require(env["runtime"] == "26.5" and env["deviceType"] == "iPhone 17", "wrong simulator runtime/model")
        if provenance_expected.get("provider")=="github":
            require(env.get("runnerEnvironment")=="github-hosted" and env.get("runnerArchitecture")=="ARM64"
                    and env.get("runnerOS")=="macOS" and env.get("runnerLabel")=="macos-26"
                    and env.get("repositoryPrivate") is False, "wrong actual public hosted ARM64 runner")
        results = {}
        for run, target, selected in LANES[lane]:
            prefix = "runs/" + run + "/"
            receipt = a.json(prefix + "receipt.json")
            require(receipt["target"] == target and receipt["filter"] == selected and receipt["exitCode"] == 0
                    and receipt["bazelSha256"] == BAZEL_SHA,
                    "native invocation receipt differs")
            command = receipt["command"]
            root, user_root, cache, events = (Path(receipt[k]) for k in ("checkout", "bazelUserRoot", "cache", "events"))
            require(command == expected_command(root, user_root, cache, events, target, selected) and
                    receipt["flags"] == list(FLAGS), "unexpected native flags/filter")
            require(receipt["bepSha256"] == hashlib.sha256(a.bytes(prefix+"events.jsonl")).hexdigest()
                    and receipt["logSha256"] == hashlib.sha256(a.bytes(prefix+"test.log")).hexdigest(), "evidence digest mismatch")
            logfile = PurePosixPath(unquote(urlsplit(verify_bep(a.text(prefix+"events.jsonl"), target)).path))
            require(PurePosixPath(str(user_root)) in logfile.parents and
                    logfile.as_posix().endswith("/testlogs/"+target.removeprefix("//").replace(":", "/")+"/test.log"),
                    "Bazel event refers to a different build/target log")
            passes = verify_xctest(a.text(prefix+"test.log"), planned[(lane, run)], selected)
            require(receipt.get("actualMethods") == passes, "native receipt methods differ from actual XCTest log")
            results[run] = {"target": target, "required": len(planned[(lane, run)]), "actual": len(passes)}
        return {"lane": lane, "provider":provenance.get("provider","codemagic"),
                "status": "VERIFIED_APPLE_XCTEST_ARTIFACT", "required": sum(r["required"] for r in results.values()),
                "observed": sum(r["actual"] for r in results.values()), "runs": results}

def evidence_args(row, phase=None):
    a = [str(row["archive"]), "--sha256", row["sha256"], "--build-id", row["buildId"]]
    if phase is not None:
        a = ["--"+phase, a[0], "--"+phase+"-sha256", row["sha256"], "--"+phase+"-build-id", row["buildId"]]
    return a

def verify_existing_github_receipt(path, expected):
    """Extra provenance gate only; the original nine phase validators still run."""
    with zipfile.ZipFile(path) as z:
        names=z.namelist()
        require(len(names)==len(set(names)),"duplicate GitHub artifact members")
        require(not any(PurePosixPath(n).is_absolute() or ".." in PurePosixPath(n).parts or "\\" in n for n in names),
                "unsafe GitHub artifact member")
        roots=[n[:-len("commit.txt")] for n in names if n=="commit.txt" or n.endswith("/commit.txt")]
        require(len(roots)==1,"missing/ambiguous original phase root")
        name=roots[0]+"provider-provenance.json"
        require(name in names and z.getinfo(name).file_size <= 16384
                and not stat.S_ISLNK(z.getinfo(name).external_attr >> 16),"missing trustworthy GitHub phase receipt")
        require(json_text(z.read(name).decode("utf-8"))==expected,"GitHub original phase receipt differs")

def verify_matrix(bundle, root=ROOT):
    """All published external terminal-success records are required; never dispatch or fetch."""
    commit = bundle["commit"]
    require(HEX40.fullmatch(commit), "full expected commit required")
    checkout_exact(root, commit)
    inventory(root)
    source_contract(root)
    native, existing = bundle["native"], bundle["existing"]
    require(set(native) == set(LANES) and set(existing) == set(EXISTING), "exact five new lanes and nine existing workflows required")
    ids, github_jobs, github_artifacts=[], [], []
    gh_native_rows={}
    for group, expected in ((native, {p:"bananagram-round-native-"+p for p in LANES}), (existing, EXISTING)):
        for key, workflow in expected.items():
            row = group[key]
            require(row["status"] == "success" and row["commit"] == commit and ID.fullmatch(row["buildId"]),
                    "externally verified terminal-success record missing: " + key)
            ids.append(row["buildId"]); sha_or_fail(row["archive"], row["sha256"])
            provider=row.get("provider","codemagic")
            if provider=="github":
                receipt=expected_github_record(row,key,native=group is native)
                github_jobs.append((row["repository"],row["jobId"]))
                github_artifacts.append((row["repository"],row["artifactId"]))
                if group is native:
                    gh_native_rows[key]=row
                else:
                    verify_existing_github_receipt(row["archive"],receipt)
            else:
                require(provider=="codemagic" and row["workflow"]==workflow and not row["buildId"].startswith("github-"),"unexpected native provider/workflow: "+key)
    require(len(ids)==len(set(ids))==14 and len(github_jobs)==len(set(github_jobs)) and len(github_artifacts)==len(set(github_artifacts)),
            "distinct external successful build/job IDs required")
    reports = {}
    for lane,row in native.items():
        args=(row["archive"],row["sha256"],commit,row["buildId"],lane)
        reports[lane]=verify_native(*args,github_record=gh_native_rows[lane]) if lane in gh_native_rows else verify_native(*args)
    require(sum(r["required"] for r in reports.values()) == 606, "missing required native methods")
    # Invoke original strict readers unchanged. Existing signature invokes three-shard
    # verifier and checks static/light/dark plus additional actual signature evidence.
    validations = []
    specs = [("signature_evidence.py", None, ("static","light","dark","signature")),
             ("signature_unit_evidence.py","signature-unit", ()),
             ("archive_containment_evidence.py","archive-containment",()),
             ("gift_evidence.py","gift",("static",)),
             ("round_gallery_evidence.py","round-gallery",("static",)),
             ("saved_profile_evidence.py","saved-profile",("static",))]
    for script, primary, phases in specs:
        command = [sys.executable,str(root/"Tests/IndependentRelease"/script),"--commit",commit]
        if primary:
            command += evidence_args(existing[primary])
        for phase in phases:
            command += evidence_args(existing[phase],phase)
        completed = subprocess.run(command, cwd=root,text=True,stdout=subprocess.PIPE,stderr=subprocess.PIPE,timeout=900)
        require(completed.returncode == 0, script+" rejected evidence: "+completed.stderr[-1000:]+" "+completed.stdout[-1000:])
        validations.append({"validator":script, "report":json_text(completed.stdout)})
    return {"status":"VERIFIED_NATIVE_UNIT_AND_EXISTING_OFFLINE_UI_ONLY","commit":commit,"requiredNativeUnitMethods":606,
            "native":reports,"existingValidators":validations,"nativeWorkflowCount":5,"existingWorkflowCount":9,
            "releaseApproved":False,"physicalDeviceAndLegacyWireVerified":False}

def main():
    p=argparse.ArgumentParser(description=__doc__)
    sub=p.add_subparsers(dest="mode",required=True)
    one=sub.add_parser("native"); one.add_argument("archive",type=Path); one.add_argument("--sha256",required=True)
    one.add_argument("--commit",required=True); one.add_argument("--build-id",required=True); one.add_argument("--lane",choices=LANES,required=True)
    one.add_argument("--provider",choices=("codemagic","github"),default="codemagic")
    one.add_argument("--github-record",type=Path,help="Independent terminal-success public hosted job record for GitHub")
    matrix=sub.add_parser("matrix"); matrix.add_argument("external_manifest",type=Path)
    sub.add_parser("inventory")
    args=p.parse_args()
    try:
        if args.mode=="inventory":
            runs=inventory(); out={"status":"SOURCE_INVENTORY_ONLY","methods":sum(map(len,runs.values())),
                                  "runs":{l+"/"+r:len(v) for (l,r),v in runs.items()},"nativeExecuted":False}
        elif args.mode=="native":
            require((args.provider=="github")==bool(args.github_record),"GitHub requires independent provider record; no Codemagic masquerade")
            record=json_text(args.github_record.read_text()) if args.github_record else None
            out=verify_native(args.archive,args.sha256,args.commit,args.build_id,args.lane,github_record=record)
        else:
            out=verify_matrix(json_text(args.external_manifest.read_text()))
    except (ValueError,KeyError,TypeError,AttributeError,IndexError,OSError,zipfile.BadZipFile,subprocess.SubprocessError) as e:
        print(json.dumps({"status":"NOT_VERIFIED","releaseApproved":False,"issue":str(e)},indent=2)); return 1
    print(json.dumps(out,indent=2)); return 0

if __name__=="__main__":
    raise SystemExit(main())

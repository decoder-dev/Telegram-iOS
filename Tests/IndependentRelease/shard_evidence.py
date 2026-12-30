#!/usr/bin/env python3
"""Fail-closed virtual merge of three independent Codemagic native QA builds.

No archive extraction or copying multi-GB recordings. The original evidence
checker still verifies the entire 91-case matrix, plus the fixed 177 static
capture inventory, every phase's native source/build provenance and SHA256.
Pass external Codemagic terminal-success build IDs and published checksums.
"""
import argparse
from collections import Counter
from contextlib import ExitStack
import hashlib
import json
import math
from pathlib import Path, PurePosixPath
import re
import zipfile

from evidence import check, names_for, png

PHASES = ("static", "light", "dark")
PLAN = json.loads(Path(__file__).with_name("static_shard_plan.json").read_text())
HEX64 = re.compile(r"[a-f0-9]{64}")
HEX40 = re.compile(r"[a-f0-9]{40}")


def sha256(path):
    digest = hashlib.sha256()
    with Path(path).open("rb") as f:
        for block in iter(lambda: f.read(1024 * 1024), b""):
            digest.update(block)
    return digest.hexdigest()


class EvidenceArchive:
    def __init__(self, archive):
        self.archive = archive
        names = archive.namelist()
        if len(names) != len(set(names)):
            raise ValueError("duplicate ZIP member names")
        if any(PurePosixPath(n).is_absolute() or ".." in PurePosixPath(n).parts for n in names):
            raise ValueError("unsafe ZIP member path")
        roots = [n[:-len("commit.txt")] for n in names if n == "commit.txt" or n.endswith("/commit.txt")]
        if len(roots) != 1:
            raise ValueError("expected exactly one commit.txt")
        self.root = roots[0]

    def read(self, path, n):
        with self.archive.open(self.root + path) as f:
            return f.read(n)


def inspect_shards(paths, expected_commit, checksums, build_ids):
    if set(paths) != set(PHASES) or set(checksums) != set(PHASES) or set(build_ids) != set(PHASES):
        raise ValueError("exact static, light and dark shards, checksums and build IDs are required")
    if not HEX40.fullmatch(expected_commit):
        raise ValueError("full expected commit required")
    if len(set(build_ids.values())) != 3 or any(not str(v).strip() for v in build_ids.values()):
        raise ValueError("three distinct external native build IDs required")
    issues, summaries, reports, environments = [], {}, {}, {}
    with ExitStack() as stack:
        archives = {}
        for phase in PHASES:
            try:
                checksum = checksums[phase]
                if not HEX64.fullmatch(checksum) or sha256(paths[phase]) != checksum:
                    raise ValueError("published artifact SHA256 mismatch")
                archive = stack.enter_context(zipfile.ZipFile(paths[phase]))
                archives[phase] = EvidenceArchive(archive)
            except (OSError, ValueError, zipfile.BadZipFile) as exc:
                issues.append(f"{phase}: {exc}")
        if len(archives) != 3:
            return issues, summaries

        def data(phase, path, limit=2**20, prefix=False):
            try:
                raw = archives[phase].read(path, limit+1)
                if len(raw) > limit and not prefix:
                    raise ValueError("oversized metadata")
                return raw[:limit]
            except (KeyError, OSError, ValueError, zipfile.BadZipFile) as exc:
                issues.append(f"{phase}/{path}: {exc}")
                return b""

        def report(phase, path):
            try:
                return json.loads(data(phase, path))
            except (ValueError, UnicodeError):
                issues.append(f"{phase}/{path}: invalid JSON")
                return None

        def shot(phase, path):
            if not png(data(phase, path, 33, True)):
                issues.append(f"{phase}/{path}: invalid or missing PNG")

        def movie(phase, path):
            header = data(phase, path, 32, True)
            if len(header) < 12 or header[4:8] != b"ftyp":
                issues.append(f"{phase}/{path}: invalid or missing recording")

        for phase in PHASES:
            commit = data(phase, "commit.txt").decode("ascii", "replace").strip()
            status = data(phase, "status.txt").decode("utf-8", "replace").splitlines()
            actual_phase = data(phase, "phase.txt").decode("ascii", "replace").strip()
            provenance = report(phase, "shard-provenance.json")
            if commit != expected_commit:
                issues.append(f"{phase}: commit mismatch")
            if Counter(status) != Counter(["stage=complete", "status=0"]):
                issues.append(f"{phase}: workflow did not complete successfully: {status!r}")
            if actual_phase != phase:
                issues.append(f"{phase}: wrong actual phase {actual_phase!r}")
            if (not isinstance(provenance, dict) or provenance.get("commit") != expected_commit
                    or provenance.get("phase") != phase or provenance.get("buildId") != build_ids[phase]
                    or not HEX64.fullmatch(str(provenance.get("ipaSha256", "")))):
                issues.append(f"{phase}: invalid native build provenance or unexpected build ID")
            summaries[phase] = {"buildId": build_ids[phase], "artifactSha256": checksums[phase],
                                "ipaSha256": provenance.get("ipaSha256") if isinstance(provenance,dict) else None}
            for path in ("preflight.log", "simulator-build.log"):
                if not data(phase, path, 64, True):
                    issues.append(f"{phase}: no actual native {path}")
            env = data(phase, "environment.txt").decode("utf-8", "replace").splitlines()
            if not env or env[0] != expected_commit:
                issues.append(f"{phase}: actual environment commit mismatch")
            stack_lines = tuple(line for line in env if line.startswith(("Xcode ", "Build version ", "iOS ")))
            if not (any(x.startswith("Xcode ") for x in stack_lines)
                    and any(x.startswith("Build version ") for x in stack_lines)
                    and any(x.startswith("iOS ") for x in stack_lines)):
                issues.append(f"{phase}: missing actual Xcode or iOS runtime evidence")
            environments[phase] = stack_lines
        if len(set(environments.values())) != 1:
            issues.append("different actual Xcode/iOS runtime across shards")

        static = "static"
        captures = data(static, "captures.txt").decode("utf-8", "replace").splitlines()
        expected_captures = set(PLAN["captures"])
        if len(captures) != len(expected_captures) or set(captures) != expected_captures:
            issues.append("static: coverage mismatch (missing: " + ", ".join(sorted(expected_captures-set(captures)))
                          + "; unexpected: " + ", ".join(sorted(set(captures)-expected_captures)) + ")")
        summaries[static]["captures"] = len(set(captures))
        for name, target in PLAN["captures"].items():
            shot(static, f"screens/{name}.png")
            traits = report(static, f"traits/{name}.json")
            if not isinstance(traits, dict):
                issues.append(f"static/{name}: missing or malformed actual traits")
                continue
            w,h = traits.get("width"),traits.get("height")
            geometry = all(type(v) in (int,float) and math.isfinite(v) and v>0 for v in (w,h))
            valid = (traits.get("screen")==target and geometry
                     and type(traits.get("renderedThemeIndex")) is int
                     and traits.get("largestText") is name.startswith("xl-")
                     and traits.get("highContrast") is name.startswith(("contrast-","xl-contrast-")))
            if geometry:
                if name.startswith("narrow-"): valid &= w<=390 and traits.get("tablet") is False
                if name.startswith("tablet-"): valid &= traits.get("tablet") is True
                if name.startswith("landscape-"): valid &= w>h
            if not valid:
                issues.append(f"static/{name}: missing or wrong actual screen/traits/device geometry")
        for name in PLAN["navigation"]:
            movie(static, f"navigation/{name}.mp4")
        shot(static, "welcome-light.png")
        shot(static, "welcome-dark.png")
        movie(static, "first-launch.mp4")

        expected = names_for("ux-next")
        union=[]
        for phase in ("light", "dark"):
            if data(phase, "interaction-status.txt").strip() != b"0":
                issues.append(f"{phase}: interaction process did not complete successfully")
            if data(phase, "interaction-scope.txt").strip() != b"--skip-round-video":
                issues.append(f"{phase}: wrong interaction scope")
            rows=report(phase, "interactions/results.json")
            if not isinstance(rows,list):
                rows=[]
                issues.append(f"{phase}: missing scenario array")
            reports[phase]=rows
            names=[r.get("scenario") if isinstance(r,dict) else None for r in rows]
            required={n for n in expected if n.startswith(phase+"-")}
            if (not all(isinstance(n,str) for n in names)
                    or len(names)!=len(required) or set(names)!=required):
                issues.append(f"{phase}: incorrect/duplicate/missing appearance scenario matrix")
            summaries[phase]["observed"]=len(rows)
            summaries[phase]["passed"]=sum(isinstance(r,dict) and r.get("passed") is True and r.get("failure") is None for r in rows)
            union.extend(rows)

        # Reuse the entire original strict validator over a virtual combined
        # directory. No sibling shard can supply another shard's missing case.
        result_bytes=json.dumps(union,ensure_ascii=False).encode()
        def combined_read(path,n):
            if path=="interactions/results.json":
                return result_bytes[:n]
            if path.startswith("interactions/light-"):
                return archives["light"].read(path,n)
            if path.startswith("interactions/dark-"):
                return archives["dark"].read(path,n)
            return archives["static"].read(path,n)
        issues.extend(check(combined_read,expected_commit,"ux-next"))
    return issues,summaries


def main():
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--commit",required=True)
    for phase in PHASES:
        cli.add_argument("--"+phase,type=Path,required=True)
        cli.add_argument("--"+phase+"-sha256",required=True)
        cli.add_argument("--"+phase+"-build-id",required=True)
    a=cli.parse_args()
    try:
        issues, summaries=inspect_shards(
            {p:getattr(a,p) for p in PHASES},a.commit,
            {p:getattr(a,p+"_sha256") for p in PHASES},
            {p:getattr(a,p+"_build_id") for p in PHASES})
    except (OSError,ValueError,zipfile.BadZipFile) as exc:
        issues,summaries=[str(exc)],{}
    print(json.dumps({"expected_cases":91,"expected_static_captures":len(PLAN["captures"]),
                      "artifact_structure_ok":not issues,"shards":summaries,"issues":issues},indent=2))
    return int(bool(issues))


if __name__=="__main__":
    raise SystemExit(main())

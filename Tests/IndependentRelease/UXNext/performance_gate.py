"""Compare normalized, externally measured iOS performance evidence; never measures Linux itself."""
import argparse
import json
import math
from pathlib import Path
from statistics import median

BASE_SHA = "6b840ff8003449d9a0129b19b1b997c6c8bd17d7"
REQUIRED_CLASSES = ("narrow", "large")
METRICS = {
    "launch.responsive_s": "s",
    "launch.peak_resident_mb": "MB",
    "scroll.wall_s": "s",
    "scroll.cpu_s": "s",
    "scroll.peak_resident_mb": "MB",
    "scroll.hitches": "count",
    "typing.wall_s": "s",
    "typing.cpu_s": "s",
    "typing.peak_resident_mb": "MB",
    "search.wall_s": "s",
    "search.cpu_s": "s",
    "search.peak_resident_mb": "MB",
    "idle.cpu_60s": "s",
    "background.cpu_60s": "s",
}
MATCH = ("device_model", "device_class", "runtime", "os_build", "host_id", "hardware",
         "build_configuration", "optimization", "locale", "appearance", "fixture_sha",
         "thermal_state", "network_state", "test_source_sha", "workload_settings")


def finite(x):
    return type(x) in (float, int) and math.isfinite(x) and x >= 0


def evaluate(baseline, candidate, expected_candidate, expected_baseline=BASE_SHA):
    errors, flags, comparisons = [], [], []
    def fail(reason): errors.append(reason)
    if (baseline.get("commit") != expected_baseline or len(expected_baseline)!=40 or any(c not in "0123456789abcdef" for c in expected_baseline)):
        fail("wrong baseline commit")
    if (candidate.get("commit") != expected_candidate or expected_candidate == expected_baseline
        or len(expected_candidate) != 40 or any(c not in "0123456789abcdef" for c in expected_candidate)):
        fail("wrong candidate commit")
    indexed = []
    for label, payload in (("baseline", baseline), ("candidate", candidate)):
        by_class = {}
        runs = payload.get("device_runs")
        if not isinstance(runs, list):
            fail(label+" missing device runs"); indexed.append(by_class); continue
        for run in runs:
            if not isinstance(run, dict):
                fail(label+" malformed run"); continue
            device_class = run.get("device_class")
            if device_class not in REQUIRED_CLASSES or device_class in by_class:
                fail(label+" invalid/duplicate device class"); continue
            by_class[device_class] = run
            if run.get("runtime") not in ("ios-simulator", "ios-physical"):
                fail(label+" "+device_class+" non-iOS runtime")
            for key in MATCH:
                val = run.get(key)
                if not isinstance(val, str) or not val.strip():
                    fail(label+" "+device_class+" invalid/missing "+key)
            if run.get("workload_all_actions_passed") is not True:
                fail(label+" "+device_class+" workload failed/not verified")
            if run.get("idle_trace_reviewed") is not True or run.get("unexpected_background_activity") is not False:
                fail(label+" "+device_class+" idle/background work not cleared")
            raw = run.get("raw_artifacts")
            if not isinstance(raw,list) or not raw or any(not isinstance(x,str) or not x.strip() for x in raw):
                fail(label+" "+device_class+" missing raw artifact references")
        indexed.append(by_class)
    for device_class in REQUIRED_CLASSES:
        left, right = (a.get(device_class) for a in indexed)
        if not left or not right:
            fail("missing matched "+device_class+" runs"); continue
        for key in MATCH:
            if left.get(key) != right.get(key):
                fail(device_class+" context mismatch: "+key)
        for name, unit in METRICS.items():
            data = []
            for label, run in (("baseline",left),("candidate",right)):
                metrics = run.get("metrics", {})
                value = metrics.get(name) if isinstance(metrics, dict) else None
                if not isinstance(value,dict) or value.get("unit") != unit:
                    fail(device_class+" "+label+" missing/wrong unit: "+name); continue
                samples = value.get("samples")
                if not isinstance(samples,list) or len(samples) < 5 or not all(finite(x) for x in samples):
                    fail(device_class+" "+label+" needs >=5 finite measured samples: "+name); continue
                data.append(samples)
            if len(data) != 2:
                continue
            before, after = map(median,data)
            relative = (after-before)/before if before > 0 else None
            changed = after > before * 1.10 if before > 0 else after > 0
            if changed:
                flags.append({"device":device_class,"metric":name,"baseline_median":before,
                              "candidate_median":after,"relative_change":relative})
            comparisons.append({"device":device_class,"metric":name,"unit":unit,
                                "baseline_median":before,"candidate_median":after,
                                "baseline_range":[min(data[0]),max(data[0])],
                                "candidate_range":[min(data[1]),max(data[1])]})
    # Evidence quality is not performance, and even comparable evidence can contain investigate flags.
    return {"status":"NOT_VERIFIED" if errors else "INVESTIGATE" if flags else "COMPARABLE_NO_FLAG",
            "issues":errors,"investigate":flags,"comparisons":comparisons,
            "physical_only_battery_claim":False,
            "note":"Normalized evidence structure only; inspect real XCTest/Instruments/physical traces independently."}


if __name__ == "__main__":
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument("baseline", type=Path)
    ap.add_argument("candidate", type=Path)
    ap.add_argument("--commit", required=True)
    ap.add_argument("--baseline-commit", default=BASE_SHA, help="Explicit full comparison baseline SHA")
    args=ap.parse_args()
    try:
        left=json.loads(args.baseline.read_text()); right=json.loads(args.candidate.read_text())
        if not isinstance(left,dict) or not isinstance(right,dict): raise ValueError("expected JSON objects")
        result=evaluate(left,right,args.commit,args.baseline_commit)
    except (OSError,ValueError) as e:
        result={"status":"NOT_VERIFIED","issues":[str(e)]}
    print(json.dumps(result,indent=2,allow_nan=False))
    raise SystemExit(0 if result["status"]=="COMPARABLE_NO_FLAG" else 1)

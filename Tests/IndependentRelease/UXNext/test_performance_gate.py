"""Synthetic comparator tests, not device performance measurements."""
import unittest
from copy import deepcopy

from performance_gate import BASE_SHA, METRICS, REQUIRED_CLASSES, evaluate

CANDIDATE="a"*40


def specimen(commit):
    result={"commit":commit,"device_runs":[]}
    for kind in REQUIRED_CLASSES:
        run={"device_model":kind+" test device","device_class":kind,
             "runtime":"ios-simulator","os_build":"simulator OS","host_id":"mac-1",
             "hardware":"same test host","build_configuration":"release","optimization":"optimized",
             "locale":"en","appearance":"light","fixture_sha":"c"*40,
             "thermal_state":"nominal","network_state":"offline","test_source_sha":"d"*40,
             "workload_settings":"identical","workload_all_actions_passed":True,
             "idle_trace_reviewed":True,"unexpected_background_activity":False,
             "raw_artifacts":["run.xcresult","instrument.trace"],
             "metrics":{k:{"unit":v,"samples":[9.,10.,10.,10.,11.]} for k,v in METRICS.items()}}
        result["device_runs"].append(run)
    return result


class EvidenceTests(unittest.TestCase):
    def check(self,b,c):
        return evaluate(b,c,CANDIDATE)
    def test_matched_complete_evidence_can_be_comparable_not_battery_pass(self):
        r=self.check(specimen(BASE_SHA),specimen(CANDIDATE))
        self.assertEqual(r["status"],"COMPARABLE_NO_FLAG")
        self.assertFalse(r["physical_only_battery_claim"])
    def test_explicit_signature_baseline(self):
        baseline="a36002eea45e7cd40bf597867d6403a83da244a0"
        self.assertEqual(evaluate(specimen(baseline),specimen(CANDIDATE),CANDIDATE,baseline)["status"],"COMPARABLE_NO_FLAG")
        self.assertEqual(evaluate(specimen(BASE_SHA),specimen(CANDIDATE),CANDIDATE,baseline)["status"],"NOT_VERIFIED")
        self.assertEqual(evaluate(specimen(baseline),specimen(baseline),baseline,baseline)["status"],"NOT_VERIFIED")
    def test_regression_and_zero_to_positive_activity_flagged(self):
        b=specimen(BASE_SHA); c=specimen(CANDIDATE)
        b["device_runs"][1]["metrics"]["background.cpu_60s"]["samples"]=[0.]*5
        c["device_runs"][1]["metrics"]["background.cpu_60s"]["samples"]=[.03]*5
        c["device_runs"][0]["metrics"]["search.cpu_s"]["samples"]=[12.]*5
        r=self.check(b,c)
        self.assertEqual(r["status"],"INVESTIGATE")
        self.assertEqual({v["metric"] for v in r["investigate"]},{"search.cpu_s","background.cpu_60s"})
    def test_exact_10_percent_not_flagged(self):
        b=specimen(BASE_SHA); c=specimen(CANDIDATE)
        c["device_runs"][0]["metrics"]["search.cpu_s"]["samples"]=[11.]*5
        self.assertEqual(self.check(b,c)["status"],"COMPARABLE_NO_FLAG")
    def test_missing_iteration_and_non_finite_not_verified(self):
        for values in ([10]*4,[float("nan")]*5,[True]*5,[-1]*5):
            b=specimen(BASE_SHA); c=specimen(CANDIDATE)
            c["device_runs"][1]["metrics"]["launch.responsive_s"]["samples"]=values
            self.assertEqual(self.check(b,c)["status"],"NOT_VERIFIED")
    def test_environment_or_commit_mismatch(self):
        for k,v in (("os_build","new OS"),("thermal_state","serious"),("test_source_sha","new-test"),("runtime","linux")):
            with self.subTest(key=k):
                b=specimen(BASE_SHA); c=specimen(CANDIDATE); c["device_runs"][0][k]=v
                self.assertEqual(self.check(b,c)["status"],"NOT_VERIFIED")
        self.assertEqual(self.check(specimen(CANDIDATE), specimen(CANDIDATE))["status"],"NOT_VERIFIED")
    def test_idle_unreviewed_activity_or_failed_workload_cannot_pass(self):
        for k,v in (("idle_trace_reviewed",False),("unexpected_background_activity",True),("workload_all_actions_passed",False),("raw_artifacts",[])):
            b=specimen(BASE_SHA); c=specimen(CANDIDATE); c["device_runs"][0][k]=v
            self.assertEqual(self.check(b,c)["status"],"NOT_VERIFIED")
    def test_missing_large_device_not_pass(self):
        b=specimen(BASE_SHA); c=specimen(CANDIDATE); c["device_runs"].pop()
        self.assertEqual(self.check(b,c)["status"],"NOT_VERIFIED")


if __name__=="__main__": unittest.main()

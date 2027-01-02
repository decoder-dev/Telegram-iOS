"""Synthetic verifier controls only, never native/CI evidence."""
import hashlib
import warnings
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import zipfile
import sys
sys.path.insert(0,str(Path(__file__).resolve().parents[2]/"build-system/qa"))
import verify_full_quality_unit as gate

class FullQualityArchive(unittest.TestCase):
    def setUp(self):
        td=tempfile.TemporaryDirectory(); self.addCleanup(td.cleanup); self.root=Path(td.name)
        self.commit="a"*40; self.lane=getattr(self,"fixture_lane","appearance"); self.selection=gate.LANES[self.lane]; self.target=gate.native_target(self.selection); self.test_class=gate.CLASS_FILTERS.get(self.selection,"FixtureTests")
        self.manifest={self.selection:{"method_count":1,"files":[{"methods":[self.test_class+"/testCase"]}]}}
        manifest_path=self.root/"build-system/qa/full_quality_unit_inventory.json"
        manifest_path.parent.mkdir(parents=True);self.manifest_bytes=json.dumps(self.manifest).encode()
        manifest_path.write_bytes(self.manifest_bytes)
        self.provider={"repository":"decoder-dev/Telegram-iOS","repositoryPrivate":False,"workflow":gate.WORKFLOW,
                       "ref":"refs/heads/main","commit":self.commit,"jobName":"Native "+self.lane,"status":"success",
                       "runnerEnvironment":"github-hosted","runnerArchitecture":"ARM64","runId":"123","attempt":"1",
                       "jobId":"456","artifactId":"789","artifactDigest":"sha256:"+"b"*64,
                       "artifactName":"BananaGram-full-quality-unit-"+self.lane+"-"+self.commit+"-1"}
        self.provenance={"repository":"decoder-dev/Telegram-iOS","workflow":gate.WORKFLOW,"commit":self.commit,
                         "runId":"123","attempt":"1","lane":self.lane,"target":self.target,"runner":"macos-26","public":True}
        self.udid="F08C8591-4076-45FE-808D-5277B1A9B8C0"
        self.provider["apiArtifact"]={"id":789,"name":self.provider["artifactName"],"expired":False,
                                     "workflow_run":{"id":123,"head_sha":self.commit,"head_branch":"main"}}
        self.provider["apiRun"]={"id":123,"run_attempt":1,"head_sha":self.commit,"head_branch":"main",
                                 "path":gate.WORKFLOW,"event":"workflow_dispatch",
                                 "repository":{"full_name":"decoder-dev/Telegram-iOS","private":False}}
        self.provider["apiJobsURL"]="https://api.github.com/repos/decoder-dev/Telegram-iOS/actions/runs/123/attempts/1/jobs"
        self.provider["apiJob"]={"id":456,"run_id":123,"run_attempt":1,"head_sha":self.commit,
                                 "name":"Native "+self.lane,"status":"completed","conclusion":"success",
                                 "labels":["macos-26"],"steps":[{"name":"Upload only exact evidence ZIP and SHA256",
                                                                "status":"completed","conclusion":"success"}]}
        self.env={"runtimeIdentifier":"com.apple.CoreSimulator.SimRuntime.iOS-26-5",
                  "deviceIdentifier":"com.apple.CoreSimulator.SimDeviceType.iPhone-17","platform":"Darwin","arch":"arm64","xcode":"Xcode 26.6\nBuild version 17F113",
                  "runtime":"26.5","deviceType":"iPhone 17","runnerEnvironment":"github-hosted","runnerArchitecture":"ARM64",
                  "runnerOS":"macOS","runnerLabel":"macos-26","repositoryPrivate":False}
        self.checkout=Path("/Users/runner/work/Telegram-iOS/Telegram-iOS")
        self.user_root=Path("/private/var/tmp/_bazel_banana_full_123_1_"+self.lane)
        self.cache=Path("/Users/runner/banana-bazel-qa-actions")
        self.events=self.checkout/"full-quality-unit-artifacts"/self.lane/"events.jsonl"
        self.log_path=self.user_root/"hash/execroot/main/bazel-out/ios/testlogs"/self.target.removeprefix("//").replace(":","/")/"test.log"
        self.archive=self.root/"native.zip"; self.raw=self.root/"github-download.zip"

    def make(self, *, wrong_commit=False, incomplete=False, updated_manifest=False, cached=False, extra=False, wrong_log=False, stale_toolchain=False, wrong_runtime=False, wrong_disposal=False, missing_destination=False, baseline_command=False):
        methods=[self.test_class+"/testCase"]+(["FixtureTests/testExtra"] if extra else [])
        lines=[]
        for identity in methods:
            c,m=identity.split("/")
            lines.extend([f"Test Case '-[{c} {m}]' started.",f"Test Case '-[{c} {m}]' passed."])
        os_version="27.0" if wrong_runtime else "26.5"
        prefix=["INFO Creating a new simulator:", "Name: New-iPhone 17-"+os_version,
                "OS: iOS "+os_version, "Type: iPhone 17","INFO Created new simulator "+self.udid+"."]
        if missing_destination:prefix=[]
        endid="00000000-0000-0000-0000-000000000000" if wrong_disposal else self.udid
        log="\n".join(prefix+lines+[f"Executed {len(methods)} tests, with 0 failures.",
                                   "INFO Deleting simulator "+endid+" asynchronously."])+"\n"
        ident={"label":self.target,"configuration":{"id":"fixture"}}
        original=self.log_path if not wrong_log else Path("/tmp/wrong/test.log")
        events=[{"started":{"command":"test","buildToolVersion":"9.2.0"}},
                {"id":{"testResult":{**ident,"run":1,"attempt":1,"shard":0}}, "testResult":{"status":"PASSED","cachedLocally":cached,"testActionOutput":[{"name":"test.log","uri":original.as_uri()}]}},
                {"id":{"testSummary":ident},"testSummary":{"overallStatus":"PASSED","totalRunCount":1}},
                {"finished":{"exitCode":{"name":"SUCCESS","code":0}},"lastMessage":True}]
        bep="\n".join(json.dumps(x) for x in events)+"\n"
        receipt={"selectedClass":gate.CLASS_FILTERS.get(self.selection),"observedSimulator":{"runtime":"26.5","deviceType":"iPhone 17","udid":self.udid}, "target":self.target,"method_count":1,"receipt_check":"PASS","exitCode":0,"bazelSha256":gate.BAZEL_SHA,
                 "flags":list(gate.FLAGS),"native_provenance_from_actual_runner":self.provenance,
                 "externalTerminalSuccessStillRequired":True,"checkout":str(self.checkout),"bazelUserRoot":str(self.user_root),
                 "cache":str(self.cache),"events":str(self.events),
                 "command":gate.expected_command(self.checkout,self.user_root,self.cache,self.events,self.target,None if baseline_command else gate.CLASS_FILTERS.get(self.selection)),
                 "bep_sha256":hashlib.sha256(bep.encode()).hexdigest(),"log_sha256":hashlib.sha256(log.encode()).hexdigest()}
        envelope=dict(self.provenance)
        if wrong_commit:envelope["commit"]="b"*40
        env=dict(self.env)
        if stale_toolchain:env["xcode"]="Xcode 26.6\nBuild version 17F000"
        status={"stage":"complete","exitCode":0,"nativeAttempted":True,"nativePassed":not incomplete}
        with zipfile.ZipFile(self.archive,"w") as z:
            for name,obj in (("provenance.json",envelope),("status.json",status),("environment.json",env),("receipt.json",receipt)):
                z.writestr(name,json.dumps(obj))
            z.writestr("inventory.json",b"{}" if updated_manifest else self.manifest_bytes)
            z.writestr("events.jsonl",bep)
            z.writestr("test.log",log)
            for name in ("prepare.log","verifier-host.log","invocation.log"):z.writestr(name,"SYNTHETIC")
        self.provider["sha256"]=gate.sha256(self.archive)
        self.envelope()

    def envelope(self, *, extra=None, wrong_checksum=False, duplicate=False):
        name="BananaGram-"+self.commit+"-full-quality-unit-"+self.lane+".zip"
        with zipfile.ZipFile(self.raw,"w") as z:
            z.write(self.archive,name)
            digest="b"*64 if wrong_checksum else self.provider["sha256"]
            z.writestr(name+".sha256",digest+"  "+name+"\n")
            if extra:z.writestr(extra,b"unexpected")
            if duplicate:
                with warnings.catch_warnings():
                    warnings.simplefilter("ignore", UserWarning)
                    z.writestr(name,b"unexpected")
        self.provider["apiArtifact"]["digest"]=self.provider["artifactDigest"]="sha256:"+gate.sha256(self.raw)
        self.provider["apiArtifact"]["size_in_bytes"]=self.raw.stat().st_size

    def check(self):
        with patch.object(gate,"checkout_exact"),patch.object(gate,"source_inventory",return_value=self.manifest):
            return gate.verify(self.archive,self.provider,self.commit,self.lane,self.root,provider_download=self.raw)

    def test_exact_artifact_control(self):
        self.make()
        self.assertEqual(self.check()["observed"],1)
        self.assertEqual(self.check()["release_gate"],"NOT_SATISFIED_BY_THIS_ALONE")

    def test_reject_wrong_provenance_no_success_inventory_cached_extra_log_toolchain(self):
        for args in (dict(wrong_commit=True),dict(incomplete=True),dict(updated_manifest=True),dict(cached=True),
                     dict(extra=True),dict(wrong_log=True),dict(stale_toolchain=True)):
            with self.subTest(args=args):
                self.make(**args)
                with self.assertRaises(ValueError):self.check()
        self.make()
        self.provider["status"]="failure"
        with self.assertRaises(ValueError):self.check()

    def test_provider_digest_is_of_entire_outer_download_not_inner_receipt(self):
        self.make()
        self.provider["apiArtifact"]["digest"]=self.provider["artifactDigest"]="sha256:"+self.provider["sha256"]
        with self.assertRaises(ValueError):self.check()
        self.make()
        with self.archive.open("ab") as f:f.write(b"substituted inner")
        self.provider["sha256"]=gate.sha256(self.archive)
        with self.assertRaises(ValueError):self.check()

    def test_exact_outer_members_and_sidecar(self):
        for kwargs in ({"extra":"other.zip"},{"extra":"../file"},{"duplicate":True},{"wrong_checksum":True}):
            with self.subTest(kwargs=kwargs):
                self.make();self.envelope(**kwargs)
                with self.assertRaises(ValueError):self.check()

    def test_job_run_attempt_upload_linkage(self):
        self.make()
        self.provider["apiJob"]["run_attempt"]=2
        with self.assertRaises(ValueError):self.check()
        self.provider["apiJob"]["run_attempt"]=1
        self.provider["apiArtifact"]["workflow_run"]["id"]=124
        with self.assertRaises(ValueError):self.check()
        self.provider["apiArtifact"]["workflow_run"]["id"]=123
        self.provider["apiJob"]["steps"][0]["conclusion"]="skipped"
        with self.assertRaises(ValueError):self.check()

    def test_process_log_proves_runtime_and_unique_device(self):
        for kwargs in ({"wrong_runtime":True},{"wrong_disposal":True},{"missing_destination":True}):
            with self.subTest(kwargs=kwargs):
                self.make(**kwargs)
                with self.assertRaises(ValueError):self.check()
        self.make()
        with zipfile.ZipFile(self.archive) as z:log=z.read("test.log").decode()
        prefix=log.split("Test Case")[0]
        for bad in (prefix+log,log.replace("Type: iPhone 17","Type: iPhone 16"),
                    log.replace("Test Case", "Running test-without-building with device 00000000-0000-0000-0000-000000000000\nTest Case",1),
                    log[:log.index("Test Case")]+log[log.index("INFO Deleting"):]+log[log.index("Test Case"):log.index("INFO Deleting")]):
            with self.assertRaises(ValueError):gate.observed_simulator(bad)

    def test_proxycore_artifact_requires_filter_on_native_command(self):
        self.fixture_lane="proxycore"; self.setUp()
        self.make()
        self.assertEqual(self.check()["scope"],"XCTest class ProxySettingsTests only")
        self.make(baseline_command=True)
        with self.assertRaises(ValueError):self.check()

    def test_share_core_both_class_lanes_cannot_substitute_whole_core_or_sibling(self):
        for lane,expected in (("sharecore-grouping","StandaloneSendGroupingTests"),
                              ("sharecore-batches","StandaloneSendBatchesTests")):
            self.fixture_lane=lane; self.setUp(); self.make()
            self.assertEqual(self.check()["target"],gate.native_target(self.selection))
            self.assertEqual(self.check()["scope"],"XCTest class "+expected+" only")
            self.make(baseline_command=True)
            with self.assertRaises(ValueError):self.check()
            self.make()
            self.provider["apiJob"]["name"]="Native "+("sharecore-batches" if lane=="sharecore-grouping" else "sharecore-grouping")
            with self.assertRaises(ValueError):self.check()

    def test_share_whole_targets_report_complete_selected_target(self):
        for lane in ("shareitems","sharescreen"):
            self.fixture_lane=lane; self.setUp(); self.make()
            self.assertEqual(self.check()["scope"],"complete selected target")

if __name__=="__main__":unittest.main()

"""Synthetic verifier controls, not Apple execution evidence."""
import contextlib
import copy
import hashlib
import io
import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import warnings
import zipfile
import sys

ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/"build-system/qa"))
import round_native_evidence as e
import run_round_native as runner

TARGET=e.dual("DualRoundVideoFile")
METHOD="DemoTests/testFixtureOnly"
COMMIT="a"*40
BUILD="fixture-only"
USER_ROOT=Path("/private/var/tmp/_bazel_fixture")
def fixture_log(methods, module=True):
    lines=["Test Suite 'All tests' started at 00:00"]
    for name in sorted(methods):
        owner, method=name.split("/")
        identity="-[" + ("FixtureModule." if module else "") + owner+" "+method+"]"
        lines += [f"Test Case '{identity}' started.", f"Test Case '{identity}' passed (0.001 seconds)."]
    lines += ["Test Suite 'All tests' passed.", f"Executed {len(methods)} tests, with 0 failures (0 unexpected) in 0.01 seconds"]
    return "\n".join(lines)+"\n"

def bep(target=TARGET):
    ident={"label":target,"configuration":{"id":"fixture-config"}}
    return [
        {"id":{"started":{}},"started":{"buildToolVersion":"9.2.0","command":"test"}},
        {"id":{"testResult":{**ident,"run":1,"attempt":1}},"testResult":{
            "status":"PASSED","testActionOutput":[{"name":"test.log","uri":"file://"+str(USER_ROOT)+"/execroot/play/bazel-out/config/testlogs/"+target.removeprefix("//").replace(":","/")+"/test.log"}]}},
        {"id":{"testSummary":ident},"testSummary":{"overallStatus":"PASSED","totalRunCount":1}},
        {"id":{"buildFinished":{}},"finished":{"exitCode":{"name":"SUCCESS"}},"lastMessage":True},
    ]
def jsonl(rows):
    return "\n".join(json.dumps(row) for row in rows)+"\n"
def digest(data):
    return hashlib.sha256(data.encode()).hexdigest()

class InventoryTests(unittest.TestCase):
    def test_exact_606_methods_and_current_declared_runner_targets(self):
        got=e.inventory()
        self.assertEqual(sum(map(len,got.values())),606)
        expected={"mac":141,"playback":128,"camera":289,"media":26,"core":22}
        self.assertEqual({k:sum(len(got[(k,r)]) for r,_,_ in e.LANES[k]) for k in e.LANES},expected)
        self.assertEqual(len(e.EXISTING),9)
        self.assertEqual(len({t for lane in e.LANES.values() for _,t,_ in lane}),12)
        flags=e.source_contract()
        self.assertEqual(flags["protocolLayer"],236)
        self.assertFalse(flags["rawAtlasDeliveryVerified"])
        self.assertFalse(flags["composedExportHasNativeProof"])
        self.assertFalse(flags["galleryNativeExportVerified"])
        self.assertEqual(flags["videoOnlySchemaSha256"],e.VIDEO_ONLY_SCHEMA_SHA)

    def test_wrong_codec_is_never_allowed_in_native_video_lane(self):
        actual=e.sha256
        def altered(path):
            if Path(path).name=="swift_scheme.tl":
                return "5835fed62f2c2f92d71db507e3264abbc8202f8dca2f1317a8dab99ab83d613c"
            return actual(path)
        with patch.object(e,"sha256",side_effect=altered):
            with self.assertRaisesRegex(ValueError,"never the incompatible offline Layer 240 schema"):
                e.source_contract()

    def test_no_ship_gate_or_physical_claim_in_source_inventory(self):
        out=io.StringIO()
        with patch.object(sys,"argv",["check","inventory"]),contextlib.redirect_stdout(out):
            self.assertEqual(e.main(),0)
        self.assertEqual(json.loads(out.getvalue())["status"],"SOURCE_INVENTORY_ONLY")
        self.assertFalse(json.loads(out.getvalue())["nativeExecuted"])

    def test_new_workflows_only_and_no_existing_removal(self):
        raw=(ROOT/"codemagic.yaml").read_text()
        for lane in e.LANES:
            self.assertEqual(raw.count("  bananagram-round-native-"+lane+":"),1)
            self.assertIn("run_round_native.py --lane "+lane,raw)
        for workflow in e.EXISTING.values():
            self.assertIn("  "+workflow+":",raw)
        new=raw.split("  # Additive native XCTest evidence.",1)[1]
        self.assertNotIn("triggering:",new);self.assertNotIn("publishing:",new)

    def test_exact_runner_command_no_apple_version_override_or_test_filter_override(self):
        root=Path("/tmp/checkout")
        command=e.expected_command(root,USER_ROOT,Path("/tmp/cache"),Path("/tmp/events"),TARGET,None)
        self.assertIn("--target="+TARGET,command)
        self.assertNotIn("--overrideXcodeVersion",command)
        self.assertNotIn("--overrideBazelVersion",command)
        self.assertNotIn("--testFilter=", " ".join(command))
        self.assertIn("--cache_test_results=no"," ".join(command))
        self.assertIn("--codesigningInformationPath=build-system/fake-codesigning",command)
        self.assertNotIn("--disableProvisioningProfiles",command)
        self.assertIn("--local_test_jobs=1"," ".join(command))
        self.assertIn("--flaky_test_attempts=1"," ".join(command))
        self.assertIn("--test_sharding_strategy=disabled"," ".join(command))

class XCTestProofTests(unittest.TestCase):
    def test_objc_and_swift_method_spellings(self):
        self.assertEqual(e.verify_xctest(fixture_log({METHOD}),{METHOD},None),[METHOD])
        log="Test Case 'FixtureModule.DemoTests.testFixtureOnly' started.\nTest Case 'FixtureModule.DemoTests.testFixtureOnly' passed (0.01 seconds).\nExecuted 1 test, with 0 failures (0 unexpected)"
        self.assertEqual(e.verify_xctest(log,{METHOD},"DemoTests"),[METHOD])

    def test_reject_missing_filtered_failed_skipped_retried_and_spoofed_summaries(self):
        base=fixture_log({METHOD})
        fixtures=[
            "Executed 1 test, with 0 failures",
            base.replace("started.",""),
            base.replace("passed (0.001","failed (0.001"),
            base.replace("passed (0.001","skipped (0.001"),
            base+base,
            base.replace("Executed 1","Executed 2"),
            base.replace("with 0 failures","with 1 failure"),
            base.replace("with 0 failures","with 1 test skipped and 0 failures"),
            base.replace("testFixtureOnly","testWrongMethod"),
            "\n".join(base.splitlines()[:-1]),
        ]
        for i,text in enumerate(fixtures):
            with self.subTest(i=i), self.assertRaises(ValueError):
                e.verify_xctest(text,{METHOD},None)
        with self.assertRaises(ValueError):
            e.verify_xctest(base,{METHOD},"WrongClass")
        with self.assertRaises(ValueError):
            e.verify_xctest(base,{METHOD,"DemoTests/testExtra"},None)

class BazelProofTests(unittest.TestCase):
    def test_requires_complete_non_cached_pinned_single_run(self):
        self.assertTrue(e.verify_bep(jsonl(bep()),TARGET).startswith("file://"))
        mutations=[
            (lambda b:b[0]["started"].update(buildToolVersion="8.0.0")),
            (lambda b:b[0]["started"].update(command="build")),
            (lambda b:b[1]["testResult"].update(cachedLocally=True)),
            (lambda b:b[1]["testResult"].update(executionInfo={"cachedRemotely":True})),
            (lambda b:b[2]["testSummary"].update(totalNumCached=1)),
            (lambda b:b[1]["testResult"].update(status="FAILED")),
            (lambda b:b[2]["testSummary"].update(overallStatus="FLAKY")),
            (lambda b:b[2]["testSummary"].update(totalRunCount=2)),
            (lambda b:b[1]["id"]["testResult"].update(label="//wrong:label")),
            (lambda b:b[1]["id"]["testResult"].update(configuration={"id":"wrong"})),
            (lambda b:b[1]["id"]["testResult"].update(attempt=2)),
            (lambda b:b[1]["testResult"].update(testActionOutput=[])),
            (lambda b:b[1]["testResult"]["testActionOutput"][0].update(uri="bytestream://mock")),
            (lambda b:b[-1].update(lastMessage=False)),
            (lambda b:b[-1]["finished"].update(exitCode={"name":"FAILURE","code":1})),
            (lambda b:b.insert(2,copy.deepcopy(b[1]))),
            (lambda b:b.pop()),
        ]
        for i,mutate in enumerate(mutations):
            rows=bep();mutate(rows)
            with self.subTest(i=i),self.assertRaises(ValueError):
                e.verify_bep(jsonl(rows),TARGET)

class ArchiveProofTests(unittest.TestCase):
    def artifact(self,tmp,mutate=None):
        # Construct synthetic control receipts to exercise verification only. No native command executes.
        lane="media"; plan=e.inventory(); p=Path(tmp)/"fixture.zip"
        entries={
            "provenance.json":json.dumps({"commit":COMMIT,"buildId":BUILD,"lane":lane,"workflow":"bananagram-round-native-"+lane,
                "inventorySha256":e.INVENTORY_SHA,"kind":"APPLE_XCTEST"}),
            "status.json":json.dumps({"stage":"complete","exitCode":0,"nativeExecuted":True}),
            "inventory.json":e.INVENTORY.read_text(),
            "source-contract.json":json.dumps(e.source_contract()),
            "environment.json":json.dumps({"platform":"Darwin","arch":"arm64","xcode":"Xcode 26.6\nFixture", "runtime":"26.5","deviceType":"iPhone 17"})
        }
        for run,target,test_filter in e.LANES[lane]:
            prefix="runs/"+run+"/";methods=plan[(lane,run)]
            log,events=fixture_log(methods),jsonl(bep(target))
            root,cache,ep=Path("/fixture"),Path("/fixture-cache"),Path("/fixture")/prefix/"events.jsonl"
            receipt={"target":target,"filter":test_filter,"exitCode":0,
                "checkout":str(root),"bazelUserRoot":str(USER_ROOT),"cache":str(cache),"events":str(ep),
                "command":e.expected_command(root,USER_ROOT,cache,ep,target,test_filter),"flags":list(e.FLAGS),
                "bazelSha256":e.BAZEL_SHA,"bepSha256":digest(events),"logSha256":digest(log),"actualMethods":sorted(methods)}
            entries.update({prefix+"test.log":log,prefix+"events.jsonl":events,prefix+"receipt.json":json.dumps(receipt)})
        if mutate: mutate(entries)
        with zipfile.ZipFile(p,"w") as z:
            for n,v in entries.items(): z.writestr(n,v)
        return p

    def test_fixture_archive_integrity_control_never_called_native_execution(self):
        with tempfile.TemporaryDirectory() as tmp,patch.object(e,"checkout_exact"):
            p=self.artifact(tmp)
            result=e.verify_native(p,e.sha256(p),COMMIT,BUILD,"media")
            self.assertEqual(result["required"],26)
            self.assertEqual(result["observed"],26)

    def test_invalid_archives_fail_even_with_updated_external_sha(self):
        changes=[
            lambda d:d.pop("runs/player/test.log"),
            lambda d:d.update({"status.json":json.dumps({"stage":"test:player","exitCode":1,"nativeExecuted":False})}),
            lambda d:d.update({"environment.json":json.dumps({"platform":"Linux","arch":"x86_64","xcode":"Xcode 26.6"})}),
            lambda d:d.update({"../escape":"synthetic"}),
            lambda d:d.update({"runs/player/test.log":d["runs/player/test.log"]+"tampered"}),
            lambda d:d.update({"inventory.json":"{}"}),
            lambda d:d.update({"source-contract.json":"{}"}),
        ]
        for i,mutate in enumerate(changes):
            with tempfile.TemporaryDirectory() as tmp,patch.object(e,"checkout_exact"),self.subTest(i=i):
                p=self.artifact(tmp,mutate)
                with self.assertRaises(ValueError):
                    e.verify_native(p,e.sha256(p),COMMIT,BUILD,"media")
        with tempfile.TemporaryDirectory() as tmp,patch.object(e,"checkout_exact"):
            p=self.artifact(tmp)
            with self.assertRaises(ValueError):
                e.verify_native(p,"0"*64,COMMIT,BUILD,"media")
            with warnings.catch_warnings():
                warnings.simplefilter("ignore")
                with zipfile.ZipFile(p,"a") as z:z.writestr("status.json","{}")
            with self.assertRaises(ValueError):
                e.verify_native(p,e.sha256(p),COMMIT,BUILD,"media")

class ExistingMatrixTests(unittest.TestCase):
    def sample(self):
        def row(workflow):
            return {"workflow":workflow,"status":"success","commit":COMMIT,"buildId":workflow,"archive":"fixture","sha256":"e"*64}
        return {"commit":COMMIT,
                "native":{lane:row("bananagram-round-native-"+lane) for lane in e.LANES},
                "existing":{lane:row(w) for lane,w in e.EXISTING.items()}}

    def test_original_strict_validators_are_required_and_no_release_claim(self):
        import subprocess
        plan=e.inventory()
        def mock_native(p,s,c,b,l):
            return {"required":sum(len(plan[(l,r)]) for r,_,_ in e.LANES[l])}
        with patch.object(e,"checkout_exact"),patch.object(e,"sha_or_fail"),patch.object(e,"verify_native",side_effect=mock_native),            patch.object(e.subprocess,"run",return_value=subprocess.CompletedProcess([],0,stdout="{}",stderr="")) as run:
            outcome=e.verify_matrix(self.sample())
        self.assertEqual(outcome["requiredNativeUnitMethods"],606)
        self.assertFalse(outcome["releaseApproved"])
        self.assertFalse(outcome["physicalDeviceAndLegacyWireVerified"])
        names=[Path(c.args[0][1]).name for c in run.call_args_list]
        self.assertEqual(set(names),{"signature_evidence.py","signature_unit_evidence.py","archive_containment_evidence.py",
            "gift_evidence.py","round_gallery_evidence.py","saved_profile_evidence.py"})
        self.assertEqual(len(names),6)
        signature=next(c.args[0] for c in run.call_args_list if "signature_evidence.py" in c.args[0][1])
        for phase in ("static","light","dark","signature"):
            self.assertIn("--"+phase,signature)

    def test_missing_or_mismatched_external_records_fail_before_validator(self):
        for mutation in (lambda b:b["existing"].pop("archive-containment"),
                         lambda b:b["native"].pop("camera"),
                         lambda b:b["existing"]["signature"].update(status="running"),
                         lambda b:b["existing"]["gift"].update(commit="b"*40),
                         lambda b:b["existing"]["gift"].update(buildId=b["existing"]["static"]["buildId"])):
            sample=self.sample(); mutation(sample)
            with patch.object(e,"checkout_exact"),patch.object(e,"sha_or_fail"),patch.object(e,"verify_native") as native:
                with self.assertRaises(ValueError):e.verify_matrix(sample)
                native.assert_not_called()

class RuntimeTests(unittest.TestCase):
    def test_linux_is_never_permitted_as_native_runtime(self):
        with patch.object(runner.platform,"system",return_value="Linux"),patch.object(runner.platform,"machine",return_value="arm64"):
            with self.assertRaises(ValueError):runner.preflight("mac")

class GitHubProviderTests(unittest.TestCase):
    def row(self, phase="media", native=True):
        repo="decoder-dev/Telegram-iOS"
        ref=e.GITHUB_REF
        name=e.GITHUB_NATIVE_WORKFLOW if native else e.GITHUB_EXISTING_WORKFLOW
        file=e.GITHUB_NATIVE_FILE if native else e.GITHUB_EXISTING_FILE
        return {"provider":"github","repository":repo,"repositoryPrivate":False,"ref":ref,"commit":COMMIT,
                "phase":phase,"workflow":name,"workflowRef":repo+"/"+file+"@"+ref,
                "runId":"123","attempt":"2","jobId":"321","jobName":("Native " if native else "Signature ")+phase,
                "artifactId":"654","artifactDigest":"sha256:"+"d"*64,"buildId":"github-123-2-"+phase,
                "runnerEnvironment":"github-hosted","runnerArchitecture":"ARM64","status":"success",
                "archive":"fixture.zip","sha256":"a"*64}

    def test_external_public_hosted_job_and_attempt_are_bound(self):
        row=self.row()
        r=e.expected_github_record(row,"media",native=True)
        self.assertEqual(r["buildId"],"github-123-2-media")
        self.assertFalse(r["repositoryPrivate"])
        for key,bad in (("repository","other-owner/other-repo"),("repositoryPrivate",True),("runnerEnvironment","self-hosted"),
                        ("runnerArchitecture","X64"),("status","running"),("attempt","3"),
                        ("workflowRef",row["workflowRef"].replace("main","banana-136-native-qa")),
                        ("ref","refs/heads/banana-136-native-qa"),("jobName","Native core"),("artifactDigest","wrong"),
                        ("buildId","fake-codemagic-id")):
            with self.subTest(key=key),self.assertRaises(ValueError):
                e.expected_github_record(row|{key:bad},"media",native=True)

    def test_actual_push_event_guard_rejects_private_paid_or_wrong_commit(self):
        with tempfile.TemporaryDirectory() as d:
            row=self.row()
            event=Path(d)/"event.json"
            env={"GITHUB_ACTIONS":"true","GITHUB_SERVER_URL":"https://github.com","RUNNER_ENVIRONMENT":"github-hosted",
                 "RUNNER_ARCH":"ARM64","RUNNER_OS":"macOS","GITHUB_JOB":"native","GITHUB_EVENT_NAME":"push",
                 "BANANA_NATIVE_RUNNER_LABEL":"macos-26","GITHUB_EVENT_PATH":str(event),"GITHUB_REPOSITORY":row["repository"],
                 "GITHUB_SHA":COMMIT,"GITHUB_REF":row["ref"],"GITHUB_RUN_ID":row["runId"],"GITHUB_RUN_ATTEMPT":row["attempt"],
                 "GITHUB_WORKFLOW_REF":row["workflowRef"]}
            valid={"repository":{"private":False,"full_name":row["repository"],"visibility":"public"},
                   "after":COMMIT,"ref":row["ref"]}
            event.write_text(json.dumps(valid))
            with patch.dict(runner.os.environ,env,clear=True),patch.object(runner,"capture",return_value=COMMIT):
                commit,bid,receipt=runner.provider_context("media","github")
                self.assertEqual((commit,bid),(COMMIT,row["buildId"]))
                self.assertEqual(receipt["provider"],"github")
                self.assertEqual(receipt["workflow"],e.GITHUB_NATIVE_WORKFLOW)
            for payload in (valid|{"after":"b"*40},valid|{"repository":valid["repository"]|{"private":True}},
                            valid|{"ref":"refs/heads/banana-136-native-qa"}):
                event.write_text(json.dumps(payload))
                with patch.dict(runner.os.environ,env,clear=True),patch.object(runner,"capture",return_value=COMMIT):
                    with self.assertRaises(ValueError):runner.provider_context("media","github")
            event.write_text(json.dumps(valid))
            for delta in ({"RUNNER_ENVIRONMENT":"self-hosted"},{"RUNNER_ARCH":"X64"},{"BANANA_NATIVE_RUNNER_LABEL":"macos-26-xlarge"},
                          {"GITHUB_WORKFLOW_REF":row["workflowRef"].replace("main","banana-136-native-qa")}):
                with patch.dict(runner.os.environ,env|delta,clear=True),patch.object(runner,"capture",return_value=COMMIT):
                    with self.assertRaises(ValueError):runner.provider_context("media","github")

    def test_synthetic_github_archive_cannot_masquerade_as_codemagic(self):
        with tempfile.TemporaryDirectory() as d,patch.object(e,"checkout_exact"):
            row=self.row()
            receipt=e.expected_github_record(row,"media",native=True)
            def mutate(entries):
                entries["provenance.json"]=json.dumps(e.native_provenance(COMMIT,row["buildId"],"media",receipt))
                env=json.loads(entries["environment.json"])
                entries["environment.json"]=json.dumps(env|{"runnerOS":"macOS","runnerArchitecture":"ARM64",
                    "runnerEnvironment":"github-hosted","runnerLabel":"macos-26","repositoryPrivate":False})
            p=ArchiveProofTests().artifact(d,mutate)
            row.update(archive=str(p),sha256=e.sha256(p))
            self.assertEqual(e.verify_native(p,row["sha256"],COMMIT,row["buildId"],"media",github_record=row)["required"],26)
            with self.assertRaises(ValueError):
                e.verify_native(p,row["sha256"],COMMIT,row["buildId"],"media")
            with self.assertRaises(ValueError):
                e.verify_native(p,row["sha256"],COMMIT,row["buildId"],"media",github_record=row|{"attempt":"4"})

    def test_original_phase_receipt_checked_without_replacing_legacy_validator(self):
        row=self.row("static",native=False)
        expected=e.expected_github_record(row,"static",native=False)
        with tempfile.TemporaryDirectory() as d:
            path=Path(d)/"static.zip"
            with zipfile.ZipFile(path,"w") as z:
                z.writestr("qa-artifacts/commit.txt",COMMIT)
                z.writestr("qa-artifacts/provider-provenance.json",json.dumps(expected))
            e.verify_existing_github_receipt(path,expected)
            with self.assertRaises(ValueError):
                e.verify_existing_github_receipt(path,expected|{"attempt":"3"})
    def test_workflow_only_public_branch_standard_runner_pin_and_bounded(self):
        raw=(ROOT/".github/workflows/banana136-native-arm64.yml").read_text()
        self.assertIn("branches: [main]",raw)
        self.assertIn("github.event.repository.private == false",raw)
        self.assertIn("github.event.repository.visibility == 'public'",raw)
        self.assertIn("runs-on: macos-26",raw)
        self.assertIn("fail-fast: false",raw);self.assertIn("max-parallel: 3",raw)
        self.assertIn("timeout-minutes: 320",raw)
        self.assertEqual(runner.GITHUB_BUDGET,300*60);self.assertEqual(runner.BUDGET,105*60)
        self.assertIn("persist-credentials: false",raw)
        self.assertIn("actions/checkout@3d3c42e5aac5ba805825da76410c181273ba90b1",raw)
        self.assertIn("actions/upload-artifact@043fb46d1a93c77aae656e7c1c64a875d1fc6a0a",raw)
        self.assertNotIn("secrets.",raw);self.assertNotRegex(raw,r"(?m)^\s*[\w-]+:\s*write\s*$")
        self.assertNotIn("macos-26-xlarge",raw);self.assertNotIn("cancel-in-progress: true",raw)

if __name__=="__main__":
    unittest.main()

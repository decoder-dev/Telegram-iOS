import json
from pathlib import Path
import tempfile
import unittest
from unittest.mock import patch
import sys
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'build-system/qa'))
import full_quality_unit_receipts as gate

TARGET = "//submodules/TelegramPresentationData:LiquidThemeTests"
M = "ActualTests/testOne"
N = "ActualTests/testTwo"
MANIFEST = {TARGET: {"method_count": 2, "files": [{"methods": [M,N]}]}}

class TestReceipts(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.addCleanup(self.directory.cleanup)
        self.d = Path(self.directory.name)
        self.bep = self.d / "bep.json"
        self.log = self.d / "test.log"

    def write(self, methods=(M,N), cache=False, target=TARGET, skipped=False, wrong_log=False):
        records = []
        for x in methods:
            cls, method = x.split("/")
            records += [f"Test Case '-[{cls} {method}]' started.",
                        f"Test Case '-[{cls} {method}]' {'skipped' if skipped else 'passed'}."]
        self.log.write_text("\n".join(records+[f"Executed {len(methods)} tests, with 0 failures."])+"\n")
        ident = {"label": target, "configuration": {"id":"fixture"}}
        e = [{"started":{"command":"test","buildToolVersion":"9.2.0"}},
             {"id":{"testResult":{**ident,"run":1,"attempt":1,"shard":0}},
              "testResult":{"status":"PASSED","cachedLocally":cache,
                            "testActionOutput":[{"name":"test.log","uri":(self.d/"wrong.log").as_uri() if wrong_log else self.log.as_uri()}]}},
             {"id":{"testSummary":ident},"testSummary":{"overallStatus":"PASSED","totalRunCount":1}},
             {"finished":{"exitCode":{"name":"SUCCESS","code":0}},"lastMessage":True}]
        self.bep.write_text("\n".join(json.dumps(x) for x in e))

    def test_two_exact(self):
        self.write()
        r=gate.verify_receipts(MANIFEST,TARGET,self.bep,self.log)
        self.assertEqual(r["method_count"],2)
        self.assertEqual(r["provider_commit_and_device_provenance"],"NOT_CHECKED_BY_THIS_TOOL")

    def test_all_negative_controls(self):
        for args in (dict(methods=(M,)),dict(methods=(M,N,"ActualTests/testOther")),
                     dict(methods=(M,N,N)),dict(cache=True),dict(target="//wrong:Tests"),
                     dict(skipped=True),dict(wrong_log=True)):
            with self.subTest(args=args):
                self.write(**args)
                with self.assertRaises(ValueError):
                    gate.verify_receipts(MANIFEST,TARGET,self.bep,self.log)

    def test_methods_multiclass(self):
        s="final class A: XCTestCase {\n    func testAlpha() {}\n}\nclass B: XCTestCase {\n    func testBeta() {}\n}"
        self.assertEqual(gate.test_methods(s),["A/testAlpha","B/testBeta"])
        with self.assertRaises(ValueError): gate.test_methods("func testNoOwner() {}")
        with self.assertRaises(ValueError): gate.test_methods(s + "\n    func testAfterClosedOwner() {}")
        with self.assertRaises(ValueError): gate.test_methods("class A: XCTestCase {\n class B: XCTestCase {\n    func testNested() {}\n}\n}")
        with self.assertRaises(ValueError): gate.test_methods("class A: XCTestCase {\n    public func testUnsupportedShape() {}\n}")

    def test_order_and_end_of_bep(self):
        self.write()
        lines = self.log.read_text().splitlines()
        self.log.write_text("\n".join([lines[1],lines[0],*lines[2:]])+"\n")
        with self.assertRaises(ValueError): gate.verify_receipts(MANIFEST,TARGET,self.bep,self.log)
        self.write()
        with self.bep.open("a") as f: f.write(json.dumps({"progress":{}})+"\n")
        with self.assertRaises(ValueError): gate.verify_receipts(MANIFEST,TARGET,self.bep,self.log)

    def test_explicit_and_glob_source_link_and_drift(self):
        base = self.d / "submodules" / "TelegramPresentationData"
        tests = base / "Tests"
        tests.mkdir(parents=True)
        source = tests / "Actual.swift"
        source.write_text("class ActualTests: XCTestCase {\n    func testOne() {}\n}")
        build = base / "BUILD"
        lib = "LiquidThemeTestsLib"
        def declaration(src, dep=lib):
            return f'swift_library(\n    name = "{lib}",\n    testonly = True,\n    srcs = {src},\n)\nios_unit_test(\n    name = "LiquidThemeTests",\n    deps = [":{dep}"],\n)\n'
        with patch.dict(gate.TARGETS,{TARGET:("TelegramPresentationData",lib)},clear=True):
            build.write_text(declaration('["Tests/Actual.swift"]'))
            frozen = gate.source_inventory(self.d)
            self.assertEqual(frozen[TARGET]["method_count"],1)
            source.write_text(source.read_text()+"\n// drift\n")
            self.assertNotEqual(gate.source_inventory(self.d),frozen)
            build.write_text(declaration('glob(["Tests/**/*.swift"])'))
            self.assertEqual(gate.source_inventory(self.d)[TARGET]["method_count"],1)
            for invalid in (declaration('["Tests/Actual.swift"] + ["Tests/Other.swift"]'),
                            declaration('glob(["Tests/**/*.swift"], exclude=["Tests/Actual.swift"])'),
                            declaration('["Tests/Actual.swift"]',"WrongLib")):
                build.write_text(invalid)
                with self.assertRaises(ValueError): gate.source_inventory(self.d)

    def test_core_class_filter_is_additive_not_whole_core(self):
        from run_full_quality_unit import LANES
        import round_native_evidence as original
        self.assertEqual(LANES["proxycore"],gate.PROXY_CORE)
        self.assertEqual(gate.CLASS_FILTERS,{gate.PROXY_CORE:"ProxySettingsTests"})
        self.assertEqual([f for _,t,f in original.LANES["core"] if t==gate.PROXY_CORE],
                         ["VideoDisplayMetadataTests","VideoRawExportPolicyTests"])
        base=self.d/"submodules/TelegramCore";tests=base/"Tests";tests.mkdir(parents=True)
        build=base/"BUILD"
        fixture='''swift_library(
    name = "TelegramCoreTestsLib",
    testonly = True,
    srcs = glob([
        "Tests/**/*.swift",
    ]) + ["//submodules/TelegramCore/SyncCore:SyncModelBindingsSwift"],
)
ios_test_runner(
    name = "TelegramCoreTestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)
ios_unit_test(
    name = "TelegramCoreTests",
    runner = ":TelegramCoreTestRunner",
    deps = [":TelegramCoreTestsLib"],
)
'''
        (tests/"Unrelated.swift").write_text("class UnrelatedTests: XCTestCase {\n    func testNoClaim() {}\n}")
        proxy=tests/"ProxySettingsTests.swift"
        proxy.write_text("final class ProxySettingsTests: XCTestCase {\n    func testPolicy() {}\n}")
        subset={gate.PROXY_CORE:gate.TARGETS[gate.PROXY_CORE]}
        with patch.dict(gate.TARGETS,subset,clear=True):
            build.write_text(fixture)
            manifest=gate.source_inventory(self.d)
            entry=manifest[gate.PROXY_CORE]
            self.assertEqual(entry["selection"],{"kind":"xctest-class","name":"ProxySettingsTests"})
            self.assertEqual(entry["method_count"],1)
            self.assertEqual(entry["files"][0]["methods"],["ProxySettingsTests/testPolicy"])
            self.write(methods=("ProxySettingsTests/testPolicy",),target=gate.PROXY_CORE)
            self.assertEqual(gate.verify_receipts(manifest,gate.PROXY_CORE,self.bep,self.log)["selectedClass"],"ProxySettingsTests")
            self.write(methods=("ProxySettingsTests/testPolicy","UnrelatedTests/testNoClaim"),target=gate.PROXY_CORE)
            with self.assertRaises(ValueError):gate.verify_receipts(manifest,gate.PROXY_CORE,self.bep,self.log)
            for bad in (fixture.replace("iPhone 17","iPhone 16"),fixture.replace("26.5","26.4"),
                        fixture.replace("SyncModelBindingsSwift","WrongBindings"),fixture.replace('runner = ":TelegramCoreTestRunner"','runner = ":Other"')):
                build.write_text(bad)
                with self.assertRaises(ValueError):gate.source_inventory(self.d)

if __name__ == "__main__": unittest.main()

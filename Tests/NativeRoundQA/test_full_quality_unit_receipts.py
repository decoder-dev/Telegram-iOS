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
        self.assertEqual(gate.CLASS_FILTERS[gate.PROXY_CORE],"ProxySettingsTests")
        self.assertEqual(set(gate.CLASS_FILTERS), {gate.PROXY_CORE, gate.SHARE_GROUPING_CORE, gate.SHARE_BATCHES_CORE})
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

    def test_share_whole_targets_follow_actual_nonrecursive_and_recursive_globs(self):
        specs = ((gate.SHARE_ITEMS, "ShareItemsTestsLib", "ShareItemsTestRunner", "Tests/**/*.swift", 2),
                 (gate.SHARE_SCREEN, "ShareScreenTestsLib", "ShareScreenTestRunner", "Tests/*.swift", 1))
        with patch.dict(gate.TARGETS, {key:gate.TARGETS[key] for key, *_ in specs},clear=True):
            for key,lib,runner,pattern,count in specs:
                base=self.d/key.removeprefix("//").split(":")[0]
                tests=base/"Tests"; (tests/"Nested").mkdir(parents=True)
                (tests/"Root.swift").write_text("class RootTests: XCTestCase {\n    func testRoot() {}\n}\n")
                (tests/"Nested/Case.swift").write_text("class NestedTests: XCTestCase {\n    func testNested() {}\n}\n")
                rule=key.split(":")[1]
                (base/"BUILD").write_text(f'''swift_library(
    name = "{lib}",
    testonly = True,
    srcs = glob(["{pattern}"]),
)
ios_test_runner(
    name = "{runner}",
    device_type = "iPhone 17",
    os_version = "26.5",
)
ios_unit_test(
    name = "{rule}",
    runner = ":{runner}",
    deps = [":{lib}"],
)
''')
            manifest=gate.source_inventory(self.d)
            for key,lib,runner,pattern,count in specs:
                self.assertEqual(manifest[key]["method_count"],count)
            screen=self.d/gate.SHARE_SCREEN.removeprefix("//").split(":")[0]/"BUILD"
            correct=screen.read_text()
            for invalid in (correct.replace('Tests/*.swift','Tests/**/*.swift'),
                            correct.replace('device_type = "iPhone 17"','device_type = "iPhone 16"'),
                            correct.replace('os_version = "26.5"','os_version = "26.4"'),
                            correct.replace('runner = ":ShareScreenTestRunner"','runner = ":other"')):
                screen.write_text(invalid)
                with self.assertRaises(ValueError):gate.source_inventory(self.d)
            screen.write_text(correct)

    def test_three_added_whole_targets_pin_exact_runner_and_recursive_sources(self):
        for target, runner in gate.ADDITIONAL_RUNNERS.items():
            if target in (gate.AUDIO, gate.ITEM_LIST_LAYOUT, gate.DISPLAY_PRIVACY):  # checked separately with actual source rules
                continue
            with self.subTest(target=target), patch.dict(gate.TARGETS, {target: gate.TARGETS[target]}, clear=True):
                base = self.d / target.removeprefix("//").split(":")[0]
                (base / "Tests/Nested").mkdir(parents=True)
                (base / "Tests/Root.swift").write_text("class RootTests: XCTestCase {\n    func testRoot() {}\n}\n")
                (base / "Tests/Nested/Leaf.swift").write_text("class LeafTests: XCTestCase {\n    func testLeaf() {}\n}\n")
                rule, library = target.split(":")[1], gate.TARGETS[target][1]
                declaration = f'''swift_library(
    name = "{library}",
    testonly = True,
    srcs = glob(["Tests/**/*.swift"]),
)
ios_test_runner(
    name = "{runner}",
    device_type = "iPhone 17",
    os_version = "26.5",
)
ios_unit_test(
    name = "{rule}",
    runner = ":{runner}",
    deps = [":{library}"],
)
'''
                build = base / "BUILD"
                build.write_text(declaration)
                actual = gate.source_inventory(self.d)[target]
                self.assertEqual(actual["method_count"], 2)
                self.assertEqual({m for f in actual["files"] for m in f["methods"]}, {"RootTests/testRoot", "LeafTests/testLeaf"})
                for wrong in (
                    declaration.replace("26.5", "26.4"),
                    declaration.replace("iPhone 17", "iPhone 16"),
                    declaration.replace('runner = ":' + runner + '"', 'runner = ":Unpinned"'),
                    declaration.replace('"Tests/**/*.swift"', '"Tests/*.swift"'),
                ):
                    build.write_text(wrong)
                    with self.assertRaises(ValueError):
                        gate.source_inventory(self.d)

    def test_audio_native_inventory_excludes_only_separate_mac_policy_tests(self):
        target = gate.AUDIO
        base = self.d / "submodules/TelegramAudio"
        (base / "Tests/Policy").mkdir(parents=True)
        (base / "Tests/Native.swift").write_text("class AudioTests: XCTestCase {\n    func testNative() {}\n}\n")
        (base / "Tests/Policy/Host.swift").write_text("class MacPolicyTests: XCTestCase {\n    func testMacOnly() {}\n}\n")
        declaration = '''swift_library(
    name = "TelegramAudioTestsLib",
    testonly = True,
    srcs = glob(["Tests/**/*.swift"], exclude = ["Tests/Policy/**"]),
)
ios_test_runner(
    name = "TelegramAudioTestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)
ios_unit_test(
    name = "TelegramAudioTests",
    runner = ":TelegramAudioTestRunner",
    deps = [":TelegramAudioTestsLib"],
)
'''
        build = base / "BUILD"
        with patch.dict(gate.TARGETS, {target: gate.TARGETS[target]}, clear=True):
            build.write_text(declaration)
            actual = gate.source_inventory(self.d)[target]
            self.assertEqual(actual["method_count"], 1)
            self.assertEqual([m for f in actual["files"] for m in f["methods"]], ["AudioTests/testNative"])
            for wrong in (
                declaration.replace('Tests/Policy/**', 'Tests/Native.swift'),
                declaration.replace(', exclude = ["Tests/Policy/**"]', ''),
                declaration.replace("26.5", "26.4"),
            ):
                build.write_text(wrong)
                with self.assertRaises(ValueError):
                    gate.source_inventory(self.d)

    def test_item_list_native_target_follows_explicit_sources_and_pinned_runner(self):
        target = gate.ITEM_LIST_LAYOUT
        base = self.d / "submodules/ItemListUI"
        (base / "Tests").mkdir(parents=True)
        for file in ("SettingsRowLayout", "ButtonAccessibility", "InputRowLayout", "ChoiceRowLayout", "Other"):
            (base / f"Tests/{file}Tests.swift").write_text(f"class {file}Tests: XCTestCase {{\n    func testOne() {{}}\n}}\n")
        declaration = '''swift_library(
    name = "SettingsRowLayoutTestsLib",
    testonly = True,
    srcs = [
        "Tests/SettingsRowLayoutTests.swift",
        "Tests/ButtonAccessibilityTests.swift",
        "Tests/InputRowLayoutTests.swift",
        "Tests/ChoiceRowLayoutTests.swift",
    ],
)
ios_test_runner(
    name = "SettingsRowLayoutTestRunner",
    device_type = "iPhone 17",
    os_version = "26.5",
)
ios_unit_test(
    name = "SettingsRowLayoutTests",
    runner = ":SettingsRowLayoutTestRunner",
    deps = [":SettingsRowLayoutTestsLib"],
)
'''
        build = base / "BUILD"
        with patch.dict(gate.TARGETS, {target: gate.TARGETS[target]}, clear=True):
            build.write_text(declaration)
            actual = gate.source_inventory(self.d)[target]
            self.assertEqual(actual["method_count"], 4)
            self.assertNotIn("OtherTests/testOne", {m for f in actual["files"] for m in f["methods"]})
            build.write_text(declaration.replace("26.5", "26.4"))
            with self.assertRaises(ValueError):
                gate.source_inventory(self.d)
            build.write_text(declaration)
            (base / "Tests/SettingsRowLayoutTests.swift").unlink()
            with self.assertRaises(ValueError):
                gate.source_inventory(self.d)

    def test_display_privacy_requires_exact_app_host_and_fresh_runner(self):
        target = gate.DISPLAY_PRIVACY
        base = self.d / "submodules/Display"
        (base / "Tests").mkdir(parents=True)
        (base / "Tests/Accessibility.swift").write_text("class AccessibilityTests: XCTestCase {\n    func testProtectedRows() {}\n}\n")
        (base / "Tests/Other.swift").write_text("class OtherTests: XCTestCase {\n    func testNotSelected() {}\n}\n")
        declaration = (
            'swift_library(\n    name = "DisplayAccessibilityTestsLib",\n    testonly = True,\n'
            '    srcs = ["Tests/Accessibility.swift"],\n)\n'
            'ios_test_runner(\n    name = "DisplayPrivacyTestRunner",\n    device_type = "iPhone 17",\n    os_version = "26.5",\n)\n'
            'ios_unit_test(\n    name = "DisplayPrivacyTests",\n    runner = ":DisplayPrivacyTestRunner",\n'
            '    test_host = ":DisplayAccessibilityTestHost",\n    deps = [":DisplayAccessibilityTestsLib"],\n)\n'
        )
        with patch.dict(gate.TARGETS, {target: gate.TARGETS[target]}, clear=True):
            build = base / "BUILD"
            build.write_text(declaration)
            actual = gate.source_inventory(self.d)[target]
            self.assertEqual(actual["method_count"], 1)
            self.assertEqual(actual["files"][0]["methods"], ["AccessibilityTests/testProtectedRows"])
            for invalid in (
                declaration.replace('test_host = ":DisplayAccessibilityTestHost"', 'test_host = ":WrongHost"'),
                declaration.replace('    test_host = ":DisplayAccessibilityTestHost",\n', ''),
                declaration.replace('    test_host =', '    env = {"REUSE_GLOBAL_SIMULATOR": "1"},\n    test_host ='),
                declaration.replace('    device_type =', '    pre_action = ":Other",\n    device_type ='),
            ):
                build.write_text(invalid)
                with self.assertRaises(ValueError):
                    gate.source_inventory(self.d)

    def test_shared_core_file_two_exact_classes_and_inherited_case_guard(self):
        from run_full_quality_unit import LANES
        original_keys=("appearance","calls","voip","settings","composer","intents","proxycore")
        self.assertEqual(tuple(LANES)[:7],original_keys)
        self.assertEqual(tuple(LANES)[7:], (
            "shareitems", "sharescreen", "sharecore-grouping", "sharecore-batches",
            "component-accessibility", "glass-accessibility", "story-footer", "audio", "item-list-layout", "display-privacy",
        ))
        self.assertEqual(len(LANES),17)
        base=self.d/"submodules/TelegramCore";tests=base/"Tests";(tests/"StateSync").mkdir(parents=True)
        build=base/"BUILD"
        build.write_text('''swift_library(
    name = "TelegramCoreTestsLib",
    testonly = True,
    srcs = glob(["Tests/**/*.swift"]) + ["//submodules/TelegramCore/SyncCore:SyncModelBindingsSwift"],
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
''')
        state=tests/"StateSync/StateSyncTestCase.swift"
        state.write_text("class StateSyncTestCase: XCTestCase {\n    func setupFixture() {}\n}\n")
        for helper in ("HistoryFillReconciliationTests.swift","ResetCharacterizationTests.swift"):
            (state.parent/helper).write_text("extension StateSyncTestCase {\n    func makeFixture() {}\n}\nclass OtherFixtureTests: StateSyncTestCase {\n    func testUnrelated() {}\n}\n")
        shared=tests/"StandaloneSendGroupingTests.swift"
        fixture=("final class StandaloneSendBatchesTests: XCTestCase {\n"
                 +"".join(f"    func testBatch{i}() {{}}\n" for i in range(4))+"}\n"
                 +"final class StandaloneSendGroupingTests: StateSyncTestCase {\n"
                 +"".join(f"    func testGrouping{i}() {{}}\n" for i in range(3))+"}\n")
        shared.write_text(fixture)
        (tests/"Unrelated.swift").write_text("class UnrelatedTests: XCTestCase {\n    func testNoClaim() {}\n}")
        keys=(gate.SHARE_GROUPING_CORE,gate.SHARE_BATCHES_CORE)
        with patch.dict(gate.TARGETS,{k:gate.TARGETS[k] for k in keys},clear=True):
            manifest=gate.source_inventory(self.d)
            self.assertEqual([manifest[k]["method_count"] for k in keys],[3,4])
            self.assertEqual([gate.native_target(k) for k in keys],[gate.PROXY_CORE]*2)
            self.assertEqual(manifest[keys[0]]["files"][0]["sha256"],manifest[keys[1]]["files"][0]["sha256"])
            for key in keys:
                methods=tuple(m for f in manifest[key]["files"] for m in f["methods"])
                self.write(methods=methods,target=gate.PROXY_CORE)
                self.assertEqual(gate.verify_receipts(manifest,key,self.bep,self.log)["selectedClass"],gate.CLASS_FILTERS[key])
                other=key==keys[0] and keys[1] or keys[0]
                self.write(methods=methods+(manifest[other]["files"][0]["methods"][0],),target=gate.PROXY_CORE)
                with self.assertRaises(ValueError):gate.verify_receipts(manifest,key,self.bep,self.log)
                self.write(methods=methods[:-1],target=gate.PROXY_CORE)
                with self.assertRaises(ValueError):gate.verify_receipts(manifest,key,self.bep,self.log)
            helper=state.parent/"HistoryFillReconciliationTests.swift"
            original_helper=helper.read_text()
            helper.write_text(original_helper.replace("func makeFixture()","func testInheritedExtension()"))
            with self.assertRaises(ValueError):gate.source_inventory(self.d)
            helper.write_text(original_helper)
            shared.write_text(fixture.replace("StandaloneSendGroupingTests: StateSyncTestCase","StandaloneSendGroupingTests: XCTestCase"))
            with self.assertRaises(ValueError):gate.source_inventory(self.d)
            shared.write_text(fixture)
            state.write_text("class StateSyncTestCase: XCTestCase {\n    func testInherited() {}\n}\n")
            with self.assertRaises(ValueError):gate.source_inventory(self.d)
            state.write_text("class StateSyncTestCase: XCTestCase {\n    func setupFixture() {}\n}\n")
            (tests/"InjectedExtension.swift").write_text("extension StandaloneSendGroupingTests {\n    func testInjected() {}\n}")
            with self.assertRaises(ValueError):gate.source_inventory(self.d)

if __name__ == "__main__": unittest.main()

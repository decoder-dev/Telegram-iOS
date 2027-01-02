#!/usr/bin/env python3
"""Additive receipt verification for the appearance, call, settings and composer unit targets.

This is not the round-video verifier, a simulator runner, or a release gate on its
own. It freezes every declared source test for these targets, and checks a
native uncached Bazel result and the corresponding XCTest method receipts.
Provider/commit/run provenance and the independent device matrix must still be
verified by the release operator. Synthetic fixture logs are not native evidence.
"""
import argparse
import json
from pathlib import Path
import re
from round_native_evidence import CASE, ROOT, parse_identity, require, sha256, verify_bep, verify_xctest, json_text

PROXY_CORE = "//submodules/TelegramCore:TelegramCoreTests"
# Distinct inventory keys bind each selectable XCTest class while the actual
# Bazel label remains identical. Never use these qualified keys as a target.
SHARE_GROUPING_CORE = PROXY_CORE + "#StandaloneSendGroupingTests"
SHARE_BATCHES_CORE = PROXY_CORE + "#StandaloneSendBatchesTests"
SHARE_ITEMS = "//submodules/ShareItems:ShareItemsTests"
SHARE_SCREEN = "//submodules/TelegramUI/Components/ShareScreen:ShareScreenTests"
COMPONENT_FLOW = "//submodules/ComponentFlow:ComponentFlowTests"
GLASS_BACKGROUND = "//submodules/TelegramUI/Components/GlassBackgroundComponent:GlassBackgroundComponentTests"
STORY_FOOTER = "//submodules/TelegramUI/Components/Stories/StoryFooterPanelComponent:StoryFooterPanelComponentTests"
AUDIO = "//submodules/TelegramAudio:TelegramAudioTests"
ITEM_LIST_LAYOUT = "//submodules/ItemListUI:SettingsRowLayoutTests"
DISPLAY_PRIVACY = "//submodules/Display:DisplayPrivacyTests"
CLASS_FILTERS = {PROXY_CORE: "ProxySettingsTests",
                 SHARE_GROUPING_CORE:"StandaloneSendGroupingTests",
                 SHARE_BATCHES_CORE:"StandaloneSendBatchesTests"}
CORE_SELECTIONS = {PROXY_CORE, SHARE_GROUPING_CORE, SHARE_BATCHES_CORE}

def native_target(inventory_key):
    require(inventory_key in TARGETS, "unknown supplemental inventory key")
    return PROXY_CORE if inventory_key in CORE_SELECTIONS else inventory_key
TARGETS = {
    "//submodules/TelegramPresentationData:LiquidThemeTests": ("TelegramPresentationData", "LiquidThemeTestsLib"),
    "//submodules/TelegramCallsUI:TelegramCallsUITests": ("TelegramCallsUI", "TelegramCallsUITestsLib"),
    "//submodules/TelegramVoip:TelegramVoipTests": ("TelegramVoip", "TelegramVoipTestsLib"),
    "//submodules/SettingsUI:SettingsUITests": ("SettingsUI", "SettingsUITestsLib"),
    "//submodules/TelegramUI/Components/Chat/ChatTextInputPanelNode:ChatTextInputPanelNodeTests": ("TelegramUI/Components/Chat/ChatTextInputPanelNode", "ChatTextInputPanelNodeTestsLib"),
    "//Telegram:IntentsExtensionTests": ("Telegram", "IntentsExtensionTestsLib"),
    PROXY_CORE: ("TelegramCore", "TelegramCoreTestsLib"),
    SHARE_ITEMS: ("ShareItems", "ShareItemsTestsLib"),
    SHARE_SCREEN: ("TelegramUI/Components/ShareScreen", "ShareScreenTestsLib"),
    SHARE_GROUPING_CORE: ("TelegramCore", "TelegramCoreTestsLib"),
    SHARE_BATCHES_CORE: ("TelegramCore", "TelegramCoreTestsLib"),
    COMPONENT_FLOW: ("ComponentFlow", "ComponentFlowTestsLib"),
    GLASS_BACKGROUND: ("TelegramUI/Components/GlassBackgroundComponent", "GlassBackgroundComponentTestsLib"),
    STORY_FOOTER: ("TelegramUI/Components/Stories/StoryFooterPanelComponent", "StoryFooterPanelComponentTestsLib"),
    AUDIO: ("TelegramAudio", "TelegramAudioTestsLib"),
    ITEM_LIST_LAYOUT: ("ItemListUI", "SettingsRowLayoutTestsLib"),
    DISPLAY_PRIVACY: ("Display", "DisplayAccessibilityTestsLib"),
}
ADDITIONAL_RUNNERS = {
    COMPONENT_FLOW: "ComponentFlowTestRunner",
    GLASS_BACKGROUND: "GlassBackgroundComponentTestRunner",
    STORY_FOOTER: "StoryFooterPanelComponentTestRunner",
    AUDIO: "TelegramAudioTestRunner",
    ITEM_LIST_LAYOUT: "SettingsRowLayoutTestRunner",
    DISPLAY_PRIVACY: "DisplayPrivacyTestRunner",
}
# The pinned XCTest sources use top-level classes and four-space test methods.
# Fail closed on a different shape instead of assigning a method to a stale class.
CLASS = re.compile(r"^(?:(?:final|public|private|internal|open)\s+)*class\s+(\w+)\s*:\s*XCTestCase\s*\{\s*(?://.*)?$")
TEST = re.compile(r"^ {4}(?:override\s+)?func\s+(test\w+)\s*\(")
TEST_ANY = re.compile(r"\bfunc\s+(test\w+)\s*\(")
CLASS_ANY = re.compile(r"\bclass\s+\w+\s*:\s*XCTestCase\b")
CLOSE = re.compile(r"^}\s*(?://.*)?$")

def test_methods(source, *, allow_state_sync=False):
    # Restrict derived fixture recognition to the explicitly audited file.
    # Other whole-target sources retain the original strict XCTest grammar.
    class_pattern = CLASS
    class_any = CLASS_ANY
    if allow_state_sync:
        class_pattern = re.compile(CLASS.pattern.replace("XCTestCase", "(?:XCTestCase|StateSyncTestCase)"))
        class_any = re.compile(CLASS_ANY.pattern.replace("XCTestCase", "(?:XCTestCase|StateSyncTestCase)"))
    owner, methods, owners = None, [], set()
    for line in source.splitlines():
        c = class_pattern.match(line)
        if c:
            require(owner is None and c[1] not in owners, "unexpected or duplicate XCTestCase declaration")
            owner = c[1]
            owners.add(owner)
        elif class_any.search(line):
            raise ValueError("unrecognized XCTestCase declaration; audit source syntax")
        elif owner is not None and CLOSE.match(line):
            owner = None
        m = TEST.match(line)
        if m:
            require(owner is not None, "test without a recognized XCTestCase owner")
            methods.append(owner + "/" + m[1])
        elif TEST_ANY.search(line):
            raise ValueError("unrecognized XCTest method declaration; audit source syntax")
    require(owner is None, "unterminated XCTestCase declaration")
    require(len(set(methods)) == len(methods), "duplicate XCTest method")
    return methods

def source_inventory(root):
    result = {}
    core_send_sources_checked = False
    for target, (module, lib) in TARGETS.items():
        actual_target = native_target(target)
        base = root / actual_target.removeprefix("//").split(":")[0]
        source_dir = "SiriIntentsTests" if target == "//Telegram:IntentsExtensionTests" else "Tests"
        build = base / "BUILD"
        require(build.is_file() and not build.is_symlink() and build.resolve().is_relative_to(root.resolve()), "missing/unsafe BUILD")
        text = build.read_text()
        match = re.search(r'(?ms)^swift_library\(\s*name\s*=\s*"' + re.escape(lib) + r'"(.*?)^\)', text)
        require(match is not None and 'testonly = True' in match[1], "missing test library: " + target)
        body = match[1]
        if target in CORE_SELECTIONS:
            # This is a single XCTest class within TelegramCoreTests, NOT a
            # claim that hundreds of unrelated Core test source files ran.
            require(len(re.findall(r"(?m)^\s*srcs\s*=", body)) == 1 and
                    re.search(r'(?m)^\s*srcs\s*=\s*glob\(\s*\[\s*"Tests/\*\*/\*\.swift"\s*,?\s*\]\s*\)\s*'
                              r'\+\s*\[\s*"//submodules/TelegramCore/SyncCore:SyncModelBindingsSwift"\s*,?\s*\]\s*,\s*$', body),
                    "changed Core library glob/generated bindings; audit before repinning")
            if target == PROXY_CORE:
                files = [base/"Tests/ProxySettingsTests.swift"]
            else:
                # Include the exact base fixture and its two present helper
                # extensions. Their unrelated XCTest classes are compiled by
                # Core but are NOT claimed by either selected send lane.
                files = [base/"Tests/StandaloneSendGroupingTests.swift", base/"Tests/StateSync/StateSyncTestCase.swift",
                         base/"Tests/StateSync/HistoryFillReconciliationTests.swift", base/"Tests/StateSync/ResetCharacterizationTests.swift"]
                if not core_send_sources_checked:
                    # The two classes live in one exact source file and have
                    # no inherited or extension-declared test methods outside
                    # the explicit fixture. Reject a future extension or
                    # duplicate declaration instead of quietly omitting it
                    # from the whole-class source inventory. Unrelated Core
                    # classes remain unclaimed and aren't added to receipts.
                    watched = re.compile(r"\b(?:class|extension)\s+(?:StandaloneSendGroupingTests|StandaloneSendBatchesTests|StateSyncTestCase)\b")
                    for other in (base/"Tests").rglob("*.swift"):
                        require(other.is_file() and not other.is_symlink() and other.resolve().is_relative_to(base.resolve()),
                                "unsafe source in Core test glob")
                        if other not in files:
                            require(watched.search(other.read_text()) is None, "Core send class/base extended outside frozen sources")
                    core_send_sources_checked = True
        elif target == AUDIO:
            # The native audio library explicitly excludes the separate macOS
            # policy suite. Reject any other exclusion or glob instead of
            # silently claiming the host-only XCTest methods ran on iOS.
            require(len(re.findall(r"(?m)^\s*srcs\s*=", body)) == 1 and
                    re.search(r'(?m)^\s*srcs\s*=\s*glob\(\s*\[\s*"Tests/\*\*/\*\.swift"\s*,?\s*\]\s*,\s*'
                              r'exclude\s*=\s*\[\s*"Tests/Policy/\*\*"\s*,?\s*\]\s*\)\s*,\s*$', body),
                    "changed audio native/host boundary; audit before repinning")
            files = sorted(path for path in (base / "Tests").rglob("*.swift")
                           if not path.is_relative_to(base / "Tests/Policy"))
        else:
            require(len(re.findall(r"(?m)^\s*srcs\s*=", body)) == 1, "unexpected test srcs count")
            src = re.search(r'(?ms)^\s*srcs\s*=\s*(glob\(\s*)?\[(.*?)\]\s*(\))?\s*,\s*$', body)
            require(src is not None, "unexpected test srcs declaration")
            entries = re.findall(r'"([^"]+)"', src[2])
            require(re.fullmatch(r'\s*(?:"[^"]+"\s*,\s*)*(?:"[^"]+"\s*)?', src[2]) is not None and entries, "nonliteral/empty test srcs")
            if src[1]:
                expected_glob = source_dir + ("/*.swift" if target == SHARE_SCREEN else "/**/*.swift")
                require(entries == [expected_glob] and src[3] is not None, "unexpected test glob")
                files = sorted((base / source_dir).glob("*.swift") if target == SHARE_SCREEN else (base / source_dir).rglob("*.swift"))
            else:
                require(all(e.startswith(source_dir + "/") and e.endswith(".swift") and ".." not in Path(e).parts for e in entries)
                        and len(entries) == len(set(entries)), "invalid explicit test sources")
                files = sorted(base / e for e in entries)
        rule = actual_target.split(":")[1]
        native = re.search(r'(?ms)^ios_unit_test\(\s*name\s*=\s*"' + re.escape(rule) + r'"(.*?)^\)', text)
        require(native is not None, "missing exact native target")
        runner_name = ("TelegramCoreTestRunner" if target in CORE_SELECTIONS else
                       "ShareItemsTestRunner" if target == SHARE_ITEMS else
                       "ShareScreenTestRunner" if target == SHARE_SCREEN else ADDITIONAL_RUNNERS.get(target))
        if runner_name:
            require(re.search(r'(?m)^\s*runner\s*=\s*":'+re.escape(runner_name)+r'"\s*,\s*$', native[1]),
                    "unexpected selected test runner")
            runner = re.search(r'(?ms)^ios_test_runner\(\s*name\s*=\s*"'+re.escape(runner_name)+r'"(.*?)^\)', text)
            require(runner is not None and re.search(r'(?m)^\s*device_type\s*=\s*"iPhone 17"\s*,\s*$', runner[1]) and
                    re.search(r'(?m)^\s*os_version\s*=\s*"26\.5"\s*,\s*$', runner[1]), "selected runner pin changed")
        if target == DISPLAY_PRIVACY:
            # This suite needs UIKit's real app host, but the strict receipt
            # verifier also requires one fresh simulator's creation/disposal.
            # Do not silently substitute the interactive reused simulator.
            require(re.search(r'(?m)^\s*test_host\s*=\s*":DisplayAccessibilityTestHost"\s*,\s*$', native[1]) is not None
                    and re.search(r'(?m)^\s*env\s*=', native[1]) is None
                    and re.search(r'(?m)^\s*pre_action\s*=', runner[1]) is None,
                    "Display privacy suite must use the exact host and fresh simulator")
        deps = re.search(r'(?ms)^\s*deps\s*=\s*\[(.*?)\]\s*,\s*$', native[1])
        require(deps is not None and re.fullmatch(r'\s*":' + re.escape(lib) + r'"\s*,?\s*', deps[1]) is not None,
                "native target does not use the frozen exact test library")
        all_methods, records = [], []
        for path in files:
            require(path.is_file() and not path.is_symlink() and path.resolve().is_relative_to(base.resolve()), "missing/unsafe test source")
            contents = path.read_text()
            methods = test_methods(contents, allow_state_sync=target in (SHARE_GROUPING_CORE, SHARE_BATCHES_CORE))
            if target in (SHARE_GROUPING_CORE, SHARE_BATCHES_CORE):
                if path.name == "StateSyncTestCase.swift":
                    # XCTest discovers inherited methods too; any new test in
                    # this base class must be audited rather than hidden.
                    require(re.search(r"(?m)^class StateSyncTestCase: XCTestCase\s*\{\s*$", contents) is not None and not methods,
                            "changed StateSyncTestCase ancestry or inherited XCTest methods")
                elif path.name in ("HistoryFillReconciliationTests.swift","ResetCharacterizationTests.swift"):
                    # test_methods rejects any test- named method outside a
                    # recognized class, including the StateSync helper extension.
                    require(len(re.findall(r"(?m)^extension StateSyncTestCase\s*\{\s*$", contents)) == 1,
                            "changed inherited helper extension")
                    methods = []
                else:
                    require(re.search(r"(?m)^final class StandaloneSendGroupingTests: StateSyncTestCase\s*\{\s*$", contents) is not None and
                            re.search(r"(?m)^final class StandaloneSendBatchesTests: XCTestCase\s*\{\s*$", contents) is not None and
                            {m.split("/")[0] for m in methods} == {"StandaloneSendGroupingTests","StandaloneSendBatchesTests"},
                            "changed Core send-class declarations")
                    methods = [m for m in methods if m.startswith(CLASS_FILTERS[target]+"/")]
            elif target in CLASS_FILTERS:
                require(methods and all(m.startswith(CLASS_FILTERS[target]+"/") for m in methods),
                        "wrong XCTest class in scoped Core file")
            records.append({"path": path.relative_to(root).as_posix(), "sha256": sha256(path), "methods": methods})
            all_methods += methods
        require(all_methods and len(all_methods) == len(set(all_methods)), "empty or duplicate target methods")
        result[target] = {"build_sha256": sha256(build), "files": records, "method_count": len(all_methods)}
        if target in CLASS_FILTERS:
            result[target]["selection"] = {"kind":"xctest-class","name":CLASS_FILTERS[target]}
    return result

# Simulator lifecycle in the original uncached test.log, not simctl availability.
# The pinned rules_apple ios_test_runner template runs xctestrunner in verbose
# simulator_test mode. Its CreateNewSimulator, RunTest and finally Delete use
# the same UUID even for hostless logic tests (which have no xcodebuild line).
# A different runner format must be independently assessed; never infer PASS.
def observed_simulator(log):
    uuid = r"[0-9A-Fa-f]{8}(?:-[0-9A-Fa-f]{4}){3}-[0-9A-Fa-f]{12}"
    def one(pattern, detail):
        found = list(re.finditer(pattern, log, re.M))
        require(len(found) == 1, "missing/repeated actual " + detail)
        return found[0]
    created = one(r"Creating a new simulator:\s*$", "simulator request")
    spec = one(r"^Name: [^\r\n]+\r?\nOS: iOS 26\.5\r?\nType: iPhone 17\r?$", "pinned simulator OS and type")
    ready = one(r"Created new simulator (" + uuid + r")\.\r?$", "simulator creation")
    deleted = one(r"(?:Deleting simulator (" + uuid + r") asynchronously|Deleted simulator (" + uuid + r"))\.\r?$",
                  "simulator disposal")
    cases = list(CASE.finditer(log))
    same = ready[1].upper()
    require(cases and created.start() < spec.start() < ready.start() < cases[0].start() and
            cases[-1].end() < deleted.start() and (deleted[1] or deleted[2]).upper() == same,
            "test execution is not enclosed by the same pinned simulator lifecycle")
    # Hostless logic tests can use simctl spawn instead of xcodebuild. When a
    # dispatch ID is logged, require that it names THIS simulator, only once.
    dispatches = list(re.finditer(r"Running test-without-building with device ([^\s]+)\r?$", log, re.M))
    require(len(dispatches) <= 1 and all(m[1].upper() == same and ready.start() < m.start() < cases[0].start()
                                          for m in dispatches), "unexpected XCTest destination")
    return {"runtime":"26.5","deviceType":"iPhone 17","udid":same}

def verify_receipts(manifest, target, bep, log):
    require(target in manifest and target in TARGETS, "unrecognized target")
    methods = [m for f in manifest[target]["files"] for m in f["methods"]]
    expected = set(methods)
    require(len(methods) == len(expected) == manifest[target]["method_count"], "incorrect or duplicate manifest methods")
    bep_text, log_text = bep.read_text(), log.read_text()
    verify_bep(bep_text, native_target(target), output=log)
    events = [json_text(line) for line in bep_text.splitlines() if line.strip()]
    require(events[-1].get("lastMessage") is True and sum(e.get("lastMessage") is True for e in events) == 1,
            "BEP must end in its sole lastMessage event")
    # The shared verifier checks per-method counts; additionally require each start
    # to precede its pass, rather than accepting a reordered receipt stream.
    started, passed = set(), set()
    for case in CASE.finditer(log_text):
        method, status = parse_identity(case[1]), case[2].lower()
        if status == "started":
            require(method not in started, "repeated XCTest start")
            started.add(method)
        elif status == "passed":
            require(method in started and method not in passed, "XCTest pass without preceding unique start")
            passed.add(method)
    actual = verify_xctest(log_text, expected, CLASS_FILTERS.get(target))
    require(set(actual) == expected, "unexpected native methods outside exact inventory; audit declarations")
    return {"target": native_target(target), "selectedClass": CLASS_FILTERS.get(target), "method_count": len(actual), "bep_sha256": sha256(bep), "log_sha256": sha256(log),
            "receipt_check": "PASS", "provider_commit_and_device_provenance": "NOT_CHECKED_BY_THIS_TOOL"}

def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--manifest", type=Path, required=True)
    p.add_argument("--freeze", action="store_true", help="explicitly create a new source-only inventory; never silently overwrite")
    p.add_argument("--target", choices=TARGETS)
    p.add_argument("--bep", type=Path)
    p.add_argument("--log", type=Path)
    args = p.parse_args()
    current = source_inventory(ROOT)
    if args.freeze:
        require(args.target is None and args.bep is None and args.log is None, "freeze is source-only")
        with args.manifest.open("x", encoding="utf-8") as f:
            json.dump(current, f, indent=2)
            f.write("\n")
        print(json.dumps({k: v["method_count"] for k, v in current.items()}, indent=2))
        return
    saved = json_text(args.manifest.read_text())
    require(saved == current, "source or target declaration differs from independently frozen inventory")
    if args.target is None:
        require(args.bep is None and args.log is None, "receipt paths require an exact target")
        print(json.dumps({"source_inventory": "MATCH", "native_results": "NOT_RUN",
                          "targets": {k: v["method_count"] for k, v in current.items()}}, indent=2))
        return
    require(args.bep is not None and args.log is not None, "exact native BEP and original log required")
    print(json.dumps(verify_receipts(saved, args.target, args.bep, args.log), indent=2))

if __name__ == "__main__":
    main()

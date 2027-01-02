"""Actual Make.py argparse contract checks; never import build hooks or invoke Bazel."""
import argparse
import ast
import contextlib
import io
from pathlib import Path
import re
import shlex
import sys
import unittest

ROOT=Path(__file__).resolve().parents[2]
sys.path.insert(0,str(ROOT/"build-system/qa"))
import round_native_evidence as e

def make_test_parser():
    """Execute only the actual parser declarations through the end of the test subcommand."""
    source=ROOT/"build-system/Make/Make.py"
    tree=ast.parse(source.read_text(),filename=str(source))
    wanted={"add_codesigning_common_arguments","add_project_and_build_common_arguments"}
    funcs=[n for n in tree.body if isinstance(n,ast.FunctionDef) and n.name in wanted]
    if {n.name for n in funcs}!=wanted:
        raise AssertionError("Make parser helpers changed; update CLI audit")
    suites=[n for n in tree.body if isinstance(n,ast.Assign) and any(isinstance(t,ast.Name) and t.id=="TEST_SUITES" for t in n.targets)]
    if len(suites)!=1:
        raise AssertionError("Make test suite declaration changed")
    main=next(n for n in tree.body if isinstance(n,ast.If) and ast.unparse(n.test)=="__name__ == '__main__'")
    declarations=[]
    # Stop before subsequent subparsers and every build hook / parse_args / invocation.
    for n in main.body:
        if isinstance(n,ast.Assign) and any(isinstance(t,ast.Name) and t.id=="generateProjectParser" for t in n.targets):
            break
        declarations.append(n)
    else:
        raise AssertionError("Make test parser boundary changed")
    namespace={"argparse":argparse}
    exec(compile(ast.Module(body=suites+funcs+declarations,type_ignores=[]),str(source),"exec"),namespace)
    return namespace["parser"]

class MakeNativeCLIContractTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.parser=make_test_parser()

    def assert_fixture_only(self,argv):
        parsed=self.parser.parse_args(argv)
        self.assertEqual(parsed.commandName,"test")
        self.assertEqual(parsed.configurationPath,"build-system/sideload-configuration.json")
        self.assertEqual(parsed.codesigningInformationPath,"build-system/fake-codesigning")
        self.assertIsNone(parsed.gitCodesigningRepository)
        self.assertFalse(parsed.xcodeManagedCodesigning)
        self.assertFalse(hasattr(parsed,"disableProvisioningProfiles"))
        return parsed

    def test_each_actual_native_expected_command_parses(self):
        for lane,runs in e.LANES.items():
            for rid,label,test_filter in runs:
                cmd=e.expected_command(Path("/fixture"),Path("/tmp/bazel"),Path("/tmp/cache"),Path("/tmp/events"),label,test_filter)
                with self.subTest(lane=lane,run=rid):
                    args=self.assert_fixture_only(cmd[3:])
                    self.assertEqual(args.target,[label])
                    self.assertEqual(args.testFilter,test_filter)
                    self.assertIn("--cache_test_results=no",shlex.split(args.bazelArguments))

    def test_each_existing_signature_unit_test_command_parses(self):
        script=(ROOT/"build-system/codemagic-signature-unit.sh").read_text()
        calls=re.findall(r"(?m)^python3 -u build-system/Make/Make\.py(?:.*\\\n)*.*?\| tee",script)
        self.assertEqual(len(calls),4)
        for call in calls:
            body=call.removesuffix("| tee").replace("\\\n"," ")
            with self.subTest(command=body[:120]):
                args=shlex.split(body)[3:]
                self.assertEqual(args[-1],"2>&1")
                self.assert_fixture_only(args[:-1])

    def test_actual_parser_refuses_missing_signing_selection_and_unknown_raw_flag(self):
        base=["test","--configurationPath=build-system/sideload-configuration.json","--target=//fixture:Test"]
        with contextlib.redirect_stderr(io.StringIO()),self.assertRaises(SystemExit) as missing:
            self.parser.parse_args(base)
        self.assertEqual(missing.exception.code,2)
        with contextlib.redirect_stderr(io.StringIO()),self.assertRaises(SystemExit) as unknown:
            self.parser.parse_args(base+["--codesigningInformationPath=build-system/fake-codesigning","--disableProvisioningProfiles"])
        self.assertEqual(unknown.exception.code,2)

if __name__=="__main__":
    unittest.main()

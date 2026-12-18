import pathlib
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
WORKFLOW = (ROOT / '.github/workflows/simulator-qa.yml').read_text(encoding='utf-8')


class SimulatorQAWorkflow(unittest.TestCase):
    def test_integrate_push_and_dispatch_are_read_only(self):
        self.assertIn('workflow_dispatch:', WORKFLOW)
        # Integrate tip push starts full QA; do not open push on other branches.
        self.assertIn('\n  push:\n    branches: [integrate/m159-diagnostic]\n', WORKFLOW)
        self.assertIn('permissions:\n  contents: read', WORKFLOW)

    def test_builds_isolated_simulator_app_and_captures_evidence(self):
        self.assertIn("runner.arch == 'X64' && 'debug_sim_x86_64' || 'debug_sim_arm64'", WORKFLOW)
        self.assertIn('--configuration="$SIM_CONFIGURATION"', WORKFLOW)
        self.assertIn('--disableExtensions', WORKFLOW)
        self.assertIn('shasum -a 256 -c -', WORKFLOW)
        self.assertIn('LibXray.xcframework/ios-arm64-simulator', WORKFLOW)
        self.assertIn('--ui-test', WORKFLOW)
        self.assertIn('welcome-light.png', WORKFLOW)
        self.assertIn('welcome-dark.png', WORKFLOW)
        self.assertIn('recordVideo', WORKFLOW)
        self.assertIn('retention-days: 14', WORKFLOW)

    def test_accessibility_and_device_evidence_is_checked(self):
        for line in WORKFLOW.splitlines():
            if 'simctl ui' in line and ('content_size' in line or 'increase_contrast' in line):
                self.assertNotIn('|| true', line)
        for check in ('.largestText', '.highContrast', '.width > .height', '.tablet', '.width <= 390'):
            self.assertIn("jq -e '" + check, WORKFLOW)
        self.assertIn('ui-test-traits.json', WORKFLOW)
        self.assertIn('for layout in narrow tablet', WORKFLOW)

    def test_installs_the_fresh_package_and_records_its_environment(self):
        self.assertIn('unzip -q bazel-bin/Telegram/Telegram.ipa', WORKFLOW)
        self.assertIn('APP="$STAGE/Payload/Telegram.app"', WORKFLOW)
        self.assertNotIn('find -L bazel-bin', WORKFLOW)
        self.assertIn('qa-artifacts/environment.txt', WORKFLOW)
        self.assertIn('git rev-parse HEAD', WORKFLOW)

    def test_qa_and_device_build_share_toolchain_setup(self):
        build = (ROOT / '.github/workflows/build.yml').read_text(encoding='utf-8')
        for workflow in (WORKFLOW, build):
            self.assertIn('uses: ./.github/actions/prepare-apple-toolchain', workflow)
        self.assertIn('options: [xcode27, xcode26]', WORKFLOW)
        # Cache keys coalesce push defaults with inputs.toolchain (not bare inputs.toolchain).
        cache_lines = [line for line in WORKFLOW.splitlines() if 'bazel-warm-simulator-' in line]
        self.assertTrue(cache_lines)
        self.assertTrue(any('inputs.toolchain' in line for line in cache_lines))
        # Device builds now run Simulator tests too; their runtimes must survive disk cleanup.
        self.assertNotIn('/CoreSimulator/Profiles/Runtimes/*', build)


if __name__ == '__main__':
    unittest.main()

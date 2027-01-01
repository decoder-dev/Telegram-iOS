import io
import pathlib
import plistlib
import runpy
import zipfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
WORKFLOW = (ROOT / '.github/workflows/build.yml').read_text(encoding='utf-8')


def job(name):
    """The text of one job of build.yml, up to the next job."""
    start = WORKFLOW.index('\n  ' + name + ':\n')
    rest = WORKFLOW[start + 1:]
    following = [rest.index('\n  ' + other + ':\n') for other in ('regression', 'build', 'publish') if other != name and ('\n  ' + other + ':\n') in rest]
    return rest[:min(following)] if following else rest


class ReleaseWorkflow(unittest.TestCase):
    """31 Oct audit, C-8: the job that builds third-party code (submodules, downloaded archives) must not be able to
    write releases, a release is published only for a commit on main, and it carries its checksum."""

    def test_ipa_version_matches_release(self):
        check = runpy.run_path(str(ROOT / "build-system/check_ipa_version.py"))["check_version"]
        ipa = io.BytesIO()
        with zipfile.ZipFile(ipa, "w") as archive:
            archive.writestr("Payload/App.app/PlugIns/Share.appex/Info.plist", b"ignored")
            archive.writestr("Payload/App.app/Info.plist", plistlib.dumps({
                "CFBundleShortVersionString": "13.1.3", "CFBundleVersion": "4717"
            }, fmt=plistlib.FMT_BINARY))
        check(ipa, "13.1.3", "4717")
        for version, build in [("13.1.2", "4717"), ("13.1.3", "4716")]:
            with self.assertRaises(ValueError):
                check(ipa, version, build)
        with zipfile.ZipFile(ipa, "a") as archive:
            archive.writestr("Payload/Second.app/Info.plist", b"ambiguous")
        with self.assertRaises(ValueError):
            check(ipa, "13.1.3", "4717")

    def test_archive_job_has_explicit_six_hour_timeout(self):
        # A literal escaped newline on a YAML comment must not hide the timeout.
        self.assertIn("\n    timeout-minutes: 360\n", job("build"))

    def test_only_publish_writes(self):
        self.assertIn('\npermissions:\n  contents: read\n', WORKFLOW)
        settings = [line.strip() for line in WORKFLOW.splitlines() if not line.lstrip().startswith('#')]
        self.assertEqual(settings.count('contents: write'), 1)
        self.assertIn('contents: write', job('publish'))
        self.assertIn('contents: read', job('build'))
        self.assertNotIn('gh release', job('build'))
        self.assertIn('fetch-depth: 1', job('build'))
        self.assertIn('prune_bazel_caches.py', job('build'))
        self.assertIn('BAZEL_DISK_CACHE_MAX_SIZE: 7G', job('build'))
        self.assertIn('libxray-v26.9.9-', job('build'))

    def test_publish_requires_main_and_ships_checksums(self):
        publish = job('publish')
        self.assertIn('needs: build', publish)
        self.assertIn('git merge-base --is-ancestor "$GITHUB_SHA" origin/main', publish)
        self.assertIn('sha256sum "$IPA_NAME" > SHA256SUMS.txt', publish)
        self.assertIn('gh release upload "$TAG" "$IPA" "$SUMS" --clobber', publish)
        self.assertEqual(publish.count('gh release create "$TAG" "$IPA" "$SUMS"'), 2)
        self.assertNotIn('submodules: recursive', publish)

    def test_stable_release_never_skips_regression(self):
        # Push skips this job (hosted Mac ARM starvation); on dispatch, stable_release
        # still forces it even when skip_regression is set (pre-releases may skip).
        self.assertIn(
            'if: ${{ github.event_name != \'push\' && (!inputs.skip_regression || inputs.stable_release) }}',
            job('regression'),
        )


if __name__ == '__main__':
    unittest.main()

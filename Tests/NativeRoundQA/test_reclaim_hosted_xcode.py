"""Execute the exact cleanup function against disposable fake bundles, not /Applications."""
import pathlib
import subprocess
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]

class ReclaimHostedXcode(unittest.TestCase):
    def test_selected_bundle_and_all_26_are_retained(self):
        function = (ROOT / 'build-system/qa/reclaim_hosted_xcode.sh').read_text().split('reclaim_legacy_xcodes() {', 1)[1].split('# The fixture', 1)[0]
        with tempfile.TemporaryDirectory() as tmp:
            apps = pathlib.Path(tmp).resolve()
            for name in ('Xcode_26.6.app', 'Xcode_26.5.app', 'Xcode_25.4.app', 'Xcode_15.app', 'Xcode_27.app', 'Xcode_25-other.app'):
                (apps / name / 'Contents/Developer').mkdir(parents=True)
            (apps / 'Xcode_24-link.app').symlink_to(apps / 'Xcode_26.6.app', target_is_directory=True)
            shell = '''set -euo pipefail
sudo() { test "$1" = rm && test "$2" = -rf && test "$3" = -- && [[ "$4" == "$fixture_root"/* ]] && command rm -rf -- "$4"; }
'''
            shell += 'reclaim_legacy_xcodes() {' + function + '\nfixture_root="$1"\nreclaim_legacy_xcodes "$1" "$1/Xcode_26.6.app/Contents/Developer"\n'
            subprocess.run(['bash','-c',shell,'fixture',str(apps)],check=True)
            self.assertEqual({p.name for p in apps.iterdir()}, {'Xcode_26.6.app','Xcode_26.5.app','Xcode_27.app','Xcode_24-link.app','Xcode_25-other.app'})
    def test_exact_selected_path_even_if_old_named(self):
        function=(ROOT/'build-system/qa/reclaim_hosted_xcode.sh').read_text().split('reclaim_legacy_xcodes() {',1)[1].split('# The fixture',1)[0]
        with tempfile.TemporaryDirectory() as tmp:
            apps=pathlib.Path(tmp).resolve(); (apps/'Xcode_25.0.app/Contents/Developer').mkdir(parents=True)
            shell='set -euo pipefail\nsudo() { return 99; }\nreclaim_legacy_xcodes() {'+function+'\nreclaim_legacy_xcodes "$1" "$1/Xcode_25.0.app/Contents/Developer"\n'
            subprocess.run(['bash','-c',shell,'fixture',str(apps)],check=True)
    def test_selected_developer_symlink_resolves_physical_bundle(self):
        function=(ROOT/'build-system/qa/reclaim_hosted_xcode.sh').read_text().split('reclaim_legacy_xcodes() {',1)[1].split('# The fixture',1)[0]
        with tempfile.TemporaryDirectory() as tmp:
            apps=pathlib.Path(tmp).resolve()
            target=apps/'Xcode_25.3.app/Contents/Developer'; target.mkdir(parents=True)
            alias=apps/'Xcode_26.6.app/Contents/Developer'; alias.parent.mkdir(parents=True); alias.symlink_to(target, target_is_directory=True)
            shell='set -euo pipefail\nsudo() { return 99; }\nreclaim_legacy_xcodes() {'+function+'\nreclaim_legacy_xcodes "$1" "$1/Xcode_26.6.app/Contents/Developer"\n'
            subprocess.run(['bash','-c',shell,'fixture',str(apps)],check=True)
            self.assertTrue(target.is_dir() and alias.is_dir())
    def test_three_workflows_use_same_guarded_script(self):
        for name in ('banana136-signature-arm64.yml','banana136-native-arm64.yml','banana136-full-quality-arm64.yml'):
            self.assertIn('run: bash build-system/qa/reclaim_hosted_xcode.sh', (ROOT/'.github/workflows'/name).read_text())

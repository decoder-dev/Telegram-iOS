"""Parse all changed production Swift files before the expensive IPA compilation."""
import pathlib
import subprocess

ROOT = pathlib.Path(__file__).resolve().parents[2]
# This integration branch has an explicit snapshot commit as its common base. The former
# Telegram 13.1 base is not an ancestor after the upstream history was joined.
BASE = '44cabf60d403c564b7a91034b5ad15df0acf0b3d'
files = subprocess.check_output(['git', 'diff', '--name-only', BASE, '--', '*.swift'], cwd=ROOT).decode().splitlines()
files = [f for f in files if f.startswith(('Telegram/', 'submodules/')) and (ROOT / f).is_file()]
for offset in range(0, len(files), 40):
    subprocess.run(['swiftc', '-frontend', '-parse', *files[offset:offset + 40]], cwd=ROOT, check=True, timeout=120)
print(f'Parsed {len(files)} changed production Swift files')

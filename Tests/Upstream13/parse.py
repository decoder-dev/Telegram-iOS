"""Parse all changed production Swift files before the expensive IPA compilation."""
import pathlib
import re
import subprocess

ROOT = pathlib.Path(__file__).resolve().parents[2]
# This integration branch has an explicit snapshot commit as its common base. The former
# Telegram 13.1 base is not an ancestor after the upstream history was joined.
BASE = '44cabf60d403c564b7a91034b5ad15df0acf0b3d'
files = subprocess.check_output(['git', 'diff', '--name-only', BASE, '--', '*.swift'], cwd=ROOT).decode().splitlines()
files = [f for f in files if f.startswith(('Telegram/', 'submodules/')) and '/Tests/' not in f and (ROOT / f).is_file()]
errors = {}
for offset in range(0, len(files), 40):
    result = subprocess.run(['swiftc', '-frontend', '-parse', *files[offset:offset + 40]], cwd=ROOT, capture_output=True, text=True, timeout=120)
    if result.returncode:
        for line in result.stderr.splitlines():
            match = re.match(r'(.+?\.swift):(\d+):\d+: error: (.*)', line)
            if match:
                errors.setdefault(match[1], f'{match[1]}:{match[2]}: {match[3]}')
        if not result.stderr:
            raise RuntimeError('Swift parser failed without diagnostics')
for error in errors.values():
    print(error)
if errors:
    raise SystemExit(f'Swift parser found errors in {len(errors)} files')
print(f'Parsed {len(files)} changed production Swift files')

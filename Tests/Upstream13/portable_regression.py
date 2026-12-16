"""Run the Python regression commands from the client workflow on Linux or macOS."""
from pathlib import Path
import shlex
import subprocess
import sys

workflow = Path('.github/workflows/client-regression.yml').read_text(encoding='utf-8').split('  regression:', 1)[1]
commands = []
for line in workflow.splitlines():
    line = line.strip()
    for prefix in ('- run: ', 'run: ', ''):
        if line.startswith(prefix + 'python3 '):
            command = line[len(prefix):]
            if 'Tests/Upstream13/parse.py' not in command:
                commands.append(command)
            break

failures = []
for command in commands:
    args = shlex.split(command)
    args[0] = sys.executable
    print('Running', command, flush=True)
    try:
        result = subprocess.run(args, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=300)
        if result.returncode:
            failures.append(command)
            lines = result.stdout.decode('utf-8', errors='replace').splitlines()
            relevant = [line for line in lines if any(token in line for token in ('error:', 'Fatal error:', 'Precondition failed', 'Assertion failed', 'FAIL:', 'ERROR:', 'AssertionError:', 'ModuleNotFoundError:', 'FileNotFoundError:', 'UnicodeDecodeError:', 'subprocess.CalledProcessError:'))]
            for line in relevant[:25]:
                print(line[:450], flush=True)
            print('Failed with exit code', result.returncode, flush=True)
    except subprocess.TimeoutExpired:
        failures.append(command)
        print('Timed out', flush=True)
print(f'{len(commands)} commands, {len(failures)} failures', flush=True)
sys.exit(bool(failures))

"""Bound and sanitize only the dedicated free hosted ARM64 QA cache roots.
This is optional build-output acceleration; a missing entry is a cold rebuild.
Neither the Bazel output user root nor any XCTest result archive is cached.
"""
from pathlib import Path
import os
import stat
import sys

LIMITS = {
    "banana-bazel-qa-actions": 3 * 1024**3,
    "banana-bazel-qa-repositories": 1024**3,
    "banana-libxray-verified": 256 * 1024**2,
}


def sanitize(root: Path, limit: int):
    # Do not follow restored links or mutate any file outside this dedicated root.
    if root.is_symlink() or (root.exists() and not root.is_dir()):
        root.unlink()
    root.mkdir(parents=True, exist_ok=True)
    regular = []
    total = 0
    for directory, dirs, files in os.walk(root, topdown=True, followlinks=False):
        folder = Path(directory)
        for name in dirs[:]:
            p = folder / name
            if p.is_symlink():
                p.unlink()
                dirs.remove(name)
        for name in files:
            p = folder / name
            st = p.lstat()
            if not stat.S_ISREG(st.st_mode) or st.st_nlink != 1:
                p.unlink()
                continue
            regular.append((st.st_mtime_ns, st.st_size, p))
            total += st.st_size
    for _, size, path in sorted(regular):
        if total <= limit:
            break
        path.unlink()
        total -= size
    return total


def main():
    if len(sys.argv) != 2 or sys.argv[1] not in ("restore", "save"):
        return 2
    if os.environ.get("GITHUB_ACTIONS") != "true" or os.environ.get("RUNNER_ENVIRONMENT") != "github-hosted" or os.environ.get("RUNNER_ARCH") != "ARM64":
        raise SystemExit("cache helper requires this disposable GitHub-hosted ARM64 runner")
    home = Path.home().resolve()
    sizes = {name: sanitize(home / name, limit) for name, limit in LIMITS.items()}
    print("Dedicated GitHub ARM64 cache sizes:", sizes)
    if sys.argv[1] == "save" and sizes["banana-bazel-qa-actions"] < 32 * 1024**2:
        print("No useful compiled action cache yet; skip save")
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

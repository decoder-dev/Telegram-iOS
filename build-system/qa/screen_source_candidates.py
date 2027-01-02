#!/usr/bin/env python3
"""Emit a deterministic source-screen candidate inventory (TSV, not runtime QA).

This read-only script examines tracked app Swift declarations and potential
factory/action names. It never navigates the app, changes files, follows links
out of the worktree, or claims a unique/reachable screen count. Redirect the
stdout to a proposed TSV and reconcile with actual navigation and screenshots.
"""
from __future__ import annotations

from collections import Counter
from pathlib import Path
import re
import subprocess
import sys

ROOT = Path(__file__).resolve().parents[2]
# Attribute names and their separators are separate, non-overlapping tokens.
# One whitespace repetition accepts ordinary @MainActor declarations without
# quadratic/exponential backtracking on repeated attributes (CodeQL py/redos).
TYPE = re.compile(
    r"^\s*(?:@\w+\s+|(?:public|private|internal|open|fileprivate|final|nonisolated)\s+)*"
    r"(?:class|struct)\s+([A-Za-z_]\w*(?:Screen|Controller|ControllerImpl|ViewController|Sheet|ActionSheet|Popup|Overlay))"
    r"(?:\s*<[^>]*>)?\s*[:{]"
)
FACTORY = re.compile(
    r"^\s*(?:@\w+\s+|(?:public|private|internal|open|fileprivate|static|class|final|override|nonisolated)\s+)*"
    r"func\s+([a-zA-Z_]\w*(?:Screen|Controller|Sheet|Popup|Overlay))\s*\("
)
EXCLUDED = ("/Tests/", "/Test/", "/TestsHost/", "/Example/", "/Examples/", "/GeneratedSources/", "/TestsFixture/")


def inventory(root: Path) -> list[tuple[str, str, str, str, int]]:
    paths = subprocess.check_output(
        ["git", "-C", str(root), "ls-files", "-z", "--", "submodules", "Telegram"]
    ).decode("utf-8").split("\0")
    result = []
    missing = []
    for path in paths:
        if not path.endswith(".swift") or not ("/Sources/" in path or path.startswith("Telegram/Telegram-iOS/")):
            continue
        if any(part in path for part in EXCLUDED):
            continue
        source = root / path
        if source.is_symlink() or not source.resolve().is_relative_to(root.resolve()):
            raise ValueError(f"unsafe source path: {path}")
        if not source.is_file():
            missing.append(path)
            continue
        for line, text in enumerate(source.read_text(encoding="utf-8", errors="replace").splitlines(), 1):
            type_match = TYPE.match(text)
            factory_match = FACTORY.match(text)
            if not (type_match or factory_match):
                continue
            kind = "type" if type_match else "factory"
            name = (type_match or factory_match)[1]
            module = path.split("/")[1] if path.startswith("submodules/") else "Telegram app/extensions"
            result.append((kind, module, name, path, line))
    if missing:
        # A partial/sparse checkout must not produce falsely complete output.
        raise ValueError(f"{len(missing)} tracked app Swift sources are absent (first: {missing[0]}); materialize exact checkout")
    return sorted(result, key=lambda row: (row[1], row[3], row[4], row[0], row[2]))


def main() -> None:
    rows = inventory(ROOT)
    print("kind\tmodule\tname\tpath\tline")
    for kind, module, name, path, line in rows:
        print(f"{kind}\t{module}\t{name}\t{path}\t{line}")
    totals = Counter(row[0] for row in rows)
    print(
        f"{len(rows)} source candidates: {totals['type']} types, {totals['factory']} named function candidates, "
        f"{len({row[1] for row in rows})} module groups. Runtime reachability NOT checked.",
        file=sys.stderr,
    )


if __name__ == "__main__":
    main()

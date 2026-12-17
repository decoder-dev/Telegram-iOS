#!/usr/bin/env python3
"""Select the pinned native Lean release on Intel macOS build runners."""

from pathlib import Path

ARM_ARCHIVE = "lean-4.34.1-darwin_aarch64"
INTEL_ARCHIVE = "lean-4.34.1-darwin"
ARM_SHA256 = "65f22a4f047738ec742667b3247e836a86ebf06eabc12655c3dee00637e37866"
INTEL_SHA256 = "c2fee70250444e46c1106a27bddfef948d1e563eef431eaac05bb946b2f73d3a"


def select_intel_toolchain(module_text: str) -> str:
    replacements = (
        (ARM_ARCHIVE + ".tar.zst", INTEL_ARCHIVE + ".tar.zst"),
        (ARM_SHA256, INTEL_SHA256),
        ('strip_prefix = "' + ARM_ARCHIVE + '"', 'strip_prefix = "' + INTEL_ARCHIVE + '"'),
    )
    for old, new in replacements:
        if module_text.count(old) != 1:
            raise ValueError(f"Expected exactly one pinned Lean value: {old}")
        module_text = module_text.replace(old, new, 1)
    return module_text


if __name__ == "__main__":
    module = Path("MODULE.bazel")
    module.write_text(select_intel_toolchain(module.read_text(encoding="utf-8")), encoding="utf-8")
    print("Selected the pinned Intel macOS Lean toolchain")

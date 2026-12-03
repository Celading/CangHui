#!/usr/bin/env python3
"""Prove the hosted audit lane and the local CI run the same checks.

`scripts/ci-audit.sh` is what the hosted `audit` job runs; `scripts/ci.sh` is the local
entry. They are allowed to differ only by commands listed in HOSTED_ONLY with a reason, so a
check cannot quietly disappear from one side.

Read-only.
"""
from __future__ import annotations

import pathlib
import re
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
AUDIT = ROOT / "scripts/ci-audit.sh"
LOCAL = ROOT / "scripts/ci.sh"

# Commands that intentionally exist only in the hosted lane, with the reason.
HOSTED_ONLY: dict[str, str] = {}
# Commands that intentionally exist only in the local lane. Each one needs a Cangjie
# toolchain, a host package manager, built binaries or packaging tools, so it cannot run in
# the ubuntu audit job; the receipt of the build/test lane covers them instead.
LOCAL_ONLY: dict[str, str] = {
    "bash scripts/bootstrap-macos.sh": "needs the host package manager to prepare the pinned dylibs",
    "python3 scripts/verify-sdl-provenance.py --local": "inspects the prepared local dylib copy",
    "python3 scripts/test-ci-loader-env.py": "exercises the loader environment ci.sh exports",
    "python3 scripts/verify-public-api-consumer.py": "compiles an external consumer",
    "bash scripts/test-chui-matrix.sh packages": "runs cjpm once per source-owned package",
    "bash scripts/verify-probe-option-disambiguation.sh": "compiles a probe fixture",
    "python3 scripts/test-harmony-file-types.py --cuic tools/cuic/target/release/bin/main":
        "needs the built cuic binary",
    "python3 scripts/test-macos-release-audit.py": "replays the macOS release audit fixtures",
    "python3 scripts/test-linux-runtime-audit.py": "replays the Linux runtime audit fixtures",
    "python3 scripts/test-linux-runtime-assembly.py": "replays Linux runtime assembly",
    "python3 scripts/test-linux-source-sdk.py": "replays the Linux source SDK pack",
    "python3 scripts/test-linux-desktop-install.py": "replays the Linux desktop install",
    "bash scripts/test-ios-provisioning-profile.sh": "needs the iOS signing material fixture",
    "bash scripts/audit-network-control-surface.sh": "audits the built release artifacts",
    "bash scripts/verify-privileged-release-exclusion.sh": "builds release and debug binaries",
    "bash scripts/verify-platform-diagnostics-exclusion.sh": "builds release and debug binaries",
    "python3 scripts/check-package-boundary.py": "reads manifests only",
    "python3 scripts/test-package-independence.py": "builds every optional package independently",
}

COMMAND_RE = re.compile(r"^(?:python3|bash|find|git)\s+\S.*$")


def command_lines(text: str, keep: dict[str, str]) -> list[str]:
    commands: list[str] = []
    for raw in text.splitlines():
        line = raw.strip()
        if line.startswith("#") or line.startswith("echo ") or line.startswith("step "):
            continue
        if not COMMAND_RE.match(line) or ">>" in line or line.endswith("{"):
            continue
        normalised = " ".join(line.rstrip("\\").split())
        if normalised in keep:
            continue
        commands.append(normalised)
    return commands


def compare(audit_text: str, local_text: str) -> list[str]:
    errors: list[str] = []
    for command in command_lines(audit_text, HOSTED_ONLY):
        probe = command.split(" 2>/dev/null")[0]
        if probe not in local_text:
            errors.append(f"audit lane runs a command the local CI does not: {probe}")
    for command in command_lines(local_text, LOCAL_ONLY):
        # Only audit-shaped checks are required to exist in both lanes.
        if not (command.startswith("python3 scripts/") or command.startswith("bash scripts/")):
            continue
        if command.startswith("python3 scripts/test-ci-parity.py"):
            continue
        probe = command.split(" 2>/dev/null")[0]
        if probe not in audit_text:
            errors.append(f"local CI runs a fast check the audit lane does not: {probe}")
    return errors


def self_check() -> list[str]:
    """Prove the comparison actually reports drift in both directions."""
    problems: list[str] = []
    audit_only = ("python3 scripts/lane-only-a.py\n", "python3 scripts/other.py\n")
    local_only = ("python3 scripts/other.py\n", "python3 scripts/lane-only-b.py\n")
    if not compare(*audit_only):
        problems.append("self-check: a command missing from the local CI was not reported")
    if not compare(*local_only):
        problems.append("self-check: a fast check missing from the audit lane was not reported")
    matching = ("python3 scripts/same.py\n", "python3 scripts/same.py\n")
    if compare(*matching):
        problems.append("self-check: identical lanes were reported as drift")
    return problems


def main() -> int:
    errors = self_check() + compare(AUDIT.read_text(), LOCAL.read_text())
    if errors:
        for error in errors:
            print(f"fail {error}", file=sys.stderr)
        return 1
    print("ok   ci parity: every audit-lane command also runs in scripts/ci.sh")
    return 0


if __name__ == "__main__":
    sys.exit(main())

#!/usr/bin/env python3
"""Evaluate the release and LTS gates that this repository can check by itself.

The gate is deliberately split into what a machine can prove and what only the
owner can grant. Fast checks always run; build-backed checks need
`--with-build-gates`; platform evidence and owner sign-off are inputs, because no
script can manufacture them.

Usage:
  release-gate.py [--json] [--with-build-gates]
                  [--platform-evidence DIR] [--owner-signoff FILE]

Exit codes: 0 = every gate passed, 1 = at least one gate failed or is missing,
3 = only owner-required gates remain.
"""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
POLICY_DOC = ROOT / "manual" / "reference" / "release-lts-policy.zh-CN.md"
PLATFORMS = ("macos", "linux", "windows", "harmony", "ios", "android")
POLICY_SECTIONS = ("支持政策", "维护 owner", "补丁窗口", "兼容性政策", "回滚配方")


def run(command: list[str], timeout: int = 1200) -> tuple[bool, str]:
    completed = subprocess.run(
        command, cwd=ROOT, capture_output=True, text=True, timeout=timeout)
    tail = (completed.stdout + completed.stderr).strip().splitlines()
    detail = tail[-1] if tail else ""
    return completed.returncode == 0, detail


def fast_checks() -> list[dict]:
    return [
        {
            "name": "version-mirrors",
            "command": ["python3", "scripts/test-version-mirrors.py"],
        },
        {
            # The stage/channel/stamp declaration is version data too: if it stops composing
            # or drifts from cjpm.toml, a release candidate has no valid version string.
            "name": "version-channel",
            "command": ["python3", "scripts/version-channel.py", "--check"],
        },
        {
            "name": "license-safety",
            "command": ["python3", "scripts/audit-license-safety.py"],
        },
        {
            "name": "sdl-provenance",
            "command": ["python3", "scripts/verify-sdl-provenance.py"],
        },
        {
            "name": "public-surface",
            "command": ["python3",
                        "manual/skills/canghui-full-build/scripts/audit_public_surface.py"],
        },
        {
            "name": "remote-mutation-guard",
            "command": ["bash", "scripts/verify-ci-remote-mutation.sh"],
        },
    ]


def evaluate(command_checks: list[dict], with_build_gates: bool,
             guardkit_work_root: Path | None = None) -> list[dict]:
    checks: list[dict] = []
    for check in command_checks:
        try:
            ok, detail = run(check["command"])
            checks.append({"name": check["name"], "state": "pass" if ok else "fail",
                           "detail": detail})
        except (OSError, subprocess.SubprocessError) as error:
            checks.append({"name": check["name"], "state": "fail", "detail": str(error)})
    if with_build_gates:
        command = ["bash", "scripts/verify-privileged-release-exclusion.sh"]
        if guardkit_work_root is not None:
            command.append(str(guardkit_work_root))
        try:
            ok, detail = run(command, timeout=3600)
            checks.append({"name": "guardkit-exclusion", "state": "pass" if ok else "fail",
                           "detail": detail})
        except (OSError, subprocess.SubprocessError) as error:
            checks.append({"name": "guardkit-exclusion", "state": "fail", "detail": str(error)})
    else:
        checks.append({"name": "guardkit-exclusion", "state": "skipped",
                       "detail": "run with --with-build-gates to build and inspect release binaries"})
    return checks


def platform_check(evidence: Path | None) -> dict:
    """Every platform must be either proven or explicitly out of this release.

    A release does not have to support every platform, but it may not leave one
    unmentioned: silence is exactly how an untested platform turns into an implied
    support claim. `unsupported.txt` carries one `platform: reason` line per
    excluded platform, and the policy document must name it.
    """
    if evidence is None or not evidence.is_dir():
        return {"name": "platform-matrix", "state": "missing",
                "detail": "no --platform-evidence directory; platform support stays unclaimed"}
    covered: dict[str, str] = {}
    for path in sorted(evidence.glob("*.txt")):
        if path.name == "unsupported.txt":
            continue
        text = path.read_text(encoding="utf-8", errors="replace")
        platform = ""
        revision = ""
        for line in text.splitlines():
            if line.startswith("platform:"):
                platform = line.split(":", 1)[1].strip()
            elif line.startswith("revision:"):
                revision = line.split(":", 1)[1].strip()
        if platform in PLATFORMS and revision:
            covered[platform] = revision

    excluded: dict[str, str] = {}
    declaration = evidence / "unsupported.txt"
    if declaration.is_file():
        for line in declaration.read_text(encoding="utf-8", errors="replace").splitlines():
            stripped = line.strip()
            if not stripped or stripped.startswith("#") or ":" not in stripped:
                continue
            platform, reason = stripped.split(":", 1)
            platform = platform.strip()
            reason = reason.strip()
            if platform in PLATFORMS and reason and platform not in covered:
                excluded[platform] = reason

    unaccounted = [
        platform for platform in PLATFORMS
        if platform not in covered and platform not in excluded
    ]
    detail = "proven " + (",".join(sorted(covered)) or "-") + \
             "; excluded " + (",".join(sorted(excluded)) or "-")
    if unaccounted:
        return {"name": "platform-matrix", "state": "missing",
                "detail": detail + "; unaccounted " + ",".join(unaccounted),
                "proven": sorted(covered), "excluded": sorted(excluded)}
    return {"name": "platform-matrix", "state": "pass", "detail": detail,
            "proven": sorted(covered), "excluded": sorted(excluded)}


def policy_check(excluded: list[str] | None = None) -> dict:
    if not POLICY_DOC.is_file():
        return {"name": "support-policy", "state": "missing",
                "detail": str(POLICY_DOC.relative_to(ROOT)) + " does not exist"}
    text = POLICY_DOC.read_text(encoding="utf-8")
    absent = [section for section in POLICY_SECTIONS if section not in text]
    if absent:
        return {"name": "support-policy", "state": "fail",
                "detail": "policy is missing sections: " + ", ".join(absent)}
    unnamed = [platform for platform in (excluded or []) if platform.lower() not in text.lower()]
    if unnamed:
        return {"name": "support-policy", "state": "fail",
                "detail": "policy does not name excluded platforms: " + ", ".join(unnamed)}
    return {"name": "support-policy", "state": "pass", "detail": "all required sections present"}


def signoff_check(path: Path | None) -> dict:
    if path is None or not path.is_file():
        return {"name": "owner-signoff", "state": "owner-required",
                "detail": "no --owner-signoff receipt; release and LTS stay blocked"}
    text = path.read_text(encoding="utf-8", errors="replace")
    if "owner-approval: granted" not in text:
        return {"name": "owner-signoff", "state": "owner-required",
                "detail": "receipt does not record 'owner-approval: granted'"}
    revision = ""
    for line in text.splitlines():
        if line.startswith("revision:"):
            revision = line.split(":", 1)[1].strip()
    if not revision:
        return {"name": "owner-signoff", "state": "fail",
                "detail": "receipt has no revision line"}
    return {"name": "owner-signoff", "state": "pass", "detail": "owner approved revision " + revision}


def render(checks: list[dict]) -> str:
    lines = []
    for check in checks:
        lines.append(f"[{check['state']}] {check['name']}: {check.get('detail', '')}".rstrip())
    states = {check["state"] for check in checks}
    if states & {"fail", "missing"}:
        lines.append("release-gate: blocked")
    elif "owner-required" in states:
        lines.append("release-gate: owner-required")
    else:
        lines.append("release-gate: pass")
    return "\n".join(lines)


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--json", action="store_true", help="emit one JSON object")
    parser.add_argument("--with-build-gates", action="store_true",
                        help="also build release/debug binaries for the GuardKit exclusion gate")
    parser.add_argument("--platform-evidence", type=Path,
                        help="directory with one <platform>.txt evidence file per platform")
    parser.add_argument("--owner-signoff", type=Path,
                        help="receipt recording 'owner-approval: granted' and a revision")
    parser.add_argument("--guardkit-work-root", type=Path,
                        help="reuse a previous exclusion-gate build root so a re-run is incremental")
    args = parser.parse_args(argv)

    checks = evaluate(fast_checks(), args.with_build_gates, args.guardkit_work_root)
    platform = platform_check(args.platform_evidence)
    checks.append(platform)
    checks.append(policy_check(platform.get("excluded", [])))
    checks.append(signoff_check(args.owner_signoff))
    states = {check["state"] for check in checks}

    if args.json:
        verdict = "blocked" if states & {"fail", "missing"} else (
            "owner-required" if "owner-required" in states else "pass")
        print(json.dumps({"schema": "canghui.release-gate.v0", "verdict": verdict,
                          "checks": checks}, ensure_ascii=False, sort_keys=True))
    else:
        print(render(checks))

    if states & {"fail", "missing"}:
        return 1
    if "owner-required" in states:
        return 3
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))

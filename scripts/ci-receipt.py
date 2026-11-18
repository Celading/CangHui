#!/usr/bin/env python3
"""Write a replayable CI receipt for one CI lane.

The receipt records what a CI run actually had, so a later reader does not have to trust a
green log line:

  toolchain   cjc / cjpm / python / CANGJIE_HOME and the pinned SDL runtime identity
  base        git commit, branch, dirty flag and the dirty paths
  steps       every step name with its exit code and duration (from the step TSV)
  tests       TOTAL / PASSED / FAILED parsed from `cjpm test` logs
  artifacts   path, size and SHA-256 for the bounded build outputs that exist
  skipped     steps or lanes that did not run, each with a reason

Read-only with respect to the source tree: it writes only the receipt file it is asked for.
"""
from __future__ import annotations

import argparse
import datetime as dt
import glob
import hashlib
import json
import os
import pathlib
import platform
import re
import shutil
import subprocess
import sys
import tomllib

SCHEMA = "canghui.ci-receipt.v0"
TEST_TOTAL_RE = re.compile(r"Summary: TOTAL: (\d+)")
TEST_PASSED_RE = re.compile(r"PASSED: (\d+)")
TEST_FAILED_RE = re.compile(r"FAILED: (\d+)")
SDL_MARKER_RE = re.compile(rb"SDL-release-([0-9]+\.[0-9]+\.[0-9]+)-[0-9]+-g([0-9a-f]+)")
ANSI_RE = re.compile(r"\x1b\[[0-9;]*[A-Za-z]")
DEFAULT_ARTIFACT_GLOBS = (
    "target/release/libchui*.a",
    "target/release/libchui*.so",
    "target/release/libchui*.dylib",
    "sdl/target/release/libcanghui_sdl*",
    "tools/cuic/target/release/bin/*",
)
MAX_ARTIFACT_BYTES = 128 * 1024 * 1024
MAX_ARTIFACTS = 16


def run_version(command: list[str]) -> str:
    """Return the first line of a version command, or a recorded reason it is unavailable."""
    if not shutil.which(command[0]):
        return "not-available: command not found"
    try:
        completed = subprocess.run(command, capture_output=True, text=True, timeout=20)
    except (subprocess.TimeoutExpired, OSError) as exc:  # pragma: no cover - environment dependent
        return f"not-available: {type(exc).__name__}"
    output = (completed.stdout or completed.stderr or "").strip().splitlines()
    if completed.returncode != 0:
        return f"not-available: exit {completed.returncode}"
    return output[0] if output else "not-available: empty output"


def git_state(root: pathlib.Path) -> dict:
    def git(*args: str) -> str:
        completed = subprocess.run(["git", *args], cwd=root, capture_output=True, text=True)
        return completed.stdout.strip() if completed.returncode == 0 else ""

    commit = git("rev-parse", "HEAD")
    branch = git("rev-parse", "--abbrev-ref", "HEAD")
    status = git("status", "--porcelain")
    dirty_paths = [line[3:] for line in status.splitlines() if line.strip()][:20]
    return {
        "commit": commit or "not-a-git-checkout",
        "branch": branch or "unknown",
        "dirty": bool(dirty_paths),
        "dirtyPaths": dirty_paths,
    }


def release_declaration(root: pathlib.Path) -> dict:
    """What version the tree says it is, including the static/nightly channel."""
    path = root / "version-channel.toml"
    if not path.is_file():
        return {"error": "version-channel.toml is missing"}
    try:
        release = tomllib.loads(path.read_text()).get("release", {})
    except (OSError, tomllib.TOMLDecodeError) as exc:
        return {"error": f"version-channel.toml unreadable: {type(exc).__name__}"}
    try:
        package = tomllib.loads((root / "cjpm.toml").read_text()).get("package", {}).get("version")
    except (OSError, tomllib.TOMLDecodeError):
        package = None
    stamp = release.get("stamp", "")
    composed = (f"{package}-{release.get('stage')}.{release.get('channel')}.{stamp}"
                if stamp else "not-cut: no stamp declared")
    return {
        "packageVersion": package,
        "line": release.get("line"),
        "stage": release.get("stage"),
        "channel": release.get("channel"),
        "stamp": stamp,
        "composed": composed,
    }


def read_steps(path: pathlib.Path | None) -> list[dict]:
    if path is None:
        return []
    steps = []
    for line in path.read_text().splitlines():
        if not line.strip():
            continue
        parts = line.split("\t")
        if len(parts) < 2:
            raise SystemExit(f"steps file line is not 'name\\texit\\tseconds': {line!r}")
        name, raw_exit = parts[0], parts[1]
        seconds = parts[2] if len(parts) > 2 else ""
        steps.append({
            "name": name,
            "exit": int(raw_exit),
            "seconds": int(seconds) if seconds.isdigit() else None,
        })
    return steps


def read_tests(specs: list[str]) -> list[dict]:
    suites = []
    for spec in specs:
        label, _, raw_path = spec.partition("=")
        if not raw_path:
            raise SystemExit(f"--test-log needs LABEL=PATH, got {spec!r}")
        path = pathlib.Path(raw_path)
        suite = {"suite": label, "path": raw_path, "total": None, "passed": None, "failed": None}
        if not path.is_file():
            suite["note"] = "log missing; totals not recorded"
            suites.append(suite)
            continue
        # cjpm prints one summary per test binary and colours PASSED/SKIPPED, so the grand
        # total is the LAST summary block, read after stripping ANSI escapes.
        text = ANSI_RE.sub("", path.read_text(errors="replace"))
        last = text.rfind("Summary: TOTAL:")
        tail = text[last:] if last >= 0 else text
        total = TEST_TOTAL_RE.search(tail)
        passed = TEST_PASSED_RE.search(tail)
        failed = TEST_FAILED_RE.search(tail)
        suite["total"] = int(total.group(1)) if total else None
        suite["passed"] = int(passed.group(1)) if passed else None
        suite["failed"] = int(failed.group(1)) if failed else None
        if total is None:
            suite["note"] = "no 'Summary: TOTAL:' line; suite produced no test totals"
        suites.append(suite)
    return suites


def artifact_records(root: pathlib.Path, explicit: list[str]) -> tuple[list[dict], list[dict]]:
    records: list[dict] = []
    skipped: list[dict] = []
    seen: set[pathlib.Path] = set()
    # Resolve once: on macOS /var is a symlink to /private/var, and an unresolved root makes
    # relative_to() fail even though the file is inside the tree.
    root = root.resolve()

    def shown(path: pathlib.Path) -> str:
        try:
            return str(path.relative_to(root))
        except ValueError:
            return str(path)

    candidates: list[pathlib.Path] = []
    for path in explicit:
        resolved = (root / path).resolve() if not pathlib.Path(path).is_absolute() else pathlib.Path(path)
        if resolved.is_file():
            candidates.append(resolved)
    for pattern in DEFAULT_ARTIFACT_GLOBS:
        for match in sorted(glob.glob(str(root / pattern))):
            candidate = pathlib.Path(match).resolve()
            if candidate.is_file():
                candidates.append(candidate)
    for candidate in candidates:
        if candidate in seen:
            continue
        seen.add(candidate)
        if len(records) >= MAX_ARTIFACTS:
            skipped.append({"path": shown(candidate), "reason": "artifact budget reached"})
            continue
        size = candidate.stat().st_size
        if size > MAX_ARTIFACT_BYTES:
            skipped.append({"path": shown(candidate),
                            "reason": f"{size} bytes exceeds the receipt budget"})
            continue
        digest = hashlib.sha256(candidate.read_bytes()).hexdigest()
        records.append({"path": shown(candidate), "bytes": size, "sha256": digest})
    return records, skipped


def sdl_runtime(root: pathlib.Path) -> dict:
    for relative in ("sdl/.sdl3/SDL3.dll", "sdl/.sdl3/libSDL3.dylib", "sdl/.sdl3/libSDL3.so"):
        path = root / relative
        if not path.is_file():
            continue
        match = SDL_MARKER_RE.search(path.read_bytes())
        if match:
            return {
                "path": relative,
                "version": match.group(1).decode(),
                "revision": match.group(2).decode(),
            }
        return {"path": relative, "version": "marker-absent", "revision": ""}
    return {"path": "", "version": "no-pinned-runtime-present", "revision": ""}


def build_receipt(root: pathlib.Path, steps_file: pathlib.Path | None, test_specs: list[str],
                  artifacts: list[str], skips: list[str], notes: list[str]) -> dict:
    steps = read_steps(steps_file)
    failed_steps = [step for step in steps if step["exit"] != 0]
    tests = read_tests(test_specs)
    failed_suites = [suite for suite in tests if (suite.get("failed") or 0) > 0]
    if failed_steps or failed_suites:
        result = "fail"
    elif steps:
        result = "pass"
    else:
        result = "unknown-no-steps"

    skipped = []
    for spec in skips:
        name, _, reason = spec.partition("=")
        skipped.append({"name": name, "reason": reason or "no reason recorded"})

    artifact_list, oversized = artifact_records(root, artifacts)
    return {
        "schema": SCHEMA,
        "generatedAt": dt.datetime.now(dt.timezone.utc).replace(microsecond=0).isoformat(),
        "result": result,
        "host": {
            "os": platform.system(),
            "release": platform.release(),
            "arch": platform.machine(),
            "python": platform.python_version(),
        },
        "git": git_state(root),
        "toolchain": {
            "cjc": run_version(["cjc", "--version"]),
            "cjpm": run_version(["cjpm", "--version"]),
            "cangjieHome": os.environ.get("CANGJIE_HOME", "not-set"),
            "sdkRoot": os.environ.get("SDKROOT", "not-set"),
            "sdlRuntime": sdl_runtime(root),
        },
        "versionChannel": release_declaration(root),
        "steps": steps,
        "tests": tests,
        "artifacts": artifact_list,
        "skipped": skipped + [{"name": item["path"], "reason": item["reason"]} for item in oversized],
        "notes": notes,
    }


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Write a replayable CI receipt")
    parser.add_argument("--root", default=".", help="member root (default: current directory)")
    parser.add_argument("--steps", help="TSV of 'name<TAB>exit<TAB>seconds'")
    parser.add_argument("--test-log", action="append", default=[], metavar="LABEL=PATH",
                        help="cjpm test log to parse for totals (repeatable)")
    parser.add_argument("--artifact", action="append", default=[], metavar="PATH",
                        help="extra artifact to hash (repeatable)")
    parser.add_argument("--skip", action="append", default=[], metavar="NAME=REASON",
                        help="record something that did not run (repeatable)")
    parser.add_argument("--note", action="append", default=[], metavar="TEXT",
                        help="free-form note stored in the receipt (repeatable)")
    parser.add_argument("--out", help="receipt path (default: target/ci-receipt.json)")
    parser.add_argument("--print", dest="print_receipt", action="store_true",
                        help="also print the receipt to stdout")
    parser.add_argument("--fail-on-failure", action="store_true",
                        help="exit 1 when the derived result is 'fail'")
    args = parser.parse_args(argv)

    root = pathlib.Path(args.root).resolve()
    steps_file = pathlib.Path(args.steps) if args.steps else None
    receipt = build_receipt(root, steps_file, args.test_log, args.artifact, args.skip, args.note)

    out = pathlib.Path(args.out) if args.out else root / "target/ci-receipt.json"
    if not out.is_absolute():
        out = root / out
    out.parent.mkdir(parents=True, exist_ok=True)
    out.write_text(json.dumps(receipt, ensure_ascii=False, indent=2) + "\n")
    if args.print_receipt:
        print(json.dumps(receipt, ensure_ascii=False, indent=2))
    else:
        print(f"ci-receipt: {receipt['result']} -> {out} "
              f"({len(receipt['steps'])} steps, {len(receipt['tests'])} suites, "
              f"{len(receipt['artifacts'])} artifacts)")
    if args.fail_on_failure and receipt["result"] == "fail":
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())

#!/usr/bin/env python3
"""Prepares a Windows real-window handoff bundle for a machine this host cannot reach.

This host runs macOS on arm64 and has no Windows host attached, so nothing here produces platform
evidence. What it does produce is everything that can be settled without one: the exact toolchain
directory to copy, the commands to run, the fixture that has to pass, and a receipt shape the
handoff must fill in.

Deliberately separate from the evidence itself. A bundle that exists is not a run, and this script
must never be describable as if a window had opened on Windows.

Exit codes:
  0  bundle prepared, host-independent checks passed
  1  a host-independent check failed
  2  the toolchain directory is missing or incomplete
"""

import argparse
import hashlib
import json
import os
import shutil
import struct
import subprocess
import sys
from pathlib import Path

# PE machine types that would mean the toolchain cannot target the machine we were told about.
MACHINE_AMD64 = 0x8664
MACHINE_ARM64 = 0xAA64


def sha256_of(path):
    digest = hashlib.sha256()
    with open(path, "rb") as handle:
        for chunk in iter(lambda: handle.read(1 << 20), b""):
            digest.update(chunk)
    return digest.hexdigest()


def pe_machine(path):
    """Returns the COFF machine type of a PE file, or None when it is not a PE."""
    try:
        with open(path, "rb") as handle:
            if handle.read(2) != b"MZ":
                return None
            handle.seek(0x3C)
            offset = struct.unpack("<I", handle.read(4))[0]
            handle.seek(offset)
            if handle.read(4) != b"PE\0\0":
                return None
            machine = struct.unpack("<H", handle.read(2))[0]
            return machine
    except (OSError, struct.error):
        return None


def find_toolchain(explicit):
    if explicit:
        return Path(explicit)
    roots = [
        Path.home() / ".hap" / "toolchains" / "cangjie" / "cangjie-sdk",
        Path.home() / ".cache",
    ]
    candidates = []
    for root in roots:
        if not root.is_dir():
            continue
        for version_dir in sorted(root.iterdir(), reverse=True):
            if not version_dir.is_dir():
                continue
            for platform_dir in version_dir.iterdir():
                name = platform_dir.name.lower()
                if "windows" in name and platform_dir.is_dir():
                    candidates.append(platform_dir)
    # Newest version first; a bundle is pinned to one toolchain on purpose.
    return candidates[0] if candidates else None


def check(name, ok, detail):
    print(f"  {'ok  ' if ok else 'FAIL'} {name}: {detail}")
    return ok


def inspect_toolchain(root):
    """Host-independent facts about the toolchain. No Windows host is involved."""
    print("toolchain")
    ok = True
    cangjie = root / "cangjie"
    if not cangjie.is_dir():
        cangjie = root
    ok &= check("root", True, str(root))

    compiler = cangjie / "bin" / "cjc.exe"
    if not compiler.is_file():
        ok &= check("compiler", False, f"missing {compiler}")
        return False
    machine = pe_machine(compiler)
    ok &= check(
        "compiler-arch",
        machine == MACHINE_AMD64,
        "amd64" if machine == MACHINE_AMD64 else f"machine=0x{machine:04x}" if machine else "not-a-pe",
    )
    ok &= check("compiler-bytes", True, str(compiler.stat().st_size))

    modules = cangjie / "modules" / "windows_x86_64_cjnative"
    ok &= check("target-modules", modules.is_dir(), str(modules) if modules.is_dir() else "missing")

    linker = cangjie / "third_party" / "llvm" / "bin" / "lld-link.exe"
    ok &= check("linker", linker.is_file(), "lld-link.exe" if linker.is_file() else "missing")

    mingw = cangjie / "third_party" / "mingw" / "lib"
    if mingw.is_dir():
        archives = sorted(p.name for p in mingw.iterdir())
        ok &= check("mingw-libs", len(archives) > 0, f"{len(archives)} entries")
    else:
        ok &= check("mingw-libs", False, "missing")

    envsetup = sorted(p.name for p in cangjie.iterdir() if p.name.startswith("envsetup"))
    ok &= check("envsetup", len(envsetup) > 0, ", ".join(envsetup) if envsetup else "missing")
    return ok


def inspect_runtime(repo_root):
    """The SDL runtime the Windows build would link against."""
    print("runtime")
    ok = True
    sdl_dir = repo_root / "sdl" / ".sdl3"
    dll = sdl_dir / "SDL3.dll"
    if dll.is_file():
        machine = pe_machine(dll)
        ok &= check(
            "sdl3-dll",
            machine == MACHINE_AMD64,
            "amd64" if machine == MACHINE_AMD64 else f"machine=0x{machine:04x}" if machine else "not-a-pe",
        )
    else:
        ok &= check("sdl3-dll", False, "missing")
    for extra in ("SDL3_ttf.dll", "libSDL3.dll"):
        candidate = sdl_dir / extra
        if candidate.is_file():
            ok &= check(extra, True, f"{candidate.stat().st_size} bytes")
    return ok


def inspect_fixture(repo_root):
    """The fixture the handoff must run, and the fact that it is not this host's proof."""
    print("fixture")
    ok = True
    fixture = repo_root / "tools" / "release-fixtures" / "window-evidence"
    ok &= check("window-evidence", fixture.is_dir(), str(fixture) if fixture.is_dir() else "missing")
    main = fixture / "src" / "main.cj"
    ok &= check("fixture-entry", main.is_file(), str(main) if main.is_file() else "missing")
    if main.is_file():
        text = main.read_text(encoding="utf-8", errors="replace")
        # The fixture counts scenarios with its own `check("<name>", {=> ...})` helper rather than
        # `@Test`, because it is a program that prints one line per scenario instead of a unit test
        # that reports through a framework. Counting the helper calls is what matches the file.
        scenarios = text.count('check("')
        ok &= check("scenario-count", scenarios >= 7, f"{scenarios} scenarios")
        ok &= check("pass-marker", "WINDOW_EVIDENCE_PASS" in text, "WINDOW_EVIDENCE_PASS")
        ok &= check("fail-marker", "WINDOW_EVIDENCE_FAIL" in text, "WINDOW_EVIDENCE_FAIL")
    return ok


def toolchain_version(root):
    cangjie = root / "cangjie"
    if not cangjie.is_dir():
        cangjie = root
    marker = root / ".hap-complete"
    if marker.is_file():
        first = marker.read_text(encoding="utf-8", errors="replace").splitlines()
        if first:
            return first[0].strip()
    return "unknown"


def build_manifest(root, repo_root):
    cangjie = root / "cangjie" if (root / "cangjie").is_dir() else root
    entries = []
    for relative in (
        "bin/cjc.exe",
        "bin/cjc-frontend.exe",
        "third_party/llvm/bin/lld-link.exe",
        "third_party/mingw/lib/libmsvcrt.a",
    ):
        path = cangjie / relative
        if path.is_file():
            entries.append({
                "path": str(path.relative_to(cangjie)),
                "bytes": path.stat().st_size,
                "sha256": sha256_of(path),
            })
    return {
        "toolchainVersion": toolchain_version(root),
        # No host path. This file travels to another machine, and an absolute path from the
        # preparing host is both useless there and a disclosure of where it was prepared.
        "toolchainLayout": "unpack the bundle so that cangjie/bin/cjc.exe sits at its root",
        "compiler": entries,
        "note": (
            "Hashes let the receiving machine prove it is running the toolchain this bundle was "
            "prepared against. A mismatch invalidates the run, not just the bundle."
        ),
    }


def write_build_script(out_dir, scenarios):
    """A script the receiving machine runs, not prose telling it what to type.

    Batch only: the toolchain ships `envsetup.bat`, so a batch file needs nothing the bundle does
    not already contain. Each step stops the script, because a build failure followed by a fixture
    run would report a stale executable's result as if it were this run's.
    """
    lines = [
        "@echo off",
        "setlocal enabledelayedexpansion",
        "rem Real-window evidence run. Every step must succeed before the next one starts.",
        "",
        "rem The archive unpacks one directory, so every path below is relative to it rather than to",
        "rem this script's folder. Resolve it once and fail loudly if the layout is not what the",
        "rem bundle was packed as.",
        'set "BUNDLE=%~dp0cangjie-sdk-windows-amd64"',
        'if not exist "%BUNDLE%\\cangjie\\bin\\cjc.exe" (',
        "  echo BUNDLE_LAYOUT_UNEXPECTED %BUNDLE%\\cangjie\\bin\\cjc.exe",
        "  exit /b 2",
        ")",
        "",
        "rem 1. Toolchain environment. The bundle is self-contained, so no system install is used.",
        'call "%BUNDLE%\\cangjie\\envsetup.bat"',
        "if errorlevel 1 ( echo ENVSETUP_FAILED & exit /b 2 )",
        "",
        "rem 2. Strip macOS sidecar files. They are excluded when the bundle is packed, but a",
        "rem    receiver may re-pack or copy through a Mac, and a single ._*.cj beside a real source",
        "rem    file is enough to stall dependency scanning with no message until the error log is",
        "rem    read end to end.",
        'for /r "%BUNDLE%\\CangHui" %%f in (._*) do del /f /q "%%f" 2>nul',
        'if exist "%BUNDLE%\\CangHui\\.DS_Store" del /f /q "%BUNDLE%\\CangHui\\.DS_Store"',
        "",
        "rem 2. Record which compiler this is. The banner is printed, not parsed: it is evidence",
        "rem    for the receipt, and a parse that silently yields an empty string is worse than",
        "rem    a line a human reads.",
        "cjc --version",
        "if errorlevel 1 ( echo CJC_UNAVAILABLE & exit /b 2 )",
        "",
        "rem 3. Build the framework. First build on this compiler is itself a result.",
        'cd /d "%BUNDLE%\\CangHui"',
        "if errorlevel 1 ( echo FRAMEWORK_MISSING & exit /b 3 )",
        "cjpm build",
        "if errorlevel 1 ( echo BUILD_FAILED & exit /b 3 )",
        "",
        "rem 4. Build and run the window fixture.",
        'cd /d "%BUNDLE%\\CangHui\\tools\\release-fixtures\\window-evidence"',
        "if errorlevel 1 ( echo FIXTURE_MISSING & exit /b 4 )",
        "cjpm run",
        "if errorlevel 1 ( echo FIXTURE_FAILED & exit /b 4 )",
        "",
        "echo HANDOFF_RUN_COMPLETE",
        "endlocal",
    ]
    (out_dir / "run-window-evidence.bat").write_text("\r\n".join(lines) + "\r\n", encoding="utf-8")


def write_receipt_schema(out_dir, scenarios):
    """The receipt as a file to fill in, so a run cannot be reported from memory."""
    schema = {
        "platform": "windows-amd64",
        "toolchainVersion": "<from manifest.json>",
        "compilerSha256": "<verify manifest.json against the unpacked bundle>",
        "buildResult": "<ok | first error verbatim>",
        "fixtureResult": "<WINDOW_EVIDENCE_PASS | failing scenario names>",
        "scenarios": {name: "<pass|fail>" for name in scenarios},
        "artifactSha256": "<sha256 of the built executable>",
        "unavailable": ["<what could not be observed, named>"],
        "rollbackPoint": "<commit the run started from>",
        "note": (
            "A scenario that did not run is 'fail', not blank. A platform claim needs every field, "
            "and the unavailable list is part of the result rather than a footnote to it."
        ),
    }
    (out_dir / "receipt.json").write_text(
        json.dumps(schema, indent=2, sort_keys=True) + "\n", encoding="utf-8")


def write_bundle(out_dir, toolchain_root, repo_root, bundle_path):
    """Packs the toolchain and the framework sources into one archive.

    The sources go in whole, not just the fixture. The fixture's manifest depends on the framework
    by relative path (`../../..`), so a bundle holding only the fixture cannot build: the receiver
    would have an executable project whose dependency is a directory that is not there. Shipping
    the fixture without its dependency is the same mistake as shipping a manifest without a
    toolchain, one layer down.

    Build output, VCS metadata and the governor note are excluded: they are either regenerable, or
    belong to the preparing host rather than to the receiver.

    macOS sidecar files are excluded too, and this is not tidiness. `.DS_Store` and the AppleDouble
    `._*` companions are generated whenever a Mac touches a directory. Packing them puts
    `._chui.cj` next to `chui.cj`; the Cangjie compiler treats the sidecar as source, meets binary
    content, and stops making progress. A build from such a bundle hangs indefinitely at dependency
    scanning with no diagnostic until the full error output is read. That cost most of a day to
    diagnose once and is the reason this filter exists.
    """
    import tarfile

    def skip(info):
        """Returns None to drop an entry, or the entry unchanged to keep it.

        `tarfile` calls this with a TarInfo and expects a TarInfo (or None) back; returning a bool
        makes the caller fail on `info.isreg()`.
        """
        name = info.name
        base = name.rsplit("/", 1)[-1]
        if base.startswith("._") or base == ".DS_Store":
            return None
        if "/target/" in name or name.endswith("/target"):
            return None
        if "/.git/" in name or name.endswith("/.git"):
            return None
        if "/_helper/" in name or name.endswith("/_helper"):
            return None
        return info

    bundle_path.parent.mkdir(parents=True, exist_ok=True)
    with tarfile.open(bundle_path, "w:gz") as archive:
        archive.add(toolchain_root, arcname="cangjie-sdk-windows-amd64")
        archive.add(repo_root, arcname="cangjie-sdk-windows-amd64/CangHui", filter=skip)
    return {
        "bundle": str(bundle_path),
        "bytes": bundle_path.stat().st_size,
        "sha256": sha256_of(bundle_path),
    }


def fixture_scenarios(main_path):
    """Scenario names as the fixture declares them, in order.

    Read from the file rather than listed here: a hardcoded list starts lying the first time a
    scenario is renamed, and a receipt schema that names scenarios the fixture does not run is
    worse than one that names none.
    """
    import re
    text = main_path.read_text(encoding="utf-8", errors="replace")
    return re.findall(r'check\("([a-z0-9-]+)"', text)


def write_handoff(out_dir, manifest, repo_root, toolchain_root, scenarios):
    out_dir.mkdir(parents=True, exist_ok=True)
    (out_dir / "manifest.json").write_text(
        json.dumps(manifest, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    scenario_lines = "\n".join(f"      - {name}: <pass|fail>" for name in scenarios)

    steps = f"""# Windows real-window handoff

Nothing in this directory is platform evidence. It is the material a Windows host needs in order
to produce some.

## What is here

| File | What it is |
|---|---|
| `cangjie-sdk-windows-amd64.tar.gz` | The whole toolchain, packed. `cangjie\\bin\\cjc.exe`, `modules\\windows_x86_64_cjnative`, `third_party\\mingw\\lib`, `third_party\\llvm\\bin\\lld-link.exe` are all inside. |
| `manifest.json` | Sizes and hashes of the compiler, frontend, linker and one mingw archive. Verify the unpacked bundle against it before building. |
| `run-window-evidence.bat` | Runs every step below and stops at the first failure. Prefer it over typing the commands. |
| `receipt.json` | The receipt as a file to fill in from the transcript. |

## 1 · Unpack

Unpack the archive anywhere. It creates one directory:

    cangjie-sdk-windows-amd64\
      cangjie\\       <- the toolchain
      CangHui\\       <- the framework and the fixture

The script derives every path from its own location, so it does not matter where you put the
directory, only that the two subdirectories stay together.

## 2 · Run

    run-window-evidence.bat

It stops at the first failure with a named code (`BUNDLE_LAYOUT_UNEXPECTED`, `ENVSETUP_FAILED`,
`CJC_UNAVAILABLE`, `BUILD_FAILED`, `FIXTURE_FAILED`) rather than carrying on with a stale
executable.

The recorded toolchain version is {manifest["toolchainVersion"]}. This host develops on a newer
compiler, so the first `cjpm build` is the real test of whether the sources still compile on the
older one. If it fails, capture the first error verbatim: that is the finding, not a detour.

The fixture opens real windows and prints `WINDOW_EVIDENCE_PASS` only when every scenario passes.
A headless run, a compile success or a log written by hand is not a substitute.

## 3 · Fill in `receipt.json`

From the transcript, not from memory. The scenario keys are exactly the ones the fixture declares:

{scenario_lines}

A scenario that did not run is `fail`, not blank. A platform claim needs every field, and the
`unavailable` list is part of the result rather than a footnote to it.
"""
    (out_dir / "HANDOFF.md").write_text(steps, encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--toolchain", help="explicit Windows toolchain root")
    parser.add_argument("--out", default="target/windows-handoff", help="bundle output directory")
    parser.add_argument("--repo-root", default=".", help="CangHui repository root")
    parser.add_argument(
        "--no-archive", action="store_true",
        help="skip packing the toolchain (checks and scripts only; useful in CI)")
    args = parser.parse_args()

    repo_root = Path(args.repo_root).resolve()
    root = find_toolchain(args.toolchain)
    if root is None:
        print("no Windows toolchain found; pass --toolchain", file=sys.stderr)
        return 2

    ok = True
    ok &= inspect_toolchain(root)
    ok &= inspect_runtime(repo_root)
    ok &= inspect_fixture(repo_root)

    manifest = build_manifest(root, repo_root)
    main_path = repo_root / "tools" / "release-fixtures" / "window-evidence" / "src" / "main.cj"
    scenarios = fixture_scenarios(main_path) if main_path.is_file() else []
    out_dir = Path(args.out)
    write_handoff(out_dir, manifest, repo_root, root, scenarios)
    write_build_script(out_dir, scenarios)
    write_receipt_schema(out_dir, scenarios)
    if not args.no_archive:
        bundle = write_bundle(out_dir, root, repo_root, out_dir / "cangjie-sdk-windows-amd64.tar.gz")
        print(f"\\narchive {bundle['bytes']} bytes  sha256 {bundle['sha256']}")
    print(f"handoff written to {args.out}")
    print("this handoff is not platform evidence; the run on Windows is")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())

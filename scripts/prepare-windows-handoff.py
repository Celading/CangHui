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
        "toolchainRoot": str(root),
        "compiler": entries,
        "note": (
            "Hashes let the receiving machine prove it is running the toolchain this bundle was "
            "prepared against. A mismatch invalidates the run, not just the bundle."
        ),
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

## 1 · Toolchain

Copy this directory from the preparing machine:

    {toolchain_root}

It is self-contained: `cangjie\\bin\\cjc.exe`, `cangjie\\modules\\windows_x86_64_cjnative`,
`cangjie\\third_party\\mingw\\lib` and `cangjie\\third_party\\llvm\\bin\\lld-link.exe` are all inside it.
Verify the copy against `manifest.json` before building; a hash mismatch invalidates the run.

## 2 · Build

    cd CangHui
    cangjie\\runtime\\envsetup.bat
    set SDKROOT=
    cjpm build

The recorded toolchain version is {manifest["toolchainVersion"]}. This host develops on a newer
compiler, so the first build is the real test of whether the sources still compile on the older
one. If it fails, capture the first error verbatim: that is the finding.

## 3 · Fixture

    cd tools\\release-fixtures\\window-evidence
    cjpm run

The fixture opens real windows and prints `WINDOW_EVIDENCE_PASS` when all seven scenarios pass.
A headless run, a compile success or a log written by hand is not a substitute.

## 4 · Receipt

Fill this in from the transcript, not from memory:

    platform: windows-amd64
    toolchain-version: {manifest["toolchainVersion"]}
    compiler-sha256: <from manifest.json, verified on the receiving machine>
    build-result: <ok | first error verbatim>
    fixture-result: <WINDOW_EVIDENCE_PASS | failing scenario names>
    scenarios:
{scenario_lines}
    artifact-sha256: <sha256 of the built executable>
    unavailable: <what could not be observed, named>
    rollback-point: <commit the run started from>

A scenario that did not run is `fail`, not blank. A platform claim needs every line above, and the
set of `unavailable` lines is part of the result rather than a footnote to it.
"""
    (out_dir / "HANDOFF.md").write_text(steps, encoding="utf-8")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--toolchain", help="explicit Windows toolchain root")
    parser.add_argument("--out", default="target/windows-handoff", help="bundle output directory")
    parser.add_argument("--repo-root", default=".", help="CangHui repository root")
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
    write_handoff(Path(args.out), manifest, repo_root, root, scenarios)
    print(f"\\nbundle written to {args.out}")
    print("this bundle is not platform evidence; the run on Windows is")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())

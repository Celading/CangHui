#!/usr/bin/env python3
"""Verify the SDL supply recorded in `sdl/UPSTREAM.md` against the tracked artifacts.

The check is deliberately local and read-only: it hashes the tracked Windows
runtime DLLs, compares them with the recorded table, and reads the SDL release
marker embedded in the binaries. Untracked platform libraries are reported as
local state, never as supply.
"""
from __future__ import annotations

import argparse
import hashlib
import pathlib
import re
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
SUPPLY_DIR = ROOT / "sdl" / ".sdl3"
RECORD = ROOT / "sdl" / "UPSTREAM.md"

SDL3_VERSION = "3.4.12"
SDL3_REVISION = "f87239e71"
RELEASE_MARKER = re.compile(rb"SDL-release-(\d+\.\d+\.\d+)-\d+-g([0-9a-f]+)")
ROW = re.compile(r"^\|\s*`([^`]+)`\s*\|\s*([\d,]+)\s*\|\s*`([0-9a-f]{64})`\s*\|$")
PAIRS = (("SDL3.dll", "libSDL3.dll"), ("SDL3_ttf.dll", "libSDL3_ttf.dll"))
LOCAL_LIBRARIES = ("libSDL3.dylib", "libSDL3_ttf.dylib", "libSDL3.so", "libSDL3_ttf.so")


def tracked_runtime_files() -> list[str]:
    output = subprocess.run(
        ["git", "-C", str(ROOT), "ls-files", "sdl/.sdl3"],
        check=True,
        capture_output=True,
        text=True,
    ).stdout
    return [line for line in output.splitlines() if line]


def recorded_table() -> dict[str, tuple[int, str]]:
    rows: dict[str, tuple[int, str]] = {}
    for line in RECORD.read_text(encoding="utf-8").splitlines():
        match = ROW.match(line.strip())
        if match:
            name, size, digest = match.groups()
            rows[name] = (int(size.replace(",", "")), digest)
    return rows


def sha256(path: pathlib.Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def brew_version(formula: str) -> str | None:
    result = subprocess.run(["brew", "list", "--versions", formula],
                            capture_output=True, text=True, check=False)
    if result.returncode != 0:
        return None
    parts = result.stdout.split()
    return parts[1] if len(parts) > 1 else None


def dylib_install_name(path: pathlib.Path) -> str | None:
    result = subprocess.run(["otool", "-D", str(path)], capture_output=True, text=True, check=False)
    lines = [line.strip() for line in result.stdout.splitlines() if line.strip()]
    return lines[1] if len(lines) > 1 else None


def loaded_sdl_version(path: pathlib.Path) -> str | None:
    """Ask the pinned copy what version it is, instead of trusting its file name."""
    try:
        import ctypes
        library = ctypes.CDLL(str(path))
        value = library.SDL_GetVersion()
    except OSError:
        return None
    return f"{value // 1000000}.{(value // 1000) % 1000}.{value % 1000}"


def install_name_is_portable(name: str) -> bool:
    if name.startswith(("@rpath/", "@loader_path/", "@executable_path/")):
        return True
    try:
        pathlib.Path(name).resolve().relative_to(ROOT.resolve())
        return True
    except ValueError:
        return False


def release_marker(path: pathlib.Path) -> str | None:
    match = RELEASE_MARKER.search(path.read_bytes())
    if not match:
        return None
    return f"{match.group(1).decode()} @ {match.group(2).decode()}"


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--local", action="store_true",
                        help="also report untracked host libraries in sdl/.sdl3")
    args = parser.parse_args()

    failures: list[str] = []
    warnings: list[str] = []
    table = recorded_table()
    if not table:
        failures.append(f"{RECORD.relative_to(ROOT)}: no artifact table found")

    tracked = tracked_runtime_files()
    extra = [name for name in tracked if not name.endswith(".dll")]
    if extra:
        failures.append("tracked native artifacts outside the recorded DLL set: " + ", ".join(extra))
    for name in sorted(table):
        entry = f"sdl/.sdl3/{name}"
        if entry not in tracked:
            failures.append(f"{entry}: recorded but not tracked")

    for name, (size, digest) in sorted(table.items()):
        path = SUPPLY_DIR / name
        if not path.is_file():
            failures.append(f"{path.relative_to(ROOT)}: missing")
            continue
        actual_size = path.stat().st_size
        actual_digest = sha256(path)
        if actual_size != size:
            failures.append(f"{name}: size {actual_size} != recorded {size}")
        if actual_digest != digest:
            failures.append(f"{name}: sha256 {actual_digest} != recorded {digest}")
        marker = release_marker(path)
        if marker is None:
            warnings.append(f"{name}: no SDL release marker in binary (recorded by reference line only)")
            continue
        expected = f"{SDL3_VERSION} @ {SDL3_REVISION}"
        if marker != expected:
            failures.append(f"{name}: release marker {marker} != pinned {expected}")
        else:
            print(f"ok   {name}: {actual_size} bytes, {marker}")

    for left, right in PAIRS:
        if left in table and right in table and table[left][1] != table[right][1]:
            failures.append(f"{left} / {right}: recorded hashes differ but must be identical builds")

    if args.local:
        host_version = brew_version("sdl3")
        if host_version and host_version != SDL3_VERSION:
            warnings.append(f"Homebrew sdl3 is {host_version}, pinned supply is {SDL3_VERSION}; "
                            "re-running bootstrap-macos.sh would swap the macOS runtime")
        local_dylib = SUPPLY_DIR / "libSDL3.dylib"
        if local_dylib.exists():
            install_name = dylib_install_name(local_dylib)
            if install_name and not install_name_is_portable(install_name):
                warnings.append(f"libSDL3.dylib: install name '{install_name}' points outside the "
                                "repository, so binaries resolve the host copy at runtime instead of "
                                "the pinned one")
            runtime = loaded_sdl_version(local_dylib)
            if runtime is None:
                warnings.append("libSDL3.dylib: cannot query SDL_GetVersion from the pinned copy")
            elif runtime != SDL3_VERSION:
                warnings.append(f"libSDL3.dylib: pinned copy reports {runtime}, recorded {SDL3_VERSION}")
            else:
                print(f"ok   libSDL3.dylib: pinned copy reports {runtime}")
        image_dylib = next((SUPPLY_DIR / name for name in
                            ("libSDL3_image.dylib", "libSDL3_image.0.dylib")
                            if (SUPPLY_DIR / name).exists()), None)
        if image_dylib is None:
            warnings.append("libSDL3_image not supplied in sdl/.sdl3; JPEG/WebP decode reports "
                            "image-decoder-unavailable unless CANGHUI_SDL3_IMAGE is set")
        else:
            warnings.append(f"{image_dylib.name}: optional decoder supplied (untracked); "
                            "verify it links the same SDL3 instance before claiming decode support")
        for name in LOCAL_LIBRARIES:
            path = SUPPLY_DIR / name
            if not path.exists():
                continue
            marker = release_marker(path)
            if marker is None:
                warnings.append(f"{name}: local artifact carries no release marker")
            elif "SDL3_ttf" not in name and marker != f"{SDL3_VERSION} @ {SDL3_REVISION}":
                warnings.append(f"{name}: local runtime is {marker}, pinned supply is "
                                f"{SDL3_VERSION} @ {SDL3_REVISION}; re-running bootstrap can drift it")
            else:
                warnings.append(f"{name}: local artifact {marker} (untracked, not supply)")

    for warning in warnings:
        print(f"warn {warning}")
    for failure in failures:
        print(f"FAIL {failure}")
    if failures:
        return 1
    print(f"verified {len(table)} tracked SDL artifacts against {RECORD.relative_to(ROOT)}")
    return 0


if __name__ == "__main__":
    sys.exit(main())

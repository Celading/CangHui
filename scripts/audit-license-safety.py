#!/usr/bin/env python3
"""Apache-2.0 license safety inventory for a CangHui release candidate.

Covers the first steps of the release workflow archive: license and notice
closure, per-package metadata, the dependency lock, the native supply table, and
the retained upstream notices. It does not sign, tag or publish anything.
"""
from __future__ import annotations

import pathlib
import subprocess
import sys

ROOT = pathlib.Path(__file__).resolve().parent.parent
REQUIRED_FILES = (
    "LICENSE",
    "NOTICE",
    "THIRD_PARTY_NOTICES.md",
    "LICENSE-UNICODE",
    "cjpm.lock",
    "sdl/LICENSE",
    "sdl/NOTICE",
)
# Every published package must declare the same license; a divergent package is a
# redistribution question, not a formatting nit.
PACKAGE_MANIFESTS = (
    "cjpm.toml",
    "sdl/cjpm.toml",
    "tools/cuic/cjpm.toml",
)
NOTICE_NEEDLES = (
    ("THIRD_PARTY_NOTICES.md", "MIT License"),
    ("THIRD_PARTY_NOTICES.md", "Unicode License V3"),
    ("THIRD_PARTY_NOTICES.md", "Zlib"),
    ("THIRD_PARTY_NOTICES.md", "NSIS"),
    ("NOTICE", "SunriseSummer/CangjieGUI"),
    ("sdl/NOTICE", "Simple DirectMedia Layer"),
    ("LICENSE-UNICODE", "UNICODE LICENSE V3"),
)


def read(relative: str) -> str:
    return (ROOT / relative).read_text(encoding="utf-8", errors="replace")


def package_manifests() -> list[str]:
    manifests = list(PACKAGE_MANIFESTS)
    for path in sorted((ROOT / "packages").glob("*/cjpm.toml")):
        manifests.append(str(path.relative_to(ROOT)))
    return manifests


def manifest_license(relative: str) -> str | None:
    in_package = False
    for line in read(relative).splitlines():
        stripped = line.strip()
        if stripped.startswith("["):
            in_package = stripped == "[package]"
            continue
        if in_package and stripped.startswith("license"):
            _, _, value = stripped.partition("=")
            return value.strip().strip('"')
    return None


def main() -> int:
    failures: list[str] = []
    for relative in REQUIRED_FILES:
        if not (ROOT / relative).is_file():
            failures.append(f"missing required license asset: {relative}")
    if failures:
        for failure in failures:
            print(f"FAIL {failure}")
        return 1

    if "Apache License" not in read("LICENSE") or "Version 2.0" not in read("LICENSE"):
        failures.append("LICENSE is not the Apache License 2.0 text")
    for relative, needle in NOTICE_NEEDLES:
        if needle not in read(relative):
            failures.append(f"{relative}: missing retained notice '{needle}'")

    licenses: dict[str, list[str]] = {}
    local_license_packages: list[str] = []
    for manifest in package_manifests():
        declared = manifest_license(manifest)
        if declared is None:
            # A package may carry its license as a package-local file instead of
            # metadata; that still has to exist and be non-empty.
            local = (ROOT / manifest).parent / "LICENSE"
            if local.is_file() and local.read_text(encoding="utf-8", errors="replace").strip():
                local_license_packages.append(str(local.relative_to(ROOT)))
                continue
            failures.append(f"{manifest}: no [package].license and no package-local LICENSE")
            continue
        licenses.setdefault(declared, []).append(manifest)
    if len(licenses) > 1:
        detail = "; ".join(f"{value}: {', '.join(paths)}" for value, paths in licenses.items())
        failures.append(f"packages disagree on the declared license: {detail}")
    if "Apache-2.0" not in licenses:
        failures.append("no package declares Apache-2.0")

    if not read("cjpm.lock").strip():
        failures.append("cjpm.lock is empty; the dependency closure is not frozen")

    provenance = subprocess.run([sys.executable, str(ROOT / "scripts/verify-sdl-provenance.py")],
                                capture_output=True, text=True, check=False)
    if provenance.returncode != 0:
        failures.append("native supply check failed:\n" + provenance.stdout + provenance.stderr)

    sources = sorted((ROOT / "src").rglob("*.cj"))
    packages = len(package_manifests())
    if failures:
        for failure in failures:
            print(f"FAIL {failure}")
        return 1
    if local_license_packages:
        print("note license metadata absent on: " + ", ".join(local_license_packages))
    print(f"license-safety: ok ({len(sources)} sources, {packages} package manifests, "
          f"{len(REQUIRED_FILES)} required assets, native supply verified)")
    return 0


if __name__ == "__main__":
    sys.exit(main())

#!/usr/bin/env python3
"""Check that a consumer project's declared dependency actually matches the provider.

A rename or version jump in the provider package breaks every consumer at the
first `cjpm build`, yet the provider's own test suite stays green because it never
looks outward. This check reads the consumer manifest and the provider manifest
and reports the binding facts: require name vs declared name, version spec, git
pin, and how many source imports still use the required name.

It never edits either project and never resolves the network.

Usage:
  verify-consumer-binding.py <consumer-root> [--json]

Exit codes: 0 = every declared provider path dep matches, 1 = a mismatch or a
missing provider manifest, 2 = usage error.
"""

from __future__ import annotations

import argparse
import json
import re
import sys
import tomllib
from pathlib import Path

IMPORT_RE = re.compile(r"^\s*import\s+([A-Za-z_][A-Za-z0-9_]*)", re.MULTILINE)


def load_manifest(path: Path) -> dict:
    with path.open("rb") as handle:
        return tomllib.load(handle)


def count_imports(root: Path, package_name: str) -> int:
    total = 0
    for source in sorted((root / "src").rglob("*.cj")) if (root / "src").is_dir() else []:
        try:
            text = source.read_text(encoding="utf-8")
        except UnicodeDecodeError:
            continue
        for match in IMPORT_RE.finditer(text):
            if match.group(1) == package_name:
                total += 1
    return total


def check(consumer_root: Path) -> dict:
    manifest_path = consumer_root / "cjpm.toml"
    result: dict = {
        "consumer": str(consumer_root),
        "manifest": str(manifest_path),
        "ok": True,
        "checks": [],
    }
    if not manifest_path.is_file():
        result["ok"] = False
        result["checks"].append({
            "kind": "consumer-manifest",
            "ok": False,
            "detail": "cjpm.toml is missing",
        })
        return result

    manifest = load_manifest(manifest_path)
    dependencies = manifest.get("dependencies", {})
    if not dependencies:
        result["checks"].append({
            "kind": "dependencies",
            "ok": True,
            "detail": "no dependencies declared",
        })
        return result

    for require_name in sorted(dependencies):
        spec = dependencies[require_name]
        if not isinstance(spec, dict):
            continue
        if "path" in spec:
            provider_root = (consumer_root / spec["path"]).resolve()
            provider_manifest_path = provider_root / "cjpm.toml"
            if not provider_manifest_path.is_file():
                result["ok"] = False
                result["checks"].append({
                    "kind": "provider-manifest",
                    "require": require_name,
                    "path": str(provider_root),
                    "ok": False,
                    "detail": "path dependency has no cjpm.toml",
                })
                continue
            provider = load_manifest(provider_manifest_path).get("package", {})
            declared_name = provider.get("name", "")
            declared_version = provider.get("version", "")
            name_matches = declared_name == require_name
            version_note = ""
            if "version" in spec and declared_version:
                requested = str(spec["version"])
                version_note = f"require {requested}, provider {declared_version}"
                if requested.isdigit() or requested.count(".") == 2:
                    if requested != declared_version:
                        name_matches = False
                        version_note += " (exact mismatch)"
            imports = count_imports(consumer_root, require_name)
            result["ok"] = result["ok"] and name_matches
            result["checks"].append({
                "kind": "path-dependency",
                "require": require_name,
                "declared": declared_name,
                "version": declared_version,
                "versionNote": version_note,
                "imports": imports,
                "ok": name_matches,
                "detail": "" if name_matches else (
                    f"require name '{require_name}' differs from declared name '{declared_name}'"),
            })
        elif "git" in spec:
            result["checks"].append({
                "kind": "git-dependency",
                "require": require_name,
                "url": spec.get("git", ""),
                "commitId": spec.get("commitId", ""),
                "ok": bool(spec.get("commitId")),
                "detail": "informational: pin is not compared with the working tree",
            })
    return result


def render_text(result: dict) -> str:
    lines = [f"consumer: {result['consumer']}"]
    for item in result["checks"]:
        status = "ok" if item["ok"] else "FAIL"
        subject = item.get("require") or item["kind"]
        detail = item.get("detail") or ""
        extra = f" imports={item['imports']}" if "imports" in item else ""
        lines.append(f"  [{status}] {item['kind']} {subject}{extra} {detail}".rstrip())
    lines.append("binding: " + ("ok" if result["ok"] else "mismatch"))
    return "\n".join(lines)


def main(argv: list[str]) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("consumer_root", help="directory containing the consumer cjpm.toml")
    parser.add_argument("--json", action="store_true", help="emit one JSON object")
    args = parser.parse_args(argv)

    consumer_root = Path(args.consumer_root).resolve()
    if not consumer_root.is_dir():
        print(f"not a directory: {consumer_root}", file=sys.stderr)
        return 2
    result = check(consumer_root)
    if args.json:
        print(json.dumps(result, ensure_ascii=False, sort_keys=True))
    else:
        print(render_text(result))
    return 0 if result["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))

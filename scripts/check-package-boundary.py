#!/usr/bin/env python3
"""Check that the package boundary is what the documentation claims.

The rule this gate protects is a direction, not a set of names: `chui` is the provider-neutral
core, and an optional package may depend on it, never the other way round. A product that wanted
a visual module could otherwise pull glass, a compute backend or a symbol set into every consumer,
and nothing in the build would object — the dependency would simply resolve.

The check reads manifests rather than prose, so a package that quietly gains a core dependency
fails here even if its documentation still says the right thing.
"""

import argparse
import json
import re
import sys
from pathlib import Path

CORE = "chui"

# Optional packages and what the export list calls them. `optional` is a promise to the consumer:
# installing the core never installs these.
PACKAGES = {
    "packages/style-liquid-glass": {
        "name": "canghui_style_liquid_glass",
        "kind": "optional-visual",
        "label": "optional and experimental until owner acceptance",
    },
    "packages/scene3d-bgfx": {
        "name": "canghui_scene3d_bgfx",
        "kind": "optional-backend",
        "label": "optional compute/render backend",
    },
    "packages/kit": {
        "name": "canghui_kit",
        "kind": "module-host",
        "label": "design-system and control composition",
    },
    "packages/gallery-components": {
        "name": "canghui_gallery_components",
        "kind": "optional-gallery",
        "label": "optional gallery components",
        # A gallery is an aggregate by definition: it composes the symbol packages rather than
        # re-implementing them. Marking it `aggregate` records that its dependencies are the point,
        # so the independence rule below does not mistake composition for leakage.
        "aggregate": True,
    },
    "packages/symbol-ant": {"name": "canghui_symbol_ant", "kind": "optional-symbols", "label": "symbol set"},
    "packages/symbol-arco": {"name": "canghui_symbol_arco", "kind": "optional-symbols", "label": "symbol set"},
    "packages/symbol-material": {
        "name": "canghui_symbol_material", "kind": "optional-symbols", "label": "symbol set"
    },
}

DEP = re.compile(r"^\s*(?P<name>[A-Za-z0-9_\-]+)\s*=\s*\{[^}]*path\s*=\s*\"(?P<path>[^\"]+)\"")


def manifest_dependencies(path: Path):
    deps = {}
    table = None
    for raw in path.read_text(encoding="utf-8").splitlines():
        line = raw.split("#", 1)[0].rstrip()
        if not line.strip():
            continue
        header = re.match(r"^\s*\[([^\]]+)\]", line)
        if header:
            table = header.group(1).strip()
            continue
        if table != "dependencies":
            continue
        match = DEP.match(line)
        if match:
            deps[match.group("name")] = match.group("path")
    return deps


def package_name(path: Path):
    for raw in path.read_text(encoding="utf-8").splitlines():
        match = re.match(r"^\s*name\s*=\s*\"([^\"]+)\"", raw)
        if match:
            return match.group(1)
    return None


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", default=".", help="crate root")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()

    root = Path(args.root).resolve()
    core_manifest = root / "cjpm.toml"
    if not core_manifest.is_file():
        print(f"no core manifest at {core_manifest}", file=sys.stderr)
        return 1

    findings = []
    graph = {}

    core_deps = manifest_dependencies(core_manifest)
    core_name = package_name(core_manifest)
    graph[core_name] = sorted(core_deps)

    # 1. The core must not depend on an optional package. This is the whole boundary.
    optional_names = {meta["name"] for meta in PACKAGES.values()}
    for dep in core_deps:
        if dep in optional_names:
            findings.append(
                f"core package '{core_name}' depends on optional package '{dep}'; "
                "an optional module may depend on the core, never the reverse")

    # 2. Each declared optional package must exist, name itself as declared, and resolve its core
    #    dependency by path.
    for relative, meta in PACKAGES.items():
        manifest = root / relative / "cjpm.toml"
        if not manifest.is_file():
            findings.append(f"{relative}: declared optional package has no manifest")
            continue
        actual = package_name(manifest)
        if actual != meta["name"]:
            findings.append(f"{relative}: package is named '{actual}', expected '{meta['name']}'")
        deps = manifest_dependencies(manifest)
        graph[actual] = sorted(deps)
        if CORE not in deps:
            findings.append(f"{relative}: does not depend on the core package '{CORE}'")
        for dep in deps:
            if dep in optional_names and dep != actual and not meta.get("aggregate"):
                findings.append(
                    f"{relative}: optional package '{actual}' depends on another optional "
                    f"package '{dep}', so it is not independently installable")

    # 3. Core sources must not import an optional package by module path.
    optional_modules = {"canghui_style_liquid_glass", "canghui_scene3d_bgfx", "canghui_kit",
                        "canghui_gallery_components", "canghui_symbol_ant", "canghui_symbol_arco",
                        "canghui_symbol_material"}
    for source in (root / "src").rglob("*.cj"):
        text = source.read_text(encoding="utf-8")
        for module in optional_modules:
            if re.search(r"^\s*import\s+" + re.escape(module) + r"\b", text, re.MULTILINE):
                findings.append(
                    f"{source.relative_to(root)}: core source imports optional package '{module}'")

    report = {
        "core": core_name,
        "graph": graph,
        "packages": {k: v for k, v in PACKAGES.items()},
        "findings": findings,
    }

    if args.json:
        print(json.dumps(report, indent=2, ensure_ascii=False))
    else:
        print(f"core: {core_name}")
        for relative, meta in PACKAGES.items():
            print(f"  {meta['kind']:20} {relative} -> {meta['name']}")
        if findings:
            print("\npackage boundary violations:", file=sys.stderr)
            for finding in findings:
                print(f"  - {finding}", file=sys.stderr)

    if findings:
        return 1
    if not args.json:
        print("\npackage boundary: every optional package depends on the core, never the reverse")
    return 0


if __name__ == "__main__":
    sys.exit(main())

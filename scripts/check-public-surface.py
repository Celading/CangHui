#!/usr/bin/env python3
"""Public-surface checks that need no governance material.

Links, version mirrors and manual skill frontmatter are product-owned facts, so this check
runs anywhere the repository is checked out. Trace policy (host paths, governance names,
internal ids) belongs to the project-set governance layer and is enforced by
scripts/audit-public-surface.py when that material is available.
"""
from __future__ import annotations

import re
import sys
from pathlib import Path
from urllib.parse import unquote

TEXT_ENCODINGS = ("utf-8", "utf-8-sig")
LINK_PATTERN = re.compile(r"!?\[[^\]]*\]\(([^)]+)\)")
TEXT_SUFFIXES = {".md", ".cj", ".toml", ".json", ".yaml", ".yml", ".sh", ".py"}
IGNORED_PARTS = {".git", "target", "vendor"}


def read_text(path: Path) -> str:
    for encoding in TEXT_ENCODINGS:
        try:
            return path.read_text(encoding=encoding)
        except UnicodeDecodeError:
            continue
    raise UnicodeDecodeError("utf-8", b"", 0, 1, f"cannot decode {path}")


def text_files(root: Path) -> list[Path]:
    return sorted(
        path for path in root.rglob("*")
        if path.is_file() and path.suffix.lower() in TEXT_SUFFIXES
        and not any(part in IGNORED_PARTS for part in path.relative_to(root).parts)
    )


def markdown_files(root: Path) -> list[Path]:
    return [path for path in text_files(root) if path.suffix.lower() == ".md"]


def audit_markdown_links(root: Path, errors: list[str]) -> None:
    for path in markdown_files(root):
        text = read_text(path)
        relative = path.relative_to(root)
        for match in LINK_PATTERN.finditer(text):
            target = match.group(1).strip()
            if target.startswith("<") and ">" in target:
                target = target[1:target.index(">")]
            elif " \"" in target:
                target = target.split(" \"", 1)[0]
            if (not target or target.startswith("#") or target.startswith("/") or
                    re.match(r"^[A-Za-z][A-Za-z0-9+.-]*:", target)):
                continue
            local = unquote(target.split("#", 1)[0].split("?", 1)[0])
            if not local:
                continue
            resolved = (path.parent / local).resolve()
            line = text.count("\n", 0, match.start()) + 1
            try:
                resolved.relative_to(root)
            except ValueError:
                errors.append(f"{relative}:{line}: local link escapes repository: {target}")
                continue
            if not resolved.exists():
                errors.append(f"{relative}:{line}: missing local link target: {target}")


def toml_package_value(path: Path, key: str) -> str:
    in_package = False
    for line in read_text(path).splitlines():
        stripped = line.strip()
        if stripped.startswith("["):
            in_package = stripped == "[package]"
            continue
        if in_package:
            match = re.fullmatch(rf"{re.escape(key)}\s*=\s*\"([^\"]+)\"", stripped)
            if match:
                return match.group(1)
    raise ValueError(f"missing [package].{key} in {path}")


def require_text(path: Path, needle: str, errors: list[str], label: str) -> None:
    if not path.is_file() or needle not in read_text(path):
        errors.append(f"{path.name}: missing {label}: {needle}")


def audit_version_and_identity(root: Path, errors: list[str]) -> None:
    try:
        version = toml_package_value(root / "cjpm.toml", "version")
        package = toml_package_value(root / "cjpm.toml", "name")
    except (OSError, ValueError) as error:
        errors.append(f"cjpm.toml: {error}")
        return
    if package != "chui":
        errors.append(f"cjpm.toml: root package must be chui, found {package}")

    require_text(root / "README.md", f"version-{version}-", errors, "version badge")
    require_text(root / "README.zh-CN.md", f"version-{version}-", errors, "version badge")
    require_text(root / "manual/index.md", f"`{version}`", errors, "manual version")
    require_text(root / "manual/CHANGELOG.md", f"## {version} ", errors,
                 "current changelog heading")
    try:
        cli_version = toml_package_value(root / "tools/cuic/cjpm.toml", "version")
    except (OSError, ValueError) as error:
        errors.append(f"tools/cuic/cjpm.toml: {error}")
        return
    require_text(root / "tools/cuic/src/main.cj", f'let VERSION = "{cli_version}"',
                 errors, "CLI runtime version")
    require_text(root / "tools/cuic/src/harmony_provider_pack.cj",
                 f'let HARMONY_FRAMEWORK_VERSION = "{version}"', errors,
                 "provider framework version")
    require_text(root / "platform/harmony/provider/canghui-harmony-provider-contract.env",
                 f"frameworkVersion={version}\n", errors, "provider contract version")

    for retired in (root / "contracts/canghui-capability-matrix.json",
                    root / "contracts/canghui-arkui-component-matrix.json"):
        if retired.exists():
            errors.append(f"{retired.relative_to(root)}: internal governance matrix must not be public")
    if (root / "docs").exists():
        errors.append("docs/: retired public documentation root must not return; use manual/")

    symbol = root / "src/symbol/symbol.cj"
    expected = f'SymbolProviderSource("CangHui", "built-in", "{version}"'
    if not symbol.is_file() or expected not in read_text(symbol):
        errors.append("src/symbol/symbol.cj: built-in provider version does not match cjpm.toml")

    if not (root / "src/chui.cj").is_file() or not (root / "manual/api/chui").is_dir():
        errors.append("public chui source/API roots are missing")
    if (root / "manual/api/cui").exists():
        errors.append("manual/api/cui remains as a live public package root")


def audit_skills(root: Path, errors: list[str]) -> None:
    skill_files = sorted((root / "manual/skills").glob("*/SKILL.md"))
    if not skill_files:
        errors.append("manual skills: no SKILL.md files found")
        return
    for skill_file in skill_files:
        skill_root = skill_file.parent
        text = read_text(skill_file)
        label = f"manual skill {skill_root.name}"
        if not text.startswith("---\n"):
            errors.append(f"{label}: YAML frontmatter is missing")
            continue
        end = text.find("\n---\n", 4)
        if end < 0:
            errors.append(f"{label}: YAML frontmatter is not closed")
            continue
        frontmatter = text[4:end]
        name = re.search(r"^name:\s*([^\s]+)\s*$", frontmatter, re.MULTILINE)
        description = re.search(r"^description:\s*(.+)$", frontmatter, re.MULTILINE)
        if not name or name.group(1) != skill_root.name:
            errors.append(f"{label}: name must match its directory")
        if not description or len(description.group(1).strip()) < 40:
            errors.append(f"{label}: description must state a discriminating use case")


def main(argv: list[str] | None = None) -> int:
    args = list(sys.argv[1:] if argv is None else argv)
    root = Path(args[0]).resolve() if args else Path.cwd().resolve()
    if not (root / "cjpm.toml").is_file() or not (root / "manual").is_dir():
        print(f"error: not a member repository root: {root}", file=sys.stderr)
        return 2
    errors: list[str] = []
    audit_markdown_links(root, errors)
    audit_version_and_identity(root, errors)
    audit_skills(root, errors)
    if errors:
        print("public-surface checks failed:", file=sys.stderr)
        for error in errors:
            print(f"- {error}", file=sys.stderr)
        return 1
    print("public-surface checks passed")
    return 0


if __name__ == "__main__":
    sys.exit(main())

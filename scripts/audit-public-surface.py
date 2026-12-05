#!/usr/bin/env python3
"""Run the public-surface audit: product checks here, trace policy from governance.

Links, version mirrors and skill frontmatter are product facts and always run. The trace
policy (host-local paths, governance names, internal ids) belongs to the project-set
governance layer; it runs from `CANGKUI_GOVERNANCE_ROOT` when that material is present.

Usage:
  python3 scripts/audit-public-surface.py [ROOT]
  python3 scripts/audit-public-surface.py --allow-missing-policy   # hosted CI lane

Exit codes: 0 pass (or policy explicitly skipped), 1 failure, 2 missing governance material
when `--require-policy` is in effect (the release gate passes it).
"""
from __future__ import annotations

import argparse
import importlib.util
import os
import pathlib
import sys

sys.dont_write_bytecode = True

GOVERNANCE_ENV = "CANGKUI_GOVERNANCE_ROOT"
# Governance policy is owned by the Cangku root. It must not be copied into the member.
POLICY_TOOLS = (
    pathlib.Path("_" + "helper") / "tools" / "canghui_public_surface.py",
    pathlib.Path("tools") / "canghui_public_surface.py",
)


def load_module(path: pathlib.Path, name: str):
    spec = importlib.util.spec_from_file_location(name, path)
    if spec is None or spec.loader is None:
        raise ImportError(f"cannot load {path}")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    return module


def policy_tool() -> pathlib.Path | None:
    root = os.environ.get(GOVERNANCE_ENV)
    if not root:
        return None
    governance_root = pathlib.Path(root).expanduser()
    for relative in POLICY_TOOLS:
        candidate = governance_root / relative
        if candidate.is_file():
            return candidate
    return None


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Audit the public surface")
    parser.add_argument("root", nargs="?", help="member repository root")
    parser.add_argument("--require-policy", action="store_true",
                        help="fail when the governance trace policy is unavailable")
    parser.add_argument("--allow-missing-policy", action="store_true",
                        help="record the missing policy and continue (hosted CI lane)")
    args = parser.parse_args(argv)

    here = pathlib.Path(__file__).resolve().parent
    member = pathlib.Path(args.root).resolve() if args.root else here.parent
    product = load_module(here / "check-public-surface.py", "member_public_surface")
    result = product.main([str(member)])

    tool = policy_tool()
    if tool is None:
        message = (f"trace-policy: not-run (governance material missing; set {GOVERNANCE_ENV}); "
                   f"host paths, governance names and internal ids were NOT checked")
        if args.require_policy:
            print(f"failure: {message}", file=sys.stderr)
            return 2
        print(f"skip: {message}")
        return result

    policy = load_module(tool, "governance_public_surface")
    policy_result = policy.main([str(member)])
    return 0 if result == 0 and policy_result == 0 else 1


if __name__ == "__main__":
    sys.exit(main())

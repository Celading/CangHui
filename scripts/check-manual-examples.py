#!/usr/bin/env python3
"""Compile every documentation example that claims to be compilable.

A fenced block marked `verify` in the manual asserts that its contents compile against the public
facade. Nothing enforced that claim, so the markers accumulated without proof: a page could change
an API and its "verified" example would keep saying `verify` while no longer building.

This gate turns the claim into a check. It extracts each marked block, writes it as a standalone
package next to the crate, and compiles it with the same SDK the library builds with.

Exit codes: 0 when every example compiles, 1 when any fails, 2 when none were found (a manual with
no verifiable examples is a regression, not a pass).

Classification of code fences, as the ticket requires:
  ```cangjie verify   an example that must compile on its own       -> compiled here
  ```cangjie          contextual, illustrative or signature-only    -> not compiled
  ```cangjie noverify an example known not to compile, with a reason -> not compiled
"""

import argparse
import json
import os
import re
import shutil
import subprocess
import sys
import tempfile
from dataclasses import dataclass, field
from pathlib import Path

FENCE = re.compile(r"^```cangjie(?P<flags>[^\n]*)\n(?P<body>.*?)^```\s*$", re.MULTILINE | re.DOTALL)


@dataclass
class Example:
    path: Path
    index: int
    line: int
    body: str
    flags: list = field(default_factory=list)

    @property
    def ident(self) -> str:
        return f"{self.path.as_posix()}#{self.index + 1}"


def classify(flags: str):
    words = [w for w in flags.strip().split() if w]
    if "verify" in words:
        return "verify"
    if "noverify" in words:
        return "noverify"
    return "context"


def scan(root: Path):
    examples, counts = [], {"verify": 0, "noverify": 0, "context": 0}
    for path in sorted(root.rglob("*.md")):
        text = path.read_text(encoding="utf-8")
        for i, match in enumerate(FENCE.finditer(text)):
            kind = classify(match.group("flags"))
            counts[kind] += 1
            if kind != "verify":
                continue
            line = text.count("\n", 0, match.start()) + 1
            examples.append(Example(path.relative_to(root), i, line, match.group("body")))
    return examples, counts


def build_one(example: Example, crate: Path, workroot: Path, timeout: int):
    """Compile one example in its own directory.

    Isolation is required, not merely tidy: `cjpm` insists every file under `src/` declares the same
    package name, so N examples cannot share one package, and it does not compile a subdirectory as
    a package at all. A shared-workspace version of this gate was tried and reported 128/128 passing
    while compiling none of them.

    The example is placed in a fresh package that depends on the crate under test by path, so it
    can only use the public facade. A package that reaches into internals fails here, which is the
    point: the manual documents the public surface.
    """
    work = Path(tempfile.mkdtemp(prefix="docexample-", dir=workroot))
    try:
        src = work / "src"
        src.mkdir(parents=True)
        (work / "cjpm.toml").write_text(
            "[package]\n"
            'name = "docexample"\n'
            'version = "0.1.0"\n'
            'cjc-version = "1.0.5"\n'
            'output-type = "executable"\n'
            "\n[dependencies]\n"
            f'chui = {{ path = "{crate.as_posix()}" }}\n',
            encoding="utf-8",
        )
        (src / "main.cj").write_text(example.body, encoding="utf-8")
        env = dict(os.environ)
        env.setdefault("SDKROOT", subprocess.run(
            ["xcrun", "--show-sdk-path"], capture_output=True, text=True).stdout.strip())
        proc = subprocess.run(
            ["cjpm", "build", "-j", "1"],
            cwd=work, capture_output=True, text=True, timeout=timeout, env=env,
        )
        return proc.returncode == 0, (proc.stdout + proc.stderr)
    except subprocess.TimeoutExpired:
        return None, f"timed out after {timeout}s"
    finally:
        shutil.rmtree(work, ignore_errors=True)




def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--manual", default="manual", help="manual root to scan")
    parser.add_argument("--crate", default=".", help="crate the examples compile against")
    parser.add_argument("--timeout", type=int, default=300, help="per-example build timeout")
    parser.add_argument("--json", action="store_true", help="emit a machine-readable summary")
    parser.add_argument("--limit", type=int, default=0, help="check at most N examples")
    args = parser.parse_args()

    manual = Path(args.manual).resolve()
    crate = Path(args.crate).resolve()
    examples, counts = scan(manual)

    total = sum(counts.values())
    if not examples:
        print(f"no verifiable examples found across {total} code blocks: "
              "the manual makes no checkable claim, which is a regression", file=sys.stderr)
        return 2

    if args.limit:
        examples = examples[: args.limit]

    workroot = Path(tempfile.mkdtemp(prefix="docexamples-"))
    failed = {}
    try:
        for n, example in enumerate(examples, 1):
            ok, output = build_one(example, crate, workroot, args.timeout)
            label, outcome = ("ok", "passed") if ok is True else (
                ("TIMEOUT", "timed-out") if ok is None else ("FAIL", "failed"))
            print(f"[{n}/{len(examples)}] {label:7} {example.ident}", flush=True)
            if outcome != "passed":
                failed[example.ident] = (outcome, output)
    finally:
        shutil.rmtree(workroot, ignore_errors=True)
    failures = [(e, failed[e.ident][1]) for e in examples if e.ident in failed]
    timed_out = [e for e in examples if e.ident in failed and failed[e.ident][0] == "timed-out"]

    summary = {
        "blocks_total": total,
        "verify": counts["verify"],
        "noverify": counts["noverify"],
        "context": counts["context"],
        "checked": len(examples),
        "passed": len(examples) - len(failures),
        "failed": len(failures) - len(timed_out),
        "timed_out": len(timed_out),
        "failures": [{"example": e.ident, "output": o[-4000:]} for e, o in failures],
    }

    if args.json:
        print(json.dumps(summary, indent=2, ensure_ascii=False))
    else:
        print(f"\nblocks={total} verify={counts['verify']} noverify={counts['noverify']} "
              f"context={counts['context']}")
        print(f"checked={len(examples)} passed={summary['passed']} "
              f"failed={summary['failed']} timed_out={summary['timed_out']}")
        if timed_out:
            print("timed-out examples are inconclusive, not broken: rerun with the machine idle")

    if summary["failed"] > 0:
        print("\nthe following examples claim to compile and do not:", file=sys.stderr)
        for example, output in failures[:10]:
            if example in timed_out:
                continue
            print(f"\n--- {example.ident} ---\n{output[-2000:]}", file=sys.stderr)
        return 1
    if timed_out:
        # Inconclusive is not green: the caller must know the run did not answer.
        return 3
    return 0


if __name__ == "__main__":
    sys.exit(main())

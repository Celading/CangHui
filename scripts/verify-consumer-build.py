#!/usr/bin/env python3
"""Build a real downstream consumer and fail when it no longer compiles.

The framework's own suite cannot see a consumer. A facade export that disappears, a
package that renames, or a public type that changes shape all leave `cjpm test` green and
only break at the consumer's first build. This check closes that hole: it runs a
consumer's own build entry and turns a downstream break into a red lane.

Two facts are checked, and the second one is the load-bearing part:

  * the consumer declares `chui` as a **path** dependency that resolves to this exact
    repository, so the build consumes the working tree and not a frozen copy;
  * the consumer's build entry exits zero.

A git-pinned consumer cannot prove anything about this tree, so it is reported as
`pinned` and never counts as a live pass. Consumers are declared by a host-local
manifest (paths belong to the operator's machine, not to this repository):

  [[consumer]]
  id = "example"
  root = "/path/to/consumer"                 # must contain cjpm.toml
  command = ["cjpm", "build", "-j", "1"]     # the consumer's documented entry
  timeout = 1800                             # optional, seconds
  [consumer.env]                             # optional, extra environment
  CANGJIE_STDX_PATH = "/path/to/stdx-shim"

The manifest is looked for in this order, so a machine that already configures the
governance root for the public-surface policy gets this gate without a second setting:

  1. `--manifest FILE`
  2. `$CANGHUI_CONSUMER_MANIFEST`
  3. `$CANGKUI_GOVERNANCE_ROOT/docs/CangHui/consumers.toml`

Usage:
  verify-consumer-build.py [--manifest FILE] [--json]
  verify-consumer-build.py --require-consumer

Exit codes: 0 = every configured consumer is live and built, 1 = a consumer broke or the
manifest is unusable, 2 = usage error, 3 = no consumer configured (only with
`--require-consumer`, which turns the missing input into a failure).
"""
from __future__ import annotations

import argparse
import json
import os
import pathlib
import subprocess
import sys
import tomllib

ROOT = pathlib.Path(__file__).resolve().parent.parent
PROVIDER = "chui"
GOVERNANCE_ENV = "CANGKUI_GOVERNANCE_ROOT"
MANIFEST_ENV = "CANGHUI_CONSUMER_MANIFEST"
# Where a machine that already sets the governance root for the public-surface policy
# keeps its consumer manifest. Paths stay in the governance tree, never in this repository.
GOVERNANCE_MANIFEST = pathlib.Path("docs") / "CangHui" / "consumers.toml"


class ManifestError(Exception):
    """The manifest cannot be read or does not describe a usable consumer."""


def default_manifest() -> pathlib.Path | None:
    """Resolve the manifest without asking the operator to configure this twice."""
    for candidate in (os.environ.get(MANIFEST_ENV),
                      _governance_candidate()):
        if candidate:
            return pathlib.Path(candidate)
    return None


def _governance_candidate() -> str | None:
    root = os.environ.get(GOVERNANCE_ENV)
    if not root:
        return None
    return str(pathlib.Path(root).expanduser() / GOVERNANCE_MANIFEST)


def load_manifest(path: pathlib.Path) -> list[dict]:
    if not path.is_file():
        raise ManifestError(f"consumer manifest is missing: {path}")
    try:
        with path.open("rb") as handle:
            data = tomllib.load(handle)
    except (OSError, tomllib.TOMLDecodeError) as error:
        raise ManifestError(f"consumer manifest is unreadable: {error}") from error
    consumers = data.get("consumer")
    if not isinstance(consumers, list) or not consumers:
        raise ManifestError("manifest declares no [[consumer]] entry")
    return consumers


def chui_dependency(consumer_root: pathlib.Path) -> dict:
    """Return the consumer's declared `chui` dependency, or raise."""
    manifest = consumer_root / "cjpm.toml"
    if not manifest.is_file():
        raise ManifestError(f"{consumer_root} has no cjpm.toml")
    try:
        with manifest.open("rb") as handle:
            data = tomllib.load(handle)
    except (OSError, tomllib.TOMLDecodeError) as error:
        raise ManifestError(f"{consumer_root}/cjpm.toml is unreadable: {error}") from error
    dependencies = data.get("dependencies", {})
    spec = dependencies.get(PROVIDER) if isinstance(dependencies, dict) else None
    if not isinstance(spec, dict):
        raise ManifestError(f"{consumer_root} does not declare a {PROVIDER} dependency")
    return spec


def binding(consumer_root: pathlib.Path) -> tuple[str, str]:
    """Classify how the consumer consumes this provider: live, pinned, or wrong."""
    spec = chui_dependency(consumer_root)
    if "path" in spec:
        resolved = (consumer_root / str(spec["path"])).resolve()
        if resolved == ROOT:
            return "live", str(resolved)
        return "wrong-source", str(resolved)
    if "git" in spec:
        commit = str(spec.get("commitId", ""))
        return "pinned", f"{spec['git']}@{commit or 'unresolved'}"
    return "wrong-source", "dependency declares neither path nor git"


def env_for(entry: dict) -> dict:
    extra = entry.get("env")
    if extra is None:
        return dict(os.environ)
    if not isinstance(extra, dict):
        raise ManifestError(f"consumer {entry.get('id', '?')}: env must be a table")
    environment = dict(os.environ)
    for key, value in extra.items():
        if not isinstance(key, str) or not isinstance(value, str):
            raise ManifestError(f"consumer {entry.get('id', '?')}: env must map strings to strings")
        environment[key] = os.path.expandvars(os.path.expanduser(value))
    return environment


def run_consumer(entry: dict) -> dict:
    identifier = str(entry.get("id") or "").strip()
    if not identifier:
        raise ManifestError("a consumer entry has no id")
    raw_root = entry.get("root")
    if not isinstance(raw_root, str) or not raw_root.strip():
        raise ManifestError(f"consumer {identifier}: root must be a path")
    consumer_root = pathlib.Path(os.path.expandvars(os.path.expanduser(raw_root)))
    if not consumer_root.is_dir():
        # A configured consumer that vanished is a broken gate input, not a pass.
        raise ManifestError(f"consumer {identifier}: root does not exist: {consumer_root}")
    command = entry.get("command")
    if not isinstance(command, list) or not command or not all(isinstance(c, str) for c in command):
        raise ManifestError(f"consumer {identifier}: command must be a non-empty string array")
    timeout = entry.get("timeout", 1800)
    if not isinstance(timeout, int) or timeout <= 0:
        raise ManifestError(f"consumer {identifier}: timeout must be a positive integer")

    mode, source = binding(consumer_root)
    record: dict = {
        "id": identifier,
        "root": str(consumer_root),
        "command": command,
        "binding": mode,
        "source": source,
        "ok": False,
        "built": False,
    }
    if mode == "pinned":
        # It builds a frozen commit; a pass here would say nothing about this tree.
        record["detail"] = ("consumer pins a git commit instead of this working tree; "
                            "a build result cannot prove the live facade")
        return record
    if mode == "wrong-source":
        record["detail"] = f"consumer does not consume this repository ({source})"
        return record

    environment = env_for(entry)
    record["startedFrom"] = str(ROOT)
    try:
        completed = subprocess.run(
            command, cwd=consumer_root, env=environment, text=True,
            capture_output=True, timeout=timeout)
    except subprocess.TimeoutExpired:
        record["detail"] = f"build entry exceeded {timeout}s"
        return record
    except OSError as error:
        record["detail"] = f"build entry could not start: {error}"
        return record

    record["exit"] = completed.returncode
    record["built"] = completed.returncode == 0
    record["ok"] = completed.returncode == 0
    output = (completed.stdout or "") + (completed.stderr or "")
    record["logTail"] = [line for line in output.strip().splitlines()[-12:]]
    if not record["ok"]:
        record["detail"] = f"consumer build failed with exit {completed.returncode}"
    return record


def verify(manifest: pathlib.Path) -> dict:
    consumers = load_manifest(manifest)
    records = [run_consumer(entry) for entry in consumers]
    live = [r for r in records if r["binding"] == "live"]
    result = {
        "ok": bool(live) and all(r["ok"] for r in live),
        "provider": PROVIDER,
        "root": str(ROOT),
        "manifest": str(manifest),
        "consumers": records,
        "liveConsumers": len(live),
    }
    if not live:
        result["detail"] = "no configured consumer consumes this working tree"
    return result


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Build a downstream consumer of this framework")
    parser.add_argument("--manifest", type=pathlib.Path, default=None,
                        help="host-local consumer manifest (default: $CANGHUI_CONSUMER_MANIFEST "
                             f"or ${GOVERNANCE_ENV}/{GOVERNANCE_MANIFEST})")
    parser.add_argument("--json", action="store_true", help="machine-readable result")
    parser.add_argument("--require-consumer", action="store_true",
                        help="fail when no consumer is configured instead of recording a skip")
    args = parser.parse_args(argv)

    if args.manifest is None:
        args.manifest = default_manifest()

    if not args.manifest:
        message = (f"no consumer manifest: pass --manifest, set {MANIFEST_ENV} or "
                   f"{GOVERNANCE_ENV}; downstream compilation was NOT checked")
        if args.require_consumer:
            print(f"failure: {message}", file=sys.stderr)
            return 3
        print(f"skip: {message}")
        return 0

    try:
        result = verify(pathlib.Path(args.manifest))
    except ManifestError as error:
        print(f"failure: {error}", file=sys.stderr)
        return 1

    if args.json:
        print(json.dumps(result, indent=2))
    else:
        for record in result["consumers"]:
            state = "pass" if record["ok"] else record["binding"]
            print(f"{state:12s} {record['id']:24s} {record.get('detail', '')}".rstrip())
            for line in record.get("logTail", []) if not record["ok"] else []:
                print(f"{'':12s} | {line}")
        print(f"consumers: live={result['liveConsumers']} of {len(result['consumers'])}"
              f" | ok={str(result['ok']).lower()}")
    return 0 if result["ok"] else 1


if __name__ == "__main__":
    sys.exit(main())

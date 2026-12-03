#!/usr/bin/env python3
"""Build every optional package independently and classify declared native supply."""
from __future__ import annotations

import argparse
import json
import os
import pathlib
import subprocess
import tempfile


ROOT = pathlib.Path(__file__).resolve().parent.parent
NATIVE_ENV = "CANGHUI_SCENE3D_BGFX_MACOS_NATIVE_DIR"


def discover_packages(root: pathlib.Path) -> list[str]:
    """Return every source-owned package manifest in stable path order."""
    packages_root = root / "packages"
    return [
        manifest.parent.relative_to(root).as_posix()
        for manifest in sorted(packages_root.glob("*/cjpm.toml"))
    ]


def fixture_packages() -> list[tuple[str, str]]:
    """Exercise discovery and both failure classes in an isolated source copy."""
    with tempfile.TemporaryDirectory(prefix="canghui-packages-fixture-") as temporary:
        fixture = pathlib.Path(temporary) / "repo"
        (fixture / "packages" / "ok").mkdir(parents=True)
        (fixture / "packages" / "missing").mkdir(parents=True)
        (fixture / "packages" / "broken").mkdir(parents=True)
        (fixture / "packages" / "ok" / "cjpm.toml").write_text(
            '[package]\nname="fixture_only_ok"\nversion="0.1.0"\n'
            'cjc-version="1.0.5"\noutput-type="static"\n'
        )
        (fixture / "packages" / "ok" / "src").mkdir()
        (fixture / "packages" / "ok" / "src" / "main.cj").write_text(
            'package fixture_only_ok\n'
        )
        (fixture / "packages" / "missing" / "cjpm.toml").write_text(
            '[package]\nname="fixture_only_missing"\nversion="0.1.0"\n'
            'cjc-version="1.0.5"\noutput-type="static"\n'
        )
        (fixture / "packages" / "broken" / "cjpm.toml").write_text(
            '[package]\nname="fixture_only_broken"\nversion="0.1.0"\n'
            'cjc-version="1.0.5"\noutput-type="static"\n'
        )
        (fixture / "packages" / "broken" / "src").mkdir()
        (fixture / "packages" / "broken" / "src" / "main.cj").write_text(
            'package fixture_only_broken\n\npublic func main(): Unit { }\n'
        )
        discovered = discover_packages(fixture)
        if discovered != ["packages/broken", "packages/missing", "packages/ok"]:
            raise ValueError("fixture discovery did not find every package manifest")
        ok = build_one(fixture, "packages/ok", fixture / "target")
        missing = build_one(fixture, "packages/missing", fixture / "target")
        broken = build_one(fixture, "packages/broken", fixture / "target")
        return [
            ("ok", ok["state"]),
            ("missing", missing["state"]),
            ("broken", broken["state"]),
        ]


def build_one(root: pathlib.Path, relative: str, target: pathlib.Path,
              timeout_seconds: int = 180) -> dict:
    package = root / relative
    record = {"package": relative, "state": "failed", "exit": None}
    if not (package / "cjpm.toml").is_file():
        record["detail"] = "missing cjpm.toml"
        return record
    try:
        result = subprocess.run(
            ["cjpm", "build", "-j", "1",
             "--target-dir", str(target / relative.replace("/", "-"))],
            cwd=package,
            text=True,
            capture_output=True,
            timeout=timeout_seconds,
        )
    except subprocess.TimeoutExpired as error:
        stdout = error.stdout.decode(errors="replace") if isinstance(error.stdout, bytes) else (error.stdout or "")
        stderr = error.stderr.decode(errors="replace") if isinstance(error.stderr, bytes) else (error.stderr or "")
        output = stdout + stderr
        record.update({
            "state": "timeout",
            "detail": f"cjpm build exceeded {timeout_seconds}s",
            "logTail": output.strip().splitlines()[-20:],
        })
        return record
    output = (result.stdout or "") + (result.stderr or "")
    record["exit"] = result.returncode
    record["logTail"] = output.strip().splitlines()[-20:]
    if result.returncode == 0:
        record["state"] = "ok"
        return record
    required = ("canghui_embedded_metal_host", "bgfx", "bimg", "bx")
    if relative == "packages/scene3d-bgfx" and not os.environ.get(NATIVE_ENV):
        if all(name in output for name in required):
            record["state"] = "requires-native-supply"
            record["detail"] = f"set {NATIVE_ENV} to a directory containing all four native libraries"
            return record
    record["detail"] = "independent package build failed"
    return record


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=pathlib.Path, default=ROOT)
    parser.add_argument("--target-root", type=pathlib.Path)
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()
    root = args.root.resolve()
    packages_to_build = discover_packages(root)
    if not packages_to_build:
        print("package independence: no package manifests found", file=sys.stderr)
        return 1
    with tempfile.TemporaryDirectory(prefix="canghui-packages-") as temporary:
        targets = args.target_root or pathlib.Path(temporary)
        packages = [build_one(root, relative, targets) for relative in packages_to_build]
    fixture = fixture_packages()
    counts = {state: sum(item["state"] == state for item in packages)
              for state in ("ok", "requires-native-supply", "failed", "timeout")}
    fixture_by_name = dict(fixture)
    fixture_ok = (fixture_by_name.get("ok") == "ok" and
                  fixture_by_name.get("missing") == "failed" and
                  fixture_by_name.get("broken") == "failed")
    report = {
        "schema": "canghui.package-independence.v0",
        "ok": counts["failed"] == 0 and counts["timeout"] == 0 and fixture_ok,
        "total": len(packages),
        "okCount": counts["ok"],
        "nativeSupplyBlockedCount": counts["requires-native-supply"],
        "failedCount": counts["failed"],
        "timeoutCount": counts["timeout"],
        "fixture": {
            "validPackage": fixture_by_name.get("ok"),
            "missingSource": fixture_by_name.get("missing"),
            "brokenSource": fixture_by_name.get("broken"),
            "passed": fixture_ok,
        },
        "concurrency": 1,
        "packageTimeoutSeconds": 180,
        "packages": packages,
    }
    if args.json:
        print(json.dumps(report, indent=2, ensure_ascii=False))
    else:
        for item in packages:
            print(f"{item['state']:24} {item['package']}")
        print(f"package independence: ok={counts['ok']} "
              f"native-blocked={counts['requires-native-supply']} "
              f"failed={counts['failed']} timeout={counts['timeout']}")
        for item in packages:
            if item["state"] in ("failed", "timeout"):
                print(f"failure: {item['package']}: {item.get('detail', '')}")
        print(f"package-independence fixture: passed={fixture_ok} "
              f"valid={fixture_by_name.get('ok')} "
              f"missing={fixture_by_name.get('missing')} "
              f"broken={fixture_by_name.get('broken')}")
    return 0 if report["ok"] else 1


if __name__ == "__main__":
    raise SystemExit(main())

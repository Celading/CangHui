#!/usr/bin/env python3
"""Compose and check the CangHui release version.

`cjpm.toml` can only carry a bare `x.y.z` version: cjpm rejects a semver pre-release string
(measured; see manual/reference/version-policy.md). The stage, the static/nightly channel and
the timestamped detail therefore live in `version-channel.toml` and are composed here.

    <line version>-<stage>.<channel>.<YYMMDDhhmmss>
    26.0.0-preview.static.261118022222
    26.0.0-preview.nightly.261118022222

Read-only: this script never writes a file and never touches git.
"""
from __future__ import annotations

import argparse
import json
import pathlib
import re
import sys
import tomllib

CHANNELS = ("static", "nightly")
STAGES = ("preview", "stable")
STAMP_RE = re.compile(r"^\d{12}$")
COMPOSED_RE = re.compile(
    r"^(?P<core>\d+\.\d+\.\d+)-(?P<stage>[a-z]+)\.(?P<channel>[a-z]+)\.(?P<stamp>\d{12})$"
)


class DeclarationError(Exception):
    """The declaration or an argument is unusable."""


def load_release(root: pathlib.Path) -> dict:
    path = root / "version-channel.toml"
    if not path.is_file():
        raise DeclarationError(f"{path.name} is missing")
    with path.open("rb") as handle:
        data = tomllib.load(handle)
    release = data.get("release")
    if not isinstance(release, dict):
        raise DeclarationError("version-channel.toml has no [release] table")
    return release


def package_version(root: pathlib.Path) -> str:
    path = root / "cjpm.toml"
    with path.open("rb") as handle:
        data = tomllib.load(handle)
    version = data.get("package", {}).get("version")
    if not isinstance(version, str):
        raise DeclarationError("cjpm.toml has no [package].version")
    return version


def validate_stamp(stamp: str) -> str:
    if not STAMP_RE.match(stamp):
        raise DeclarationError(f"stamp {stamp!r} must be 12 digits (YYMMDDhhmmss)")
    # Calendar check without importing datetime semantics into the format itself.
    month = int(stamp[2:4])
    day = int(stamp[4:6])
    hour = int(stamp[6:8])
    minute = int(stamp[8:10])
    second = int(stamp[10:12])
    if not 1 <= month <= 12:
        raise DeclarationError(f"stamp {stamp!r} has month {month}")
    if not 1 <= day <= 31:
        raise DeclarationError(f"stamp {stamp!r} has day {day}")
    if not (0 <= hour <= 23 and 0 <= minute <= 59 and 0 <= second <= 59):
        raise DeclarationError(f"stamp {stamp!r} has an out-of-range time field")
    return stamp


def compose(root: pathlib.Path, channel: str | None = None, stamp: str | None = None) -> str:
    release = load_release(root)
    stage = release.get("stage")
    declared_channel = release.get("channel")
    use_channel = channel or declared_channel
    if use_channel not in CHANNELS:
        raise DeclarationError(f"channel {use_channel!r} is not one of {CHANNELS}")
    if stage not in STAGES:
        raise DeclarationError(f"stage {stage!r} is not one of {STAGES}")
    use_stamp = stamp if stamp is not None else (release.get("stamp") or "")
    if not use_stamp:
        raise DeclarationError(
            "no stamp: pass --stamp YYMMDDhhmmss or record the freeze stamp in version-channel.toml"
        )
    validate_stamp(use_stamp)
    core = package_version(root)
    return f"{core}-{stage}.{use_channel}.{use_stamp}"


def describe(version: str) -> dict:
    match = COMPOSED_RE.match(version)
    if not match:
        raise DeclarationError(
            f"{version!r} is not '<x.y.z>-<stage>.<static|nightly>.<YYMMDDhhmmss>'"
        )
    if match.group("channel") not in CHANNELS:
        raise DeclarationError(f"channel {match.group('channel')!r} is not one of {CHANNELS}")
    if match.group("stage") not in STAGES:
        raise DeclarationError(f"stage {match.group('stage')!r} is not one of {STAGES}")
    validate_stamp(match.group("stamp"))
    return {
        "version": version,
        "core": match.group("core"),
        "stage": match.group("stage"),
        "channel": match.group("channel"),
        "stamp": match.group("stamp"),
    }


def check(root: pathlib.Path) -> list[str]:
    """Return every declaration problem; an empty list means the tree is consistent."""
    errors: list[str] = []
    try:
        release = load_release(root)
    except DeclarationError as exc:
        return [str(exc)]
    try:
        core = package_version(root)
    except DeclarationError as exc:
        return [str(exc)]

    line = release.get("line")
    if not isinstance(line, str) or not line.isdigit():
        errors.append(f"version-channel.toml: line {line!r} must be a digit string")
    elif not core.startswith(f"{line}."):
        errors.append(
            f"version-channel.toml: line {line!r} does not match cjpm.toml version {core!r}"
        )

    stage = release.get("stage")
    if stage not in STAGES:
        errors.append(f"version-channel.toml: stage {stage!r} is not one of {STAGES}")

    channel = release.get("channel")
    if channel not in CHANNELS:
        errors.append(f"version-channel.toml: channel {channel!r} is not one of {CHANNELS}")

    stamp = release.get("stamp", "")
    if not isinstance(stamp, str):
        errors.append("version-channel.toml: stamp must be a string")
    elif stamp:
        try:
            validate_stamp(stamp)
        except DeclarationError as exc:
            errors.append(str(exc))
        else:
            # Only round-trip the composed version when the declaration itself is usable;
            # otherwise the same defect would be reported twice.
            if not errors:
                try:
                    describe(compose(root))
                except DeclarationError as exc:
                    errors.append(f"composed version does not parse back: {exc}")
    return errors


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser(description="Compose and check the CangHui release version")
    parser.add_argument("--root", default=".", help="member root (default: current directory)")
    parser.add_argument("--channel", choices=CHANNELS, help="override the declared channel")
    parser.add_argument("--stamp", help="override the declared stamp (YYMMDDhhmmss)")
    parser.add_argument("--compose", action="store_true", help="print the composed release version")
    parser.add_argument("--describe", metavar="VERSION", help="classify a composed version")
    parser.add_argument("--check", action="store_true", help="gate the declaration")
    parser.add_argument("--json", action="store_true", help="print JSON")
    args = parser.parse_args(argv)

    root = pathlib.Path(args.root).resolve()
    try:
        if args.describe:
            detail = describe(args.describe)
            print(json.dumps(detail, ensure_ascii=False) if args.json else
                  f"{detail['version']}: core={detail['core']} stage={detail['stage']} "
                  f"channel={detail['channel']} stamp={detail['stamp']}")
            return 0
        if args.check:
            errors = check(root)
            if args.json:
                print(json.dumps({"ok": not errors, "errors": errors}, ensure_ascii=False))
            elif errors:
                for error in errors:
                    print(f"fail {error}", file=sys.stderr)
            else:
                release = load_release(root)
                print(f"ok   version-channel: line {release['line']} / {release['stage']} / "
                      f"{release['channel']} / stamp {release.get('stamp') or '<none>'}")
            return 0 if not errors else 1
        if args.compose:
            print(compose(root, args.channel, args.stamp))
            return 0
    except DeclarationError as exc:
        print(f"error {exc}", file=sys.stderr)
        return 2
    parser.print_help()
    return 2


if __name__ == "__main__":
    raise SystemExit(main())

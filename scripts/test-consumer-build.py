#!/usr/bin/env python3
"""Fixture tests for scripts/verify-consumer-build.py.

Every case builds a throwaway consumer in a temporary directory and points it at this
repository as a path dependency. Nothing here reads a real consumer, and no fixture runs a
real Cangjie build: the fake entry is a shell command, so the test proves the gate's
control flow (binding classification, red on failure, skip on no consumer), not Cangjie.
"""

from __future__ import annotations

import importlib.util
import json
import os
import pathlib
import tempfile
import textwrap
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
SPEC = importlib.util.spec_from_file_location(
    "verify_consumer_build", ROOT / "scripts" / "verify-consumer-build.py")
VCB = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(VCB)


def write(path: pathlib.Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(textwrap.dedent(text).lstrip(), encoding="utf-8")


class Fixture:
    """One throwaway consumer rooted beside a manifest that names it."""

    def __init__(self, scratch: pathlib.Path, dependency: str, command: list[str]) -> None:
        self.root = scratch / "consumer"
        self.root.mkdir(parents=True, exist_ok=True)
        write(self.root / "cjpm.toml",
              "[package]\nname = \"fixture\"\nversion = \"0.1.0\"\n\n"
              f"[dependencies]\n{dependency}\n")
        self.manifest = scratch / "consumers.toml"
        steps = json.dumps(command)
        write(self.manifest,
              f'[[consumer]]\nid = "fixture"\nroot = "{self.root}"\ncommand = {steps}\n')


class LiveBinding(unittest.TestCase):
    def test_path_dependency_on_this_repository_is_live(self):
        with tempfile.TemporaryDirectory() as scratch:
            scratch = pathlib.Path(scratch)
            fixture = Fixture(scratch, f'chui = {{ path = "{ROOT}" }}', ["true"])
            result = VCB.verify(fixture.manifest)
            self.assertEqual(result["consumers"][0]["binding"], "live")
            self.assertTrue(result["ok"], result)
            self.assertTrue(result["consumers"][0]["built"])

    def test_path_dependency_on_another_copy_is_not_live(self):
        with tempfile.TemporaryDirectory() as scratch:
            scratch = pathlib.Path(scratch)
            other = scratch / "elsewhere"
            other.mkdir()
            fixture = Fixture(scratch / "a", f'chui = {{ path = "{other}" }}', ["true"])
            result = VCB.verify(fixture.manifest)
            record = result["consumers"][0]
            self.assertEqual(record["binding"], "wrong-source")
            self.assertFalse(record["ok"])
            self.assertFalse(result["ok"])


class RedOnBreakage(unittest.TestCase):
    def test_a_failing_build_entry_turns_the_gate_red(self):
        with tempfile.TemporaryDirectory() as scratch:
            scratch = pathlib.Path(scratch)
            fixture = Fixture(scratch, f'chui = {{ path = "{ROOT}" }}',
                              ["sh", "-c", "echo 'error: cannot find SymbolName' >&2; exit 1"])
            result = VCB.verify(fixture.manifest)
            record = result["consumers"][0]
            self.assertFalse(record["ok"])
            self.assertEqual(record["exit"], 1)
            self.assertFalse(result["ok"])
            self.assertTrue(any("cannot find SymbolName" in line
                                for line in record["logTail"]),
                            "the consumer's own error must survive into the record")

    def test_a_missing_consumer_root_is_a_broken_input_not_a_pass(self):
        with tempfile.TemporaryDirectory() as scratch:
            scratch = pathlib.Path(scratch)
            manifest = scratch / "consumers.toml"
            write(manifest,
                  '[[consumer]]\nid = "gone"\n'
                  f'root = "{scratch / "no-such-dir"}"\ncommand = ["true"]\n')
            with self.assertRaises(VCB.ManifestError):
                VCB.verify(manifest)

    def test_an_unreadable_manifest_raises(self):
        with tempfile.TemporaryDirectory() as scratch:
            scratch = pathlib.Path(scratch)
            write(scratch / "consumers.toml", "[[consumer]\nid = \"broken\"\n")
            with self.assertRaises(VCB.ManifestError):
                VCB.verify(scratch / "consumers.toml")

    def test_a_consumer_entry_without_a_command_is_rejected(self):
        with tempfile.TemporaryDirectory() as scratch:
            scratch = pathlib.Path(scratch)
            fixture = Fixture(scratch, f'chui = {{ path = "{ROOT}" }}', [])
            write(fixture.manifest,
                  f'[[consumer]]\nid = "fixture"\nroot = "{fixture.root}"\ncommand = []\n')
            with self.assertRaises(VCB.ManifestError):
                VCB.verify(fixture.manifest)


class PinnedNeverCountsAsLive(unittest.TestCase):
    def test_a_git_pin_is_recorded_but_not_a_pass(self):
        with tempfile.TemporaryDirectory() as scratch:
            scratch = pathlib.Path(scratch)
            fixture = Fixture(
                scratch,
                'chui = { git = "https://example.invalid/framework.git", '
                'commitId = "0123456789abcdef0123456789abcdef01234567" }',
                ["true"])
            result = VCB.verify(fixture.manifest)
            record = result["consumers"][0]
            self.assertEqual(record["binding"], "pinned")
            self.assertFalse(record["ok"])
            self.assertFalse(record["built"], "a pinned consumer must not run a build")
            self.assertFalse(result["ok"])
            self.assertIn("0123456789abcdef", record["source"])

    def test_a_pinned_consumer_does_not_mask_a_live_one(self):
        with tempfile.TemporaryDirectory() as scratch:
            scratch = pathlib.Path(scratch)
            live = Fixture(scratch / "live", f'chui = {{ path = "{ROOT}" }}', ["true"])
            pinned = Fixture(
                scratch / "pinned",
                'chui = { git = "https://example.invalid/framework.git", '
                'commitId = "0123456789abcdef0123456789abcdef01234567" }',
                ["false"])
            write(live.manifest,
                  f'[[consumer]]\nid = "live"\nroot = "{live.root}"\ncommand = ["true"]\n\n'
                  f'[[consumer]]\nid = "pinned"\nroot = "{pinned.root}"\ncommand = ["false"]\n')
            result = VCB.verify(live.manifest)
            by_id = {record["id"]: record for record in result["consumers"]}
            self.assertTrue(by_id["live"]["ok"])
            self.assertFalse(by_id["pinned"]["ok"])
            self.assertEqual(result["liveConsumers"], 1)
            self.assertTrue(result["ok"], "the live consumer's pass must stand on its own")


class NoConsumerConfigured(unittest.TestCase):
    """The resolution order must not read the operator's real manifest by accident."""

    def setUp(self) -> None:
        self.kept = {name: os.environ.pop(name, None)
                     for name in (VCB.MANIFEST_ENV, VCB.GOVERNANCE_ENV)}

    def tearDown(self) -> None:
        for name, value in self.kept.items():
            if value is not None:
                os.environ[name] = value

    def test_a_named_but_missing_manifest_is_a_broken_input(self):
        self.assertEqual(VCB.main(["--manifest", "/nonexistent/consumers.toml"]), 1)

    def test_an_absent_manifest_skips_without_require(self):
        self.assertEqual(VCB.main([]), 0)

    def test_require_consumer_turns_a_skip_into_a_failure(self):
        self.assertEqual(VCB.main(["--require-consumer"]), 3)

    def test_the_governance_root_is_used_when_no_variable_names_a_manifest(self):
        with tempfile.TemporaryDirectory() as scratch:
            scratch = pathlib.Path(scratch)
            fixture = Fixture(scratch, f'chui = {{ path = "{ROOT}" }}', ["true"])
            hosted = scratch / "governance" / VCB.GOVERNANCE_MANIFEST
            hosted.parent.mkdir(parents=True, exist_ok=True)
            hosted.write_text(fixture.manifest.read_text(), encoding="utf-8")
            os.environ[VCB.GOVERNANCE_ENV] = str(scratch / "governance")
            try:
                self.assertEqual(VCB.default_manifest(), hosted)
                self.assertEqual(VCB.main([]), 0)
            finally:
                del os.environ[VCB.GOVERNANCE_ENV]

    def test_the_explicit_variable_wins_over_the_governance_root(self):
        with tempfile.TemporaryDirectory() as scratch:
            scratch = pathlib.Path(scratch)
            explicit = scratch / "explicit.toml"
            explicit.write_text("", encoding="utf-8")
            os.environ[VCB.GOVERNANCE_ENV] = str(scratch / "governance")
            os.environ[VCB.MANIFEST_ENV] = str(explicit)
            try:
                self.assertEqual(VCB.default_manifest(), explicit)
            finally:
                del os.environ[VCB.GOVERNANCE_ENV]
                del os.environ[VCB.MANIFEST_ENV]


class EnvironmentPassthrough(unittest.TestCase):
    def test_env_reaches_the_build_entry(self):
        with tempfile.TemporaryDirectory() as scratch:
            scratch = pathlib.Path(scratch)
            fixture = Fixture(
                scratch, f'chui = {{ path = "{ROOT}" }}',
                ["sh", "-c", "test \"$CANGHUI_FIXTURE_TOKEN\" = expected"])
            write(fixture.manifest,
                  f'[[consumer]]\nid = "fixture"\nroot = "{fixture.root}"\n'
                  'command = ["sh", "-c", "test \\"$CANGHUI_FIXTURE_TOKEN\\" = expected"]\n'
                  '[consumer.env]\nCANGHUI_FIXTURE_TOKEN = "expected"\n')
            result = VCB.verify(fixture.manifest)
            self.assertTrue(result["consumers"][0]["ok"], result)


if __name__ == "__main__":
    unittest.main()

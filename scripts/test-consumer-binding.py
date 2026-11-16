#!/usr/bin/env python3
"""Fixture tests for scripts/verify-consumer-binding.py.

Every case builds a throwaway consumer/provider pair in a temporary directory;
nothing in the repository is read as a fixture.
"""

from __future__ import annotations

import json
import subprocess
import sys
import tempfile
import textwrap
import unittest
from pathlib import Path

SCRIPT = Path(__file__).with_name("verify-consumer-binding.py")


def write(path: Path, text: str) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(textwrap.dedent(text).lstrip(), encoding="utf-8")


def run(consumer: Path) -> tuple[int, dict]:
    completed = subprocess.run(
        [sys.executable, "-I", str(SCRIPT), str(consumer), "--json"],
        capture_output=True,
        text=True,
    )
    payload = json.loads(completed.stdout) if completed.stdout.strip() else {}
    return completed.returncode, payload


class ConsumerBindingTest(unittest.TestCase):
    def setUp(self) -> None:
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)

    def tearDown(self) -> None:
        self.tmp.cleanup()

    def provider(self, name: str = "chui", version: str = "0.18.0") -> Path:
        root = self.root / "provider"
        write(root / "cjpm.toml", f"""
            [package]
            name = "{name}"
            version = "{version}"
        """)
        write(root / "src" / "lib.cj", "package chui\n")
        return root

    def consumer(self, dependency: str, imports: str = "chui") -> Path:
        root = self.root / "consumer"
        write(root / "cjpm.toml", f"""
            [package]
            name = "consumer"
            version = "0.1.0"

            [dependencies]
            {dependency}
        """)
        write(root / "src" / "main.cj", f"import {imports}.{{App}}\n")
        return root

    def test_matching_name_passes(self) -> None:
        self.provider()
        consumer = self.consumer('chui = { path = "../provider" }')
        code, payload = run(consumer)
        self.assertEqual(code, 0)
        self.assertTrue(payload["ok"])
        self.assertEqual(payload["checks"][0]["imports"], 1)

    def test_renamed_require_fails_and_reports_imports(self) -> None:
        self.provider()
        consumer = self.consumer('cui = { path = "../provider" }', imports="cui")
        code, payload = run(consumer)
        self.assertEqual(code, 1)
        self.assertFalse(payload["ok"])
        self.assertEqual(payload["checks"][0]["declared"], "chui")
        self.assertEqual(payload["checks"][0]["imports"], 1)

    def test_missing_provider_manifest_fails(self) -> None:
        consumer = self.consumer('chui = { path = "../nowhere" }')
        code, payload = run(consumer)
        self.assertEqual(code, 1)
        self.assertEqual(payload["checks"][0]["kind"], "provider-manifest")

    def test_git_pin_is_informational(self) -> None:
        consumer = self.consumer(
            'chui = { git = "https://example.invalid/CangHui.git", commitId = "abc123" }')
        code, payload = run(consumer)
        self.assertEqual(code, 0)
        self.assertEqual(payload["checks"][0]["kind"], "git-dependency")
        self.assertEqual(payload["checks"][0]["commitId"], "abc123")


if __name__ == "__main__":
    unittest.main()

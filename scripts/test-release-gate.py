#!/usr/bin/env python3
"""Fixture tests for the pure gate predicates in scripts/release-gate.py.

Command checks are not executed here: they are the repository's own CI steps and
would duplicate `scripts/ci.sh`. These cases pin the decisions that are easy to
get wrong — a missing platform row must stay missing, and an owner receipt without
a revision must not count as approval.
"""

from __future__ import annotations

import importlib.util
import tempfile
import unittest
from pathlib import Path

SCRIPT = Path(__file__).with_name("release-gate.py")
SPEC = importlib.util.spec_from_file_location("release_gate", SCRIPT)
assert SPEC and SPEC.loader
release_gate = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(release_gate)


class ReleaseGateTest(unittest.TestCase):
    def test_missing_platform_evidence_stays_missing(self) -> None:
        result = release_gate.platform_check(None)
        self.assertEqual(result["state"], "missing")

    def test_complete_platform_evidence_passes(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            for platform in release_gate.PLATFORMS:
                (root / f"{platform}.txt").write_text(
                    f"platform: {platform}\nrevision: abc123\n", encoding="utf-8")
            result = release_gate.platform_check(root)
        self.assertEqual(result["state"], "pass")

    def test_partial_platform_evidence_names_the_gap(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "macos.txt").write_text("platform: macos\nrevision: abc123\n", encoding="utf-8")
            result = release_gate.platform_check(root)
        self.assertEqual(result["state"], "missing")
        self.assertIn("linux", result["detail"])

    def test_explicit_exclusion_accounts_for_a_platform(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "macos.txt").write_text("platform: macos\nrevision: abc123\n", encoding="utf-8")
            exclusions = [
                f"{platform}: no runner or device evidence this cycle"
                for platform in release_gate.PLATFORMS if platform != "macos"
            ]
            (root / "unsupported.txt").write_text("\n".join(exclusions) + "\n", encoding="utf-8")
            result = release_gate.platform_check(root)
        self.assertEqual(result["state"], "pass")
        self.assertEqual(result["proven"], ["macos"])
        self.assertIn("windows", result["excluded"])

    def test_exclusion_without_a_reason_stays_unaccounted(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "macos.txt").write_text("platform: macos\nrevision: abc123\n", encoding="utf-8")
            (root / "unsupported.txt").write_text("linux:\nwindows:\n", encoding="utf-8")
            result = release_gate.platform_check(root)
        self.assertEqual(result["state"], "missing")
        self.assertIn("linux", result["detail"])

    def test_proven_platform_cannot_also_be_excluded(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            (root / "macos.txt").write_text("platform: macos\nrevision: abc123\n", encoding="utf-8")
            (root / "unsupported.txt").write_text(
                "macos: contradicted by evidence\n" +
                "\n".join(f"{p}: pending" for p in release_gate.PLATFORMS if p != "macos") + "\n",
                encoding="utf-8")
            result = release_gate.platform_check(root)
        self.assertEqual(result["proven"], ["macos"])
        self.assertNotIn("macos", result["excluded"])

    def test_policy_document_has_required_sections(self) -> None:
        result = release_gate.policy_check()
        self.assertEqual(result["state"], "pass")

    def test_policy_must_name_excluded_platforms(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            fake = Path(tmp) / "policy.md"
            fake.write_text(
                "\n".join(release_gate.POLICY_SECTIONS) + "\n", encoding="utf-8")
            original = release_gate.POLICY_DOC
            release_gate.POLICY_DOC = fake
            try:
                result = release_gate.policy_check(["macos", "plan9"])
            finally:
                release_gate.POLICY_DOC = original
        self.assertEqual(result["state"], "fail")
        self.assertIn("plan9", result["detail"])

    def test_signoff_without_receipt_is_owner_required(self) -> None:
        result = release_gate.signoff_check(None)
        self.assertEqual(result["state"], "owner-required")

    def test_signoff_without_revision_fails(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            receipt = Path(tmp) / "signoff.md"
            receipt.write_text("owner-approval: granted\n", encoding="utf-8")
            result = release_gate.signoff_check(receipt)
        self.assertEqual(result["state"], "fail")

    def test_signoff_with_revision_passes(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            receipt = Path(tmp) / "signoff.md"
            receipt.write_text("owner-approval: granted\nrevision: 318488b\n", encoding="utf-8")
            result = release_gate.signoff_check(receipt)
        self.assertEqual(result["state"], "pass")


if __name__ == "__main__":
    unittest.main()

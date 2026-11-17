#!/usr/bin/env python3
"""Fixture tests for scripts/version-channel.py (read-only, no member writes)."""
import importlib.util
import tempfile
import unittest
import pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
SPEC = importlib.util.spec_from_file_location("version_channel", ROOT / "scripts/version-channel.py")
VC = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(VC)


def make_tree(scratch: pathlib.Path, version="26.0.0", line="26", stage="preview",
              channel="static", stamp="261118022222") -> pathlib.Path:
    (scratch / "cjpm.toml").write_text(
        f'[package]\n  name = "chui"\n  version = "{version}"\n')
    (scratch / "version-channel.toml").write_text(
        "[release]\n"
        f'line = "{line}"\n'
        f'stage = "{stage}"\n'
        f'channel = "{channel}"\n'
        f'stamp = "{stamp}"\n')
    return scratch


class Compose(unittest.TestCase):
    def test_static_uses_declared_stamp(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = make_tree(pathlib.Path(scratch))
            self.assertEqual(VC.compose(root), "26.0.0-preview.static.261118022222")

    def test_nightly_override_keeps_line_and_stage(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = make_tree(pathlib.Path(scratch))
            self.assertEqual(VC.compose(root, "nightly", "261119010203"),
                             "26.0.0-preview.nightly.261119010203")

    def test_missing_stamp_is_an_error(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = make_tree(pathlib.Path(scratch), stamp="")
            with self.assertRaises(VC.DeclarationError):
                VC.compose(root)

    def test_calendar_invalid_stamp_is_rejected(self):
        for stamp in ("261318022222", "261132022222", "261118250000", "26111802222", "abc"):
            with self.subTest(stamp=stamp), tempfile.TemporaryDirectory() as scratch:
                root = make_tree(pathlib.Path(scratch), stamp=stamp)
                with self.assertRaises(VC.DeclarationError):
                    VC.compose(root)


class Describe(unittest.TestCase):
    def test_round_trip(self):
        detail = VC.describe("26.0.0-preview.nightly.261118022222")
        self.assertEqual(detail["core"], "26.0.0")
        self.assertEqual(detail["stage"], "preview")
        self.assertEqual(detail["channel"], "nightly")
        self.assertEqual(detail["stamp"], "261118022222")

    def test_rejects_plain_and_malformed(self):
        for value in ("26.0.0", "26.0.0-preview", "26.0.0-preview.beta.261118022222",
                      "26.0.0-preview.static.26111802222"):
            with self.subTest(value=value), self.assertRaises(VC.DeclarationError):
                VC.describe(value)


class Check(unittest.TestCase):
    def test_consistent_tree_passes(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = make_tree(pathlib.Path(scratch))
            self.assertEqual(VC.check(root), [])

    def test_line_mismatch_fails(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = make_tree(pathlib.Path(scratch), version="27.0.0", line="26")
            errors = VC.check(root)
            self.assertEqual(len(errors), 1)
            self.assertIn("does not match", errors[0])

    def test_unknown_channel_and_stage_fail(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = make_tree(pathlib.Path(scratch), channel="beta", stage="alpha")
            errors = VC.check(root)
            self.assertEqual(len(errors), 2)
            self.assertTrue(any("channel" in error for error in errors))
            self.assertTrue(any("stage" in error for error in errors))

    def test_empty_stamp_passes_but_compose_refuses(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = make_tree(pathlib.Path(scratch), stamp="")
            self.assertEqual(VC.check(root), [])
            with self.assertRaises(VC.DeclarationError):
                VC.compose(root)

    def test_missing_declaration_is_reported(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = pathlib.Path(scratch)
            (root / "cjpm.toml").write_text('[package]\n  name = "chui"\n  version = "26.0.0"\n')
            errors = VC.check(root)
            self.assertEqual(len(errors), 1)
            self.assertIn("version-channel.toml", errors[0])


if __name__ == "__main__":
    unittest.main()

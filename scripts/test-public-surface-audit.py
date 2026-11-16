#!/usr/bin/env python3
"""Regression tests for the public-surface leak patterns."""
import importlib.util
import pathlib
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
SPEC = importlib.util.spec_from_file_location(
    "public_audit",
    ROOT / "manual/skills/canghui-full-build/scripts/audit_public_surface.py")
AUDIT = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(AUDIT)


def scan(files: dict[str, str]) -> list[str]:
    with tempfile.TemporaryDirectory(prefix="chui-public-scan-") as scratch:
        root = pathlib.Path(scratch)
        for relative, text in files.items():
            target = root / relative
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(text, encoding="utf-8")
        errors: list[str] = []
        AUDIT.audit_internal_markers(root, errors)
        return errors


HELPER = "internal-dir"


class BareHelperPath(unittest.TestCase):
    def test_bare_helper_path_is_reported(self):
        errors = scan({"manual/note.md": f"see `{HELPER}/docs/evidence/x.md` for the frame\n"})
        self.assertEqual(len(errors), 1)
        self.assertIn("internal directory path reference", errors[0])

    def test_bare_helper_path_in_code_comment_is_reported(self):
        errors = scan({"src/thing.cj": f"// mirrors {HELPER}/archive/reference.mp4\n"})
        self.assertEqual(len(errors), 1)

    def test_helper_directory_names_in_code_are_not_paths(self):
        errors = scan({"scripts/tool.py": 'IGNORED = {".git", "target", "internal-dir"}\n'})
        self.assertEqual(errors, [])

    def test_suffixed_identifiers_are_not_helper_paths(self):
        errors = scan({"scripts/tool.sh": "private_helper='internal-dir/'\n",
                       "docs.md": "libs/test_helper/ is a fixture directory\n"})
        self.assertEqual(errors, [])

    def test_member_helper_residue_still_reported(self):
        errors = scan({"note.md": f"see CangHui/{HELPER} for the old rails\n"})
        self.assertEqual(len(errors), 1)
        self.assertIn("member internal-dir residue", errors[0])


if __name__ == "__main__":
    unittest.main()

#!/usr/bin/env python3
"""Tests for scripts/audit-public-surface.py: delegation and fail-closed behaviour.

The trace policy lives in the governance layer, so these tests use a fake governance tool to
prove the wrapper's contract rather than re-testing the policy itself.
"""
import os
import pathlib
import subprocess
import sys
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parent.parent
WRAPPER = ROOT / "scripts/audit-public-surface.py"

FAKE_TOOL = '''\
def main(argv=None):
    return {code}
'''


def fake_governance(scratch: pathlib.Path, code: int) -> pathlib.Path:
    tools = scratch / "tools"
    tools.mkdir(parents=True, exist_ok=True)
    (tools / "canghui_public_surface.py").write_text(FAKE_TOOL.format(code=code))
    return scratch


def run(args, env_root=None):
    env = dict(os.environ)
    env.pop("CANGKUI_GOVERNANCE_ROOT", None)
    if env_root is not None:
        env["CANGKUI_GOVERNANCE_ROOT"] = str(env_root)
    return subprocess.run([sys.executable, "-I", str(WRAPPER), *args],
                          capture_output=True, text=True, env=env)


class Wrapper(unittest.TestCase):
    def test_require_policy_fails_closed_without_governance(self):
        completed = run([str(ROOT), "--require-policy"])
        self.assertEqual(completed.returncode, 2)
        self.assertIn("not-run", completed.stderr + completed.stdout)

    def test_allow_missing_policy_records_the_skip(self):
        completed = run([str(ROOT), "--allow-missing-policy"])
        self.assertEqual(completed.returncode, 0, completed.stderr)
        self.assertIn("skip:", completed.stdout)

    def test_governance_tool_pass_keeps_zero(self):
        with tempfile.TemporaryDirectory() as scratch:
            completed = run([str(ROOT), "--require-policy"],
                            env_root=fake_governance(pathlib.Path(scratch), 0))
            self.assertEqual(completed.returncode, 0, completed.stderr)

    def test_governance_tool_failure_propagates(self):
        with tempfile.TemporaryDirectory() as scratch:
            completed = run([str(ROOT), "--require-policy"],
                            env_root=fake_governance(pathlib.Path(scratch), 1))
            self.assertEqual(completed.returncode, 1)

    def test_unusable_governance_root_counts_as_missing(self):
        with tempfile.TemporaryDirectory() as scratch:
            completed = run([str(ROOT), "--require-policy"], env_root=pathlib.Path(scratch))
            self.assertEqual(completed.returncode, 2)


if __name__ == "__main__":
    unittest.main()

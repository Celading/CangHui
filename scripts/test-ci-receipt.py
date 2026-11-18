#!/usr/bin/env python3
"""Fixture tests for scripts/ci-receipt.py (writes only inside temp directories)."""
import importlib.util
import json
import tempfile
import unittest
import pathlib

ROOT = pathlib.Path(__file__).resolve().parent.parent
SPEC = importlib.util.spec_from_file_location("ci_receipt", ROOT / "scripts/ci-receipt.py")
CI = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(CI)

TEST_LOG_FIXTURE = """\
TP: chui, time elapsed: 3555000 ns
Summary: TOTAL: 1310
    PASSED: 1310, SKIPPED: 0, ERROR: 0
    FAILED: 0
cjpm test success
"""


def write_steps(root: pathlib.Path, rows) -> pathlib.Path:
    path = root / "steps.tsv"
    path.write_text("".join(f"{name}\t{code}\t{seconds}\n" for name, code, seconds in rows))
    return path


class Steps(unittest.TestCase):
    def test_reads_name_exit_and_seconds(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = pathlib.Path(scratch)
            steps = CI.read_steps(write_steps(root, [("build", 0, 12), ("test", 0, 300)]))
            self.assertEqual([step["name"] for step in steps], ["build", "test"])
            self.assertEqual(steps[1]["seconds"], 300)

    def test_failed_step_fails_the_receipt(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = pathlib.Path(scratch)
            receipt = CI.build_receipt(root, write_steps(root, [("build", 0, 1), ("test", 2, 3)]),
                                       [], [], [], [])
            self.assertEqual(receipt["result"], "fail")

    def test_no_steps_is_reported_as_unknown(self):
        with tempfile.TemporaryDirectory() as scratch:
            receipt = CI.build_receipt(pathlib.Path(scratch), None, [], [], [], [])
            self.assertEqual(receipt["result"], "unknown-no-steps")

    def test_malformed_row_is_rejected(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = pathlib.Path(scratch)
            path = root / "steps.tsv"
            path.write_text("only-a-name\n")
            with self.assertRaises(SystemExit):
                CI.read_steps(path)


class Tests(unittest.TestCase):
    def test_parses_cjpm_totals(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = pathlib.Path(scratch)
            log = root / "root.log"
            log.write_text(TEST_LOG_FIXTURE)
            suites = CI.read_tests([f"root={log}"])
            self.assertEqual(suites[0]["total"], 1310)
            self.assertEqual(suites[0]["passed"], 1310)
            self.assertEqual(suites[0]["failed"], 0)

    def test_missing_log_is_recorded_not_skipped_silently(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = pathlib.Path(scratch)
            suites = CI.read_tests([f"cuic={root / 'absent.log'}"])
            self.assertIsNone(suites[0]["total"])
            self.assertIn("missing", suites[0]["note"])

    def test_failed_suite_fails_the_receipt(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = pathlib.Path(scratch)
            log = root / "root.log"
            log.write_text("Summary: TOTAL: 4\nPASSED: 3\nFAILED: 1\n")
            steps = write_steps(root, [("root cjpm build + test", 0, 9)])
            receipt = CI.build_receipt(root, steps, [f"root={log}"], [], [], [])
            self.assertEqual(receipt["result"], "fail")

    def test_last_summary_block_wins_and_ansi_is_stripped(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = pathlib.Path(scratch)
            log = root / "root.log"
            log.write_text(
                "Summary: TOTAL: 11\nPASSED: 11\nFAILED: 0\n"
                "Summary: TOTAL: 5\nPASSED: 5\nFAILED: 0\n"
                "Summary: TOTAL: 1310\n"
                "    \x1b[32mPASSED\x1b[0m: 1310, \x1b[32mSKIPPED\x1b[0m: 0, ERROR: 0\n"
                "    \x1b[31mFAILED\x1b[0m: 0\n")
            suites = CI.read_tests([f"root={log}"])
            self.assertEqual(
                (suites[0]["total"], suites[0]["passed"], suites[0]["failed"]), (1310, 1310, 0))


class Artifacts(unittest.TestCase):
    def test_explicit_artifact_is_hashed(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = pathlib.Path(scratch)
            (root / "target/release").mkdir(parents=True)
            blob = root / "target/release/libchui.a"
            blob.write_bytes(b"chui")
            records, skipped = CI.artifact_records(root, ["target/release/libchui.a"])
            self.assertEqual(len(records), 1)
            self.assertEqual(records[0]["bytes"], 4)
            self.assertEqual(len(records[0]["sha256"]), 64)
            self.assertEqual(skipped, [])

    def test_artifact_budget_is_recorded_as_skipped(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = pathlib.Path(scratch)
            (root / "target/release").mkdir(parents=True)
            for index in range(CI.MAX_ARTIFACTS + 2):
                (root / f"target/release/libchui{index}.a").write_bytes(b"x")
            records, skipped = CI.artifact_records(root, [])
            self.assertEqual(len(records), CI.MAX_ARTIFACTS)
            self.assertEqual(len(skipped), 2)
            self.assertIn("budget", skipped[0]["reason"])


class Receipt(unittest.TestCase):
    def test_receipt_has_the_documented_fields_and_is_json(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = pathlib.Path(scratch)
            steps = write_steps(root, [("root cjpm build + test", 0, 10)])
            log = root / "root.log"
            log.write_text(TEST_LOG_FIXTURE)
            out = root / "target/ci-receipt.json"
            code = CI.main(["--root", str(root), "--steps", str(steps),
                            "--test-log", f"root={log}", "--skip", "harmony=no device",
                            "--note", "fixture", "--out", str(out)])
            self.assertEqual(code, 0)
            receipt = json.loads(out.read_text())
            for key in ("schema", "generatedAt", "result", "host", "git", "toolchain",
                        "versionChannel", "steps", "tests", "artifacts", "skipped", "notes"):
                self.assertIn(key, receipt)
            self.assertEqual(receipt["schema"], "canghui.ci-receipt.v0")
            self.assertEqual(receipt["skipped"], [{"name": "harmony", "reason": "no device"}])
            self.assertEqual(receipt["tests"][0]["total"], 1310)
            self.assertEqual(receipt["notes"], ["fixture"])
            self.assertEqual(receipt["versionChannel"].get("error"),
                             "version-channel.toml is missing")

    def test_fail_on_failure_flag_returns_one(self):
        with tempfile.TemporaryDirectory() as scratch:
            root = pathlib.Path(scratch)
            steps = write_steps(root, [("test", 1, 2)])
            out = root / "target/ci-receipt.json"
            code = CI.main(["--root", str(root), "--steps", str(steps), "--out", str(out),
                            "--fail-on-failure"])
            self.assertEqual(code, 1)
            self.assertEqual(json.loads(out.read_text())["result"], "fail")


if __name__ == "__main__":
    unittest.main()

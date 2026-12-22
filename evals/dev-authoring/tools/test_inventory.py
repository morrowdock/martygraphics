# SPDX-License-Identifier: Apache-2.0
"""The author-independent counts in RESULTS.md must be what `inventory.py` recomputes from checked-in files.

    python -m unittest discover -s tools -p "test_*.py"
"""

import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))

import frozen_runs  # noqa: E402
import inventory  # noqa: E402


class AuthorIndependentCounts(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        try:
            cls.summary = inventory.summary()
        except frozen_runs.Unavailable as error:
            raise unittest.SkipTest(str(error)) from error
        cls.results = (HERE.parent / "RESULTS.md").read_text(encoding="utf-8")

    def test_conventions(self):
        counts = self.summary["conventions"]
        self.assertEqual((counts["total"], counts["current"]), (17, 17))
        data = json.loads(inventory.CONVENTIONS.read_text(encoding="utf-8"))
        recorded = sum(c["baselineProbeMatch"] for c in data["conventions"])
        self.assertEqual(recorded, 1)
        if counts["baseline"] is None:
            self.skipTest("no git history: the baseline prose at the base commit cannot be read")
        base = inventory.baseline_text(data)
        self.assertEqual(inventory.probe_matches(data, base), {c["id"]: c["baselineProbeMatch"] for c in data["conventions"]})
        self.assertIn("| 1 / 17 | 17 / 17 |", self.results)

    def test_reasons(self):
        self.assertEqual(self.summary["sceneReasons"], {"tokens": 243, "baselineDetails": 3, "hinted": 243})
        self.assertEqual(self.summary["mlReasons"], {"total": 58, "baseline": 0, "hinted": 58})
        self.assertIn("[243 sample tokens]", self.results)
        self.assertIn("| 0 / 58 | 58 / 58 |", self.results)
        self.assertNotRegex(self.results, r"\| 148 \|")

    def test_lint(self):
        baseline, improved = self.summary["lint"]["baseline"], self.summary["lint"]["improved"]
        self.assertEqual(improved["scenes"], 32)
        self.assertEqual((baseline["scenes"], baseline["warnings"], baseline["cues"]), (32, 4, 6))
        self.assertEqual(baseline["notChecked"], ["C02", "C03"])
        self.assertEqual(baseline["flagged"], {"C04": ["step0.edits"], "C05": ["step0.edits"], "C06": ["step0.edits"],
                                               "C08": ["step0.edits"], "M09": ["display.rounding"],
                                               "P03": ["line.ground.side"], "P11": ["line.ground.side"]})
        self.assertEqual((improved["warnings"], improved["cues"], improved["flagged"]), (0, 0, {}))
        self.assertIn("10 findings in 7 of 32 scenes: 4 warnings", self.results)

    def test_no_accuracy_gain_wording(self):
        for text in (self.results, (HERE.parents[2] / "CHANGELOG.md").read_text(encoding="utf-8")):
            self.assertIsNone(re.search(r"one-request gain|measured gain|39/40 and 40/40|show the order", text))


class FrozenRuns(unittest.TestCase):
    """The frozen runs come from git history, whole, and only missing history is a reason to skip."""

    def outputs(self, run="improved"):
        try:
            return frozen_runs.final_outputs(run)
        except frozen_runs.Unavailable as error:
            raise unittest.SkipTest(str(error)) from error

    def test_every_request_has_an_output(self):
        for run in frozen_runs.FROZEN:
            self.assertEqual(len(self.outputs(run)), 40)
            self.assertEqual(sum(1 for _ in inventory.final_scenes(run)), 32)

    def test_a_local_run_folder_does_not_shadow_the_archive(self):
        archived = self.outputs()
        with tempfile.TemporaryDirectory() as temporary:
            folder = Path(temporary)
            (folder / "runs/improved/P01").mkdir(parents=True)
            (folder / "runs/improved/P01/attempt-9.json").write_bytes(b"{}")
            (folder / "requests.json").write_bytes((frozen_runs.EVAL / "requests.json").read_bytes())
            with mock.patch.object(frozen_runs, "EVAL", folder):
                self.assertEqual(frozen_runs.final_outputs("improved"), archived)

    def test_a_snapshot_with_a_gap_is_an_error(self):
        ids = frozen_runs.request_ids()
        self.outputs()
        with mock.patch.object(frozen_runs, "request_ids", return_value=ids + ["P99"]):
            with self.assertRaisesRegex(RuntimeError, "does not cover"):
                frozen_runs.final_outputs("improved")

    def fake_git(self, shallow, failing):
        def git(*args):
            if args[0] == failing:
                raise subprocess.CalledProcessError(128, ["git", *args])
            return shallow if args[0] == "rev-parse" else b""
        return mock.patch.object(frozen_runs, "git", git)

    def test_only_missing_history_is_unavailable(self):
        with tempfile.TemporaryDirectory() as temporary, mock.patch.object(frozen_runs, "ROOT", Path(temporary)):
            with self.assertRaisesRegex(frozen_runs.Unavailable, "no git history"):
                frozen_runs.final_outputs("improved")
            (Path(temporary) / ".git").mkdir()
            with self.fake_git(b"true\n", "cat-file"), self.assertRaisesRegex(frozen_runs.Unavailable, "shallow clone"):
                frozen_runs.final_outputs("improved")
            for failing in ("cat-file", "archive"):
                with self.fake_git(b"false\n", failing), self.assertRaises(subprocess.CalledProcessError):
                    frozen_runs.final_outputs("improved")


if __name__ == "__main__":
    unittest.main()

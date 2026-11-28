# SPDX-License-Identifier: Apache-2.0
"""Exercise the hosted scanner using stub Swift diagnostics."""

import os
from pathlib import Path
import subprocess
import sys
import tempfile
import textwrap
import unittest


class TypeCheckGuardTests(unittest.TestCase):
    def test_enforcement_bands(self):
        workflow = Path(__file__).resolve().parents[2] / ".github/workflows/ci.yml"
        script = textwrap.dedent(workflow.read_text(encoding="utf-8").split("<<'PY'\n", 1)[1].split("\n          PY", 1)[0])
        for duration, level, exit_code in [(250, "warning", 0), (299, "warning", 0), (300, "error", 1), (350, "error", 1)]:
            with self.subTest(duration=duration), tempfile.TemporaryDirectory() as temp:
                root = Path(temp)
                (root / "logs").mkdir()
                log = root / "logs/root-build.log"
                log.write_text(
                    f"Example.swift:4:2: warning: expression took {duration}ms to type-check\n",
                    encoding="utf-8",
                )
                result = subprocess.run(
                    [sys.executable, "-", str(log), "200", "300", "true", "0"],
                    input=script,
                    text=True,
                    capture_output=True,
                    cwd=root,
                    env={**os.environ, "GITHUB_WORKSPACE": str(root)},
                )
                self.assertEqual(result.returncode, exit_code, result.stderr)
                self.assertIn(f"::{level} file=Example.swift,line=4,col=2::", result.stdout)

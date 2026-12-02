# SPDX-License-Identifier: Apache-2.0
"""The native↔web frame parity harness (tools/parity): the case file both halves read, and the metric on synthetic
frames. The metric tests need numpy and Pillow and are skipped without them."""
import importlib.util
import json
from pathlib import Path
import sys
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools" / "parity"))
import compare  # noqa: E402

HAVE_NUMPY = all(importlib.util.find_spec(m) for m in ("numpy", "PIL"))


class CaseFileTests(unittest.TestCase):
    def setUp(self):
        self.spec = compare.load_spec()

    def test_cases_name_existing_scenes_and_known_states(self):
        for case in self.spec["cases"]:
            with self.subTest(case=case["id"]):
                self.assertTrue((ROOT / case["scene"]).is_file())
                self.assertIn(case["theme"], ("studio", "paper"))
                self.assertIn(case["motion"]["kind"], ("settled", "full", "reduce"))
                if case["motion"]["kind"] != "settled":
                    self.assertIsInstance(case["motion"]["frame"], (int, float))
        kinds = {(c["theme"], c["motion"]["kind"]) for c in self.spec["cases"]}
        self.assertTrue({"studio", "paper"} <= {t for t, _ in kinds})
        self.assertTrue({"settled", "full", "reduce"} <= {k for _, k in kinds})

    def test_controls_build_on_cases(self):
        ids = {c["id"] for c in self.spec["cases"]}
        for control in self.spec["controls"]:
            with self.subTest(control=control["id"]):
                self.assertIn(control["base"], ids)
                self.assertIn(control["expect"], ("pass", "fail", "limit"))
                self.assertNotEqual("override" in control, "transform" in control)
                scene = control.get("override", {}).get("scene")
                if scene:
                    self.assertTrue((ROOT / scene).is_file())
                    json.loads((ROOT / scene).read_text(encoding="utf-8"))

    def test_masks_lie_inside_the_frame(self):
        for mask in self.spec["masks"]:
            x, y, w, h = mask["rect"]
            self.assertTrue(0 <= x and 0 <= y and w > 0 and h > 0, mask["name"])
            self.assertTrue(x + w <= self.spec["width"] and y + h <= self.spec["height"], mask["name"])
        self.assertEqual({m["name"] for m in self.spec["masks"]}, {"title", "chip", "caption"})


@unittest.skipUnless(HAVE_NUMPY, "numpy and Pillow are not installed")
class MetricTests(unittest.TestCase):
    """480 x 270 frames: u = 0.5, so a 64 u tile is 32 px and 1 px² is 4 u²."""

    def frame(self):
        import numpy as np
        a = np.full((270, 480, 3), 20.0)
        a[100:140, 100:300] = (90, 160, 230)  # a bar
        a[60:64, 50:400] = (240, 240, 240)  # a rule
        return a

    def judge(self, a, b, valid=None):
        import numpy as np
        m = compare.measure(a, b, np.ones(a.shape[:2], dtype=bool) if valid is None else valid)
        return m, compare.verdict(m)[0]

    def test_identical_frames_pass_with_zero_error(self):
        m, ok = self.judge(self.frame(), self.frame())
        self.assertTrue(ok)
        self.assertEqual((m["mae"], m["region_residual"], m["changed_area"]), (0, 0, 0))
        self.assertAlmostEqual(m["ssim"], 1, places=6)

    def test_a_shift_within_two_pixels_passes(self):
        import numpy as np
        a = self.frame()
        b = np.stack([compare.shifted(a[..., c], -2, 1) for c in range(3)], axis=2)
        m, ok = self.judge(a, b)
        self.assertTrue(ok, m)
        self.assertEqual(m["changed_area"], 0)

    def test_a_missing_mark_fails_on_changed_area(self):
        b = self.frame()
        b[200:212, 400:412] = (255, 190, 46)  # 144 px = 576 u²
        m, ok = self.judge(self.frame(), b)
        self.assertFalse(ok)
        self.assertEqual(m["changed_area"], 576)
        self.assertLessEqual(m["mae"], compare.THRESHOLDS["mae"])

    def test_a_global_tint_fails_on_mean_error(self):
        b = self.frame() + 12
        m, ok = self.judge(self.frame(), b)
        self.assertFalse(ok)
        self.assertGreater(m["mae"], compare.THRESHOLDS["mae"])
        self.assertEqual(m["changed_area"], 0)

    def test_a_low_contrast_area_change_fails_on_region_residual(self):
        b = self.frame()
        b[0:67, 0:60] += 20  # one coarse region (60 x 67 px of 480 x 270 in an 8 x 4 grid), below the changed level
        m, ok = self.judge(self.frame(), b)
        self.assertFalse(ok)
        self.assertGreater(m["region_residual"], compare.THRESHOLDS["region_residual"])
        self.assertEqual(m["changed_area"], 0)

    def test_masked_differences_are_ignored(self):
        b = self.frame()
        b[0:40, 0:480] = (255, 255, 255)
        valid = compare.valid_mask(480, 270, [{"name": "top", "rect": [0, 0, 480, 40]}])
        m, ok = self.judge(self.frame(), b, valid)
        self.assertTrue(ok, m)
        self.assertEqual(m["changed_area"], 0)


if __name__ == "__main__":
    unittest.main()

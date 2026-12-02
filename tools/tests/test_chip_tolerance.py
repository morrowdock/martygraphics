# SPDX-License-Identifier: Apache-2.0
"""The scope-chip raster tolerance (tools/parity/chip_tolerance.py): the rule on synthetic frames, and on the measured
first-draw and repeat-draw chips in tools/parity/chip-states. The fixture tests need Pillow and are skipped without it."""
import importlib.util
from pathlib import Path
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools" / "parity"))
import chip_tolerance  # noqa: E402

STATES = ROOT / "tools" / "parity" / "chip-states"
HAVE_PIL = importlib.util.find_spec("PIL") is not None
GROUND = (11, 12, 16, 255)
RULE = (107, 113, 128, 255)


def frame(width, height, paint):
    """A width x height frame of GROUND with `paint` {(x, y): rgba} on it."""
    return [paint.get((i % width, i // width), GROUND) for i in range(width * height)]


class RuleTests(unittest.TestCase):
    W, H = 40, 20
    BOX = (5, 5, 30, 10)

    def chip(self, bottom=RULE, text=(244, 239, 234, 255)):
        paint = {(x, 14): bottom for x in range(8, 32)}
        paint.update({(x, 9): text for x in range(10, 18)})
        return frame(self.W, self.H, paint)

    def test_the_outline_bottom_row_may_move(self):
        ok, stats = chip_tolerance.check(self.chip(), self.chip(bottom=(68, 72, 82, 255)), self.W, self.H, self.BOX)
        self.assertTrue(ok, stats)
        self.assertEqual(stats["edge"], 24)

    def test_text_may_move_by_one(self):
        ok, stats = chip_tolerance.check(self.chip(), self.chip(text=(244, 240, 234, 255)), self.W, self.H, self.BOX)
        self.assertTrue(ok, stats)
        self.assertEqual(stats["one"], 8)

    def test_more_than_one_off_the_bottom_rows_fails(self):
        ok, stats = chip_tolerance.check(self.chip(), self.chip(text=(240, 239, 234, 255)), self.W, self.H, self.BOX)
        self.assertFalse(ok)
        self.assertEqual(stats["off_edge"], 8)

    def test_a_bottom_row_jump_over_the_limit_fails(self):
        far = (107 - chip_tolerance.EDGE_DELTA - 1, 113, 128, 255)
        ok, _ = chip_tolerance.check(self.chip(), self.chip(bottom=far), self.W, self.H, self.BOX)
        self.assertFalse(ok)

    def test_any_change_outside_the_box_fails(self):
        moved = self.chip()
        moved[0] = (12, 12, 16, 255)
        ok, stats = chip_tolerance.check(self.chip(), moved, self.W, self.H, self.BOX)
        self.assertFalse(ok)
        self.assertEqual(stats["outside"], 1)

    def test_too_many_one_steps_fail(self):
        shifted = [(r + 1, g, b, a) for (r, g, b, a) in self.chip()]
        ok, stats = chip_tolerance.check(self.chip(), shifted, self.W, self.H, (0, 0, self.W, self.H))
        self.assertFalse(ok)
        self.assertEqual(stats["one"], self.W * self.H)

    def test_the_box_is_found_on_an_empty_board(self):
        self.assertEqual(chip_tolerance.box_of(self.chip(), self.W), (8, 9, 24, 6))
        self.assertIsNone(chip_tolerance.box_of(frame(4, 4, {}), 4))

    def test_a_stray_pixel_only_in_the_candidate_fails(self):
        stray = self.chip()
        stray[-1] = (12, 12, 16, 255)  # bottom-right corner, red + 1, far from the chip
        box = chip_tolerance.box_of(self.chip(), self.W)
        self.assertEqual(box, (8, 9, 24, 6))
        ok, stats = chip_tolerance.check(self.chip(), stray, self.W, self.H, box)
        self.assertFalse(ok)
        self.assertEqual(stats["outside"], 1)

    def test_a_frame_of_the_wrong_size_is_refused(self):
        with self.assertRaises(ValueError):
            chip_tolerance.check(self.chip(), self.chip()[1:], self.W, self.H, self.BOX)


@unittest.skipUnless(HAVE_PIL, "Pillow is not installed")
class MeasuredStateTests(unittest.TestCase):
    """The first draw and a repeat draw of one chip, from `ImageRenderer.cgImage` on the Mac mini (README.md here)."""

    def pair(self, name):
        old, width, height = chip_tolerance.load(STATES / (name + "-first.png"))
        new, _, _ = chip_tolerance.load(STATES / (name + "-repeat.png"))
        return old, new, width, height

    def test_the_measured_states_match(self):
        for name, edge, delta in (("studio-pane170-short", 60, 46), ("paper-phone320-short", 88, 49)):
            with self.subTest(name=name):
                old, new, width, height = self.pair(name)
                ok, stats = chip_tolerance.check(old, new, width, height, chip_tolerance.box_of(old, width))
                self.assertTrue(ok, stats)
                self.assertEqual((stats["edge"], stats["max_delta"]), (edge, delta))

    def test_a_one_pixel_shift_fails(self):
        old, _, width, height = self.pair("studio-pane170-short")
        moved = [old[i - 1] if i % width else old[i] for i in range(len(old))]
        ok, _ = chip_tolerance.check(old, moved, width, height, chip_tolerance.box_of(old, width))
        self.assertFalse(ok)

    def test_the_command_line_fails_a_candidate_only_stray_pixel(self):
        from PIL import Image
        with Image.open(STATES / "paper-phone320-short-first.png") as image:
            stray = image.convert("RGBA")
        corner = (stray.width - 1, stray.height - 1)
        r, g, b, a = stray.getpixel(corner)
        stray.putpixel(corner, (min(255, r + 1), g, b, a))
        with tempfile.TemporaryDirectory() as tmp:
            path = str(Path(tmp) / "stray.png")
            stray.save(path)
            self.assertEqual(chip_tolerance.main([str(STATES / "paper-phone320-short-first.png"), path]), 1)

    def test_flat_frames_must_be_identical(self):
        from PIL import Image
        with tempfile.TemporaryDirectory() as tmp:
            first, second, third = (str(Path(tmp) / name) for name in ("a.png", "b.png", "c.png"))
            Image.new("RGBA", (4, 4), (11, 12, 16, 255)).save(first)
            Image.new("RGBA", (4, 4), (11, 12, 16, 255)).save(second)
            Image.new("RGBA", (4, 4), (12, 12, 16, 255)).save(third)
            self.assertEqual(chip_tolerance.main([first, second]), 0)
            self.assertEqual(chip_tolerance.main([first, third]), 1)

    def test_the_command_line_exits_by_verdict(self):
        first = str(STATES / "paper-phone320-short-first.png")
        self.assertEqual(chip_tolerance.main([first, str(STATES / "paper-phone320-short-repeat.png")]), 0)
        self.assertEqual(chip_tolerance.main([first, str(STATES / "studio-pane170-short-first.png")]), 1)


if __name__ == "__main__":
    unittest.main()

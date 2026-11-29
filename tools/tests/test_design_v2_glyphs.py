# SPDX-License-Identifier: Apache-2.0
"""Design v2 glyph audit: status and scope glyphs are drawn by MGGlyph, never set as font characters in renderer code."""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[2]
GLYPHS = ("✓", "✕", "✔", "✗", "✘", "◐")


def string_literals(swift):
    """Swift string literals outside line and doc comments."""
    code = "\n".join(line.split("//", 1)[0] for line in swift.splitlines())
    return re.findall(r'"((?:[^"\\n]|\.)*)"', code)


class DesignV2GlyphTests(unittest.TestCase):
    def test_renderers_draw_status_glyphs_as_shapes(self):
        sources = [p for p in (ROOT / "Sources").rglob("*.swift")]
        sources += list((ROOT / "tools/web-renderer/src").glob("*.ts"))
        self.assertTrue(sources)
        offenders = []
        for path in sources:
            for literal in string_literals(path.read_text(encoding="utf-8")):
                if any(g in literal for g in GLYPHS):
                    offenders.append("%s: %r" % (path.relative_to(ROOT), literal))
        self.assertEqual(offenders, [])

    def test_glyph_set_names_every_spec_icon(self):
        swift = (ROOT / "Sources/MartyGraphics/MGGlyph.swift").read_text(encoding="utf-8")
        cases = re.findall(r"^\s+case (\w+)$", swift, re.M)
        self.assertEqual(cases, ["check", "cross", "solved", "simplified"])


if __name__ == "__main__":
    unittest.main()

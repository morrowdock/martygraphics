# SPDX-License-Identifier: Apache-2.0
"""Design v2 parity between the Swift board (MGTheme.swift) and the web prototype (theme.ts): the same tokens for
Studio and Paper (the chrome's surface, rule and ink3, the grid's line and the node fill too), and the Paper focus ring
stays ink (DESIGN-V2.md, "Highlight (reserved)")."""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[2]
WEB_ORDER = ("stage", "ink", "secondary", "surface2", "focus", "dim", "hues", "muted", "ring", "wash", "surface", "rule",
             "ink3", "line", "objectFill")


def swift_themes():
    swift = (ROOT / "Sources/MartyGraphics/MGTheme.swift").read_text(encoding="utf-8")
    themes = {}
    for name, body in re.findall(r"static let (studio|paper) = modern\((.*?)\)\n", swift, re.S):
        hues = re.search(r"hues: \[([^]]+)\]", body)[1]
        fields = dict(re.findall(r"(\w+): (0x[0-9A-Fa-f]{6}|[0-9.]+)", body.replace(hues, "")))
        fields["hues"] = [int(h, 16) for h in re.findall(r"0x[0-9A-Fa-f]{6}", hues)]
        themes[name] = fields
    return themes


def web_themes():
    ts = (ROOT / "tools/web-renderer/src/theme.ts").read_text(encoding="utf-8")
    themes = {}
    for name, body in re.findall(r"export const (studio|paper) = modern\((.*?)\);", ts, re.S):
        hues = re.search(r"\[([^]]+)\]", body)[1]
        before, after = body.split("[" + hues + "]")
        scalars = re.findall(r"0x[0-9a-fA-F]{6}|[0-9.]+", before) + ["hues"] + re.findall(r"0x[0-9a-fA-F]{6}|[0-9.]+", after)
        values = dict(zip(WEB_ORDER, scalars))
        values["hues"] = [int(h, 16) for h in re.findall(r"0x[0-9a-fA-F]{6}", hues)]
        themes[name] = values
    return themes


def number(value):
    return int(value, 16) if value.startswith("0x") else float(value)


class DesignV2ParityTests(unittest.TestCase):
    def test_web_themes_use_the_swift_tokens(self):
        swift, web = swift_themes(), web_themes()
        self.assertEqual(set(swift), {"studio", "paper"})
        self.assertEqual(set(web), {"studio", "paper"})
        pairs = {"stage": "stage", "ink": "ink", "secondary": "secondary", "surface2": "surface2", "focus": "focus",
                 "dim": "dim", "muted": "muted", "ring": "ring", "wash": "wash", "surface": "surface", "rule": "rule",
                 "ink3": "ink3", "line": "line", "objectFill": "objectFill"}
        for theme in ("studio", "paper"):
            for web_key, swift_key in pairs.items():
                with self.subTest(theme=theme, token=web_key):
                    self.assertEqual(number(web[theme][web_key]), number(swift[theme][swift_key]))
            self.assertEqual(web[theme]["hues"], swift[theme]["hues"])

    def test_paper_focus_ring_stays_ink(self):
        for themes in (swift_themes(), web_themes()):
            paper, studio = themes["paper"], themes["studio"]
            self.assertEqual(number(paper["ring"]), number(paper["ink"]))
            self.assertNotEqual(number(paper["ring"]), number(paper["focus"]))
            self.assertEqual(number(studio["ring"]), number(studio["focus"]))


if __name__ == "__main__":
    unittest.main()

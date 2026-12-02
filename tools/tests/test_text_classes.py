# SPDX-License-Identifier: Apache-2.0
"""Portability step 2: the text-class snapshot, its generated Swift tables and the shared text fixtures."""

import json
from pathlib import Path
import re
import sys
import unicodedata
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import scene_v1_check as checker  # noqa: E402
import text_classes as tc  # noqa: E402

CASES = tc.SNAPSHOT.parent / "cases.json"
# Scalars where the Python checker's plain-text refusal (Cc, Cf, Zl, Zp) or blank test (str.isspace) differs from the
# Swift parser's tables, with the Unicode version from which Python's `unicodedata` agrees. These are Cf scalars that
# older data does not assign: Python 3.10 (Unicode 13.0) accepts them in plain text, Swift refuses them. There are
# none from Unicode 15.0 on (Python 3.12+). A difference not listed here fails the test; review it and record it here
# and in docs/PORTABILITY-STEP2-TEXT.md.
PYTHON_DIFFERENCES = {f"U+{v:04X} refused": "14.0" for v in (0x0890, 0x0891)}
PYTHON_DIFFERENCES.update({f"U+{v:04X} refused": "15.0" for v in range(0x13439, 0x13440)})


def unicode_version(text):
    return tuple(int(part) for part in text.split("."))


class TextClassTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.doc, cls.tables = tc.load()
        cls.cases = json.loads(CASES.read_text(encoding="utf-8"))

    def test_generated_files_are_current(self):
        self.assertEqual(tc.SWIFT.read_text(encoding="utf-8"), tc.render_swift(self.doc),
                         "run python3 tools/text_classes.py --write")
        self.assertEqual(tc.SNAPSHOT.read_text(encoding="utf-8"), tc.render_snapshot(self.doc))

    def test_snapshot_records_its_source(self):
        source = self.doc["source"]
        self.assertEqual(self.doc["version"], tc.version(source["operatingSystem"]))
        self.assertTrue((tc.ROOT / source["tool"]).is_file())
        self.assertRegex(source["dumpSha256"], r"^[0-9a-f]{64}$")
        self.assertEqual(tuple(self.doc["sets"]), tc.NAMES)

    def test_os_difference_allowlist_shape(self):
        doc = json.loads((tc.SNAPSHOT.parent / "apple-os-differences.json").read_text(encoding="utf-8"))
        self.assertEqual(doc["format"], "mg-text-class-os-differences/1")
        snapshot_system = "macOS " + ".".join(tc.os_version(self.doc["source"]["operatingSystem"])[0].split(".")[:2])
        self.assertNotIn(snapshot_system, doc["systems"])
        for system, entry in doc["systems"].items():
            self.assertRegex(system, r"^(macOS|iOS) [0-9]+\.[0-9]+$")
            self.assertTrue(entry["observed"])
            for name, diff in entry["differences"].items():
                self.assertIn(name, tc.NAMES)
                self.assertEqual(set(diff), {"tableOnly", "appleOnly"})
                for side in diff.values():
                    if side:
                        tc.parse(side)
                # The table accepts what this system's CharacterSet refused: never a control or separator.
                for low, high in tc.parse(diff["appleOnly"]) if diff["appleOnly"] else []:
                    for value in range(low, high + 1):
                        self.assertNotIn(unicodedata.category(chr(value)), ("Cc", "Cf", "Zl", "Zp"), f"{system} U+{value:04X}")

    def test_macos_26_7_difference_is_the_repeated_tag_page(self):
        doc = json.loads((tc.SNAPSHOT.parent / "apple-os-differences.json").read_text(encoding="utf-8"))
        diff = doc["systems"]["macOS 26.7"]["differences"]
        self.assertEqual(set(diff), {"controlCharacters"})
        pattern = [token for block in range(0xE01, 0xF00) for token in (f"{block:03X}01", f"{block:03X}20-{block:03X}7F")]
        self.assertEqual(diff["controlCharacters"], {"tableOnly": [], "appleOnly": pattern})
        values = [v for low, high in tc.parse(pattern) for v in range(low, high + 1)]
        selectors = [v for v in values if 0xE0100 <= v <= 0xE01EF]
        self.assertEqual((len(values), len(selectors)), (24735, 97))
        self.assertTrue(all(unicodedata.category(chr(v)) == "Mn" for v in selectors))
        self.assertTrue(all(unicodedata.category(chr(v)) == "Cn" for v in values if v not in selectors))
        control = self.tables["controlCharacters"]
        self.assertFalse([v for v in values if tc.contains(control, v)], "the table must accept every allowlisted scalar")

    def test_malformed_tables_are_refused(self):
        for tokens in ([], ["0041-"], ["0041-0030"], ["0041", "0042"], ["0041-005A", "0050"], ["41"], ["110000"],
                       ["+041"], ["0041-005A-0060"], ["D800-DFFF"], ["D800"], ["DFFF"], ["D7FF-E000"], ["0041", "DC00-E000"]):
            with self.subTest(tokens=tokens), self.assertRaises(ValueError):
                tc.parse(tokens)
        self.assertEqual(tc.count(tc.parse(["D7FF", "E000"])), 2)

    def test_class_fixtures_match_the_snapshot(self):
        self.assertEqual(self.cases["format"], "mg-text-cases/1")
        for case in self.cases["classes"]:
            value = int(case["scalar"][2:], 16)
            with self.subTest(scalar=case["scalar"]):
                self.assertNotIn(value, range(0xD800, 0xE000))
                self.assertEqual([n for n in tc.NAMES if tc.contains(self.tables[n], value)], case["in"])

    def test_scene_fixtures_in_the_python_checker(self):
        names = [scene["name"] for scene in self.cases["scenes"]]
        self.assertEqual(len(names), len(set(names)))
        for scene in self.cases["scenes"]:
            with self.subTest(scene=scene["name"]):
                self.assertTrue(scene["utf8"].isascii())
                try:
                    checker.check(scene["utf8"].encode("utf-8"))
                    reason = None
                except checker.Invalid as error:
                    reason = str(error)
                self.assertEqual(reason, scene["reason"])

    def test_python_text_rules_agree_with_the_tables(self):
        control, blank = self.tables["controlCharacters"], self.tables["whitespacesAndNewlines"]
        differences = []
        for value in range(0x110000):
            if 0xD800 <= value <= 0xDFFF:
                continue
            char = chr(value)
            swift = tc.contains(control, value) or value in (0x2028, 0x2029)
            python = unicodedata.category(char) in ("Cc", "Cf", "Zl", "Zp")
            if swift != python:
                differences.append(f"U+{value:04X} refused")
            elif not swift and tc.contains(blank, value) != char.isspace():
                differences.append(f"U+{value:04X} blank")
        data = unicode_version(unicodedata.unidata_version)
        expected = [k for k, since in PYTHON_DIFFERENCES.items() if data < unicode_version(since)]
        self.assertEqual(differences, sorted(expected), f"Python Unicode {unicodedata.unidata_version}")

    def test_parser_text_rules_do_not_use_character_set(self):
        parser = (tc.ROOT / "Sources/MartyGraphics/MGParser.swift").read_text(encoding="utf-8")
        self.assertNotIn("CharacterSet", parser)
        self.assertNotIn("trimmingCharacters", parser)
        solid = (tc.ROOT / "Sources/MartyGraphics/Solid/MGSolidParser.swift").read_text(encoding="utf-8")
        body = re.search(r"static func text\(_ v: MGJSON.*?static func countDetail", solid, re.S)
        self.assertIsNotNone(body)
        self.assertNotIn("CharacterSet", body.group(0))
        self.assertNotIn("trimmingCharacters", body.group(0))
        tables = (tc.ROOT / "Sources/MartyGraphics/MGTextClass.swift").read_text(encoding="utf-8")
        self.assertNotRegex(tables + tc.SWIFT.read_text(encoding="utf-8"), r"(?m)^import ")


if __name__ == "__main__":
    unittest.main()

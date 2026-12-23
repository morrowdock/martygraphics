# SPDX-License-Identifier: Apache-2.0
"""Portability step 2 (JSON decode): the shared fixtures, the Python model and the guards on the switched code."""

import json
from pathlib import Path
import re
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import json_decode as jd  # noqa: E402
import scene_v1_check  # noqa: E402
import semantic_fixtures as semantic  # noqa: E402

SOURCES = jd.ROOT / "Sources" / "MartyGraphics"
DECODER = (SOURCES / "MGJSONDecode.swift", SOURCES / "MGJSONDecimal.swift")
CHECK = jd.ROOT / "tools" / "json-decode" / "check" / "main.swift"
XCTEST = jd.ROOT / "Tests" / "MartyGraphicsTests" / "JSONDecodeTests.swift"
GENERATOR = re.compile(r"// BEGIN SWEEP GENERATOR.*?// END SWEEP GENERATOR\n", re.S)


def case_bytes(case):
    return bytes.fromhex(case["hex"]) if "hex" in case else case["utf8"].encode("utf-8")


class JSONDecodeFixtureTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.doc = json.loads(jd.CASES.read_text(encoding="utf-8"))

    def test_fixtures_are_current(self):
        self.assertEqual(jd.CASES.read_text(encoding="utf-8"), jd.render(jd.build()),
                         "run python3 tools/json_decode.py --write")
        self.assertEqual(jd.main(["--check"]), 0)

    def test_fixture_shape(self):
        self.assertEqual(self.doc["format"], jd.FORMAT)
        self.assertEqual(set(self.doc), {"format", "about", "cases", "scenes"})
        names = set()
        for case in self.doc["cases"]:
            keys = set(case) - {"foundation"}
            self.assertIn(keys, ({"name", "utf8", "fragments", "value", "about"},
                                 {"name", "hex", "fragments", "value", "about"}))
            if "foundation" in case:
                # Only recorded differences carry the old path's result, and it differs from the decoder's.
                self.assertIn(case["name"], jd.FOUNDATION)
                self.assertNotEqual(case["foundation"], case["value"])
            self.assertNotIn(case["name"], names)
            names.add(case["name"])
            self.assertIsInstance(case["fragments"], bool)
            self.assertTrue(case["about"])
            if "utf8" in case:
                # JSON readers drop U+FEFF from string values, so an input that holds one must be hex.
                self.assertNotIn("﻿", case["utf8"])
            if case["value"] is not None:
                self.assertRegex(case["value"], r"^[NTFDSAO]")
        self.assertGreaterEqual(len(self.doc["cases"]), 250)

    def test_model_matches_every_fixture(self):
        for case in self.doc["cases"]:
            self.assertEqual(jd.expected(case_bytes(case), case["fragments"]), case["value"], case["name"])

    def test_fixtures_cover_the_contract(self):
        values = {c["name"]: c["value"] for c in self.doc["cases"]}
        self.assertIsNotNone(values["bom"])
        self.assertIsNone(values["bom-bom"])
        self.assertIsNone(values["bom-between"])
        self.assertEqual(values["trailing-comma-array"], "A[D3ff0000000000000]")
        self.assertEqual(values["duplicate-key"], "O{S61:D3ff0000000000000}")
        self.assertEqual(values["duplicate-key-dropped-infinity"], "O{S61:D3ff0000000000000}")
        self.assertIsNone(values["duplicate-key-kept-infinity"])
        self.assertEqual(values["feff-start"], "A[S61]")
        self.assertIsNone(values["depth-65"])
        # Canonically equivalent only after the decoder drops U+FEFF: the first key and value are kept.
        self.assertEqual(values["equivalent-keys-after-feff"], "O{Se9:D3ff0000000000000}")
        # 2^53 + 1 as an integer, and 2^53 as a double, both move one step away from zero.
        self.assertEqual(values["number 9007199254740993"], "A[D4340000000000001]")
        self.assertEqual(values["number 9007199254740992.0"], "A[D4340000000000001]")
        # Decimal: its doubleValue is not correctly rounded (1 + 2 ulp here), and digits past 128 bits are truncated.
        long_one = next(v for n, v in values.items() if n.startswith("number 1.000000000000000111..."))
        self.assertEqual(long_one, "A[D3ff0000000000002]")
        self.assertEqual(values["number 999999999999999999999999999999999999999"], "A[D48078287f49c4a1d]")
        self.assertIsNone(values["number 1e+0001"])
        self.assertIsNone(values["number 1e309"])
        self.assertIsNone(values["number -1e309"])

    def test_number_rules(self):
        self.assertEqual(jd.decimal_double("999999999999999999999999999999999999999"), 1e39)
        self.assertIsNone(jd.decimal_double("1" + "0" * 166))
        self.assertEqual(jd.decimal_double("-0.000000000000000000"), 0.0)
        self.assertEqual(str(jd.decimal_double("-0.000000000000000000")), "0.0")
        self.assertEqual(jd.signed_value(2 ** 53 + 1), 2.0 ** 53 + 2)
        self.assertEqual(jd.unsigned_value(2 ** 64 - 1), 2.0 ** 64)

    def test_long_numbers_are_refused_not_raised(self):
        # Python 3.11 raises ValueError for `int` of more than 4,300 digits; the decoder answers for any length.
        digits = "1" * 4301
        for token, value in ((digits, None), ("-" + digits, None), (digits + "e-99", None), ("1e" + "0" * 4301, None),
                             ("0." + "0" * 4301, None), ("1." + "0" * 4301, "A[D3ff0000000000000]")):
            with self.subTest(start=token[:5], end=token[-4:], length=len(token)):
                self.assertEqual(jd.expected(b"[%s]" % token.encode("ascii")), value)
        self.assertIsNone(jd.expected(b'{"a":1,"a":%s}' % digits.encode("ascii")))

    def test_scene_fixtures_with_the_python_checker(self):
        for scene in self.doc["scenes"]:
            try:
                scene_v1_check.check(scene["utf8"].encode("utf-8"))
                reason = None
            except scene_v1_check.Invalid as error:
                reason = str(error)
            self.assertEqual(reason, scene["reason"], scene["name"])
            if "expectedDifference" in scene:
                self.assertNotEqual(scene["expectedDifference"]["swiftReason"], scene["reason"], scene["name"])

    def test_scene_fixtures_with_the_model(self):
        # Swift refuses a scene with `json` exactly when the decoder refuses its text (the other checks pass here).
        for scene in self.doc["scenes"]:
            swift = scene["expectedDifference"]["swiftReason"] if "expectedDifference" in scene else scene["reason"]
            refused = jd.decode(scene["utf8"].encode("utf-8")) is jd.Refused
            self.assertEqual(refused, swift == "json", scene["name"])

    def test_semantic_runner_skips_the_folder(self):
        self.assertIn("json-decode", semantic.OWN_MANIFEST)


class JSONDecodeSourceTests(unittest.TestCase):
    def test_decoder_uses_the_standard_library_only(self):
        for path in DECODER:
            text = path.read_text(encoding="utf-8")
            self.assertIsNone(re.search(r"^\s*(@\w+\s+)*import\s", text, re.M), path.name)

    def test_no_jsonserialization_decode_left_in_the_package(self):
        code = re.compile(r"^(?!\s*//).*JSONSerialization\.jsonObject", re.M)
        for path in SOURCES.rglob("*.swift"):
            self.assertIsNone(code.search(path.read_text(encoding="utf-8")), path.name)

    def test_sweep_generator_is_the_same_in_both_checks(self):
        blocks = [GENERATOR.search(p.read_text(encoding="utf-8")) for p in (CHECK, XCTEST)]
        self.assertTrue(all(blocks))
        self.assertEqual(blocks[0].group(0), blocks[1].group(0))


if __name__ == "__main__":
    unittest.main()

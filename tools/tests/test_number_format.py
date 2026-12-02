# SPDX-License-Identifier: Apache-2.0
"""Portability step 2 (numbers): the shared number-formatting fixtures and the Python copies of `MGPhysics.format`."""

import json
import math
from pathlib import Path
import re
import struct
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import mg_expr  # noqa: E402
import number_format as nf  # noqa: E402
import semantic_fixtures as semantic  # noqa: E402

SOURCES = nf.ROOT / "Sources" / "MartyGraphics"


def double(bits):
    return struct.unpack(">d", bytes.fromhex(bits))[0]


class NumberFormatTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.doc = json.loads(nf.CASES.read_text(encoding="utf-8"))

    def test_fixtures_are_current(self):
        self.assertEqual(nf.CASES.read_text(encoding="utf-8"), nf.render(nf.build()),
                         "run python3 tools/number_format.py --write")
        self.assertEqual(nf.main(["--check"]), 0)

    def test_fixture_shape(self):
        self.assertEqual(self.doc["format"], nf.FORMAT)
        self.assertEqual(tuple(self.doc["specs"]), nf.SPECS)
        self.assertEqual(tuple(self.doc["posixSpecs"]), nf.POSIX_SPECS)
        names = set(nf.SPECS) | {"POSIX " + spec for spec in nf.POSIX_SPECS} | {"label", "tick"}
        seen = set()
        for case in self.doc["cases"]:
            self.assertEqual(set(case), {"bits", "value", "why", "text"})
            self.assertRegex(case["bits"], r"^[0-9a-f]{16}$")
            self.assertNotIn(case["bits"], seen)
            seen.add(case["bits"])
            self.assertEqual(set(case["text"]), names)
            value = double(case["bits"])
            self.assertEqual(case["value"], repr(value))
            self.assertTrue(case["why"])

    def test_fixtures_cover_the_contract(self):
        values = [double(case["bits"]) for case in self.doc["cases"]]
        self.assertTrue(any(v == 0 and math.copysign(1, v) < 0 for v in values), "negative zero")
        self.assertTrue(any(math.isnan(v) for v in values) and any(math.isinf(v) for v in values), "nan and inf")
        self.assertTrue(any(abs(v) >= 1e21 for v in values if math.isfinite(v)), ">= 1e21")
        self.assertTrue(any(0 < abs(v) < 2.3e-308 for v in values), "subnormal")
        exact_ties = [v for v in values if abs(v) < 2 ** 52 and (v * 2).is_integer() and not v.is_integer()]
        self.assertGreaterEqual(len(exact_ties), 5, "exact halves")
        texts = [case["text"]["POSIX %.4g"] for case in self.doc["cases"]]
        self.assertTrue(any("E+" in t for t in texts) and any("E-" in t for t in texts), "%.4g exponent form")
        # The locale path is not printf %g; these cases show where they differ.
        differ = {case["value"] for case in self.doc["cases"]
                  if case["text"]["POSIX %.4g"] != "%.4g" % double(case["bits"])}
        for value in ("10000.0", "9999.5", "1.0635", "1.0645", "9.9995e-05", "12345.0", "nan", "inf"):
            self.assertIn(value, differ)

    def test_posix_model_rules(self):
        """The observed `en_US_POSIX` `%g` rules: shortest decimal, half to even, E form outside 1e-4...10^p."""
        self.assertEqual(nf.posix_general(10000.0, 4), "10000")
        self.assertEqual(nf.posix_general(10000.000000000002, 4), "1E+04")
        self.assertEqual(nf.posix_general(0.0001, 4), "0.0001")
        self.assertEqual(nf.posix_general(0.00009999999999999999, 4), "1E-04")
        self.assertEqual(nf.posix_general(1.0635, 4), "1.064")
        self.assertEqual(nf.posix_general(12345.0, 4), "1.234E+04")
        self.assertEqual(nf.posix_general(5e-324, 4), "5E-324")
        self.assertEqual(nf.posix_general(-0.0, 4), "-0")
        self.assertEqual(nf.tick(-0.0), "0")

    def test_python_mirrors_agree_with_the_fixtures(self):
        """`mg_expr.format_number` and the semantic runner's model mirror `MGPhysics.format(_, unit: "")`."""
        for case in self.doc["cases"]:
            value = double(case["bits"])
            with self.subTest(value=case["value"]):
                self.assertEqual(mg_expr.format_number(value), case["text"]["label"])
                self.assertEqual(semantic.model_format(value, ""), case["text"]["label"])
                self.assertEqual(nf.label(value), case["text"]["label"])
                self.assertEqual(nf.tick(value), case["text"]["tick"])
                for spec in nf.SPECS:
                    self.assertEqual(spec % value, case["text"][spec])

    def test_switched_call_sites_use_the_formatter(self):
        physics = (SOURCES / "MGPhysics.swift").read_text(encoding="utf-8")
        self.assertNotIn("String(format:", physics)
        self.assertIn("MGNumberFormat.label(v)", physics)
        drawing = (SOURCES / "MGVideoDrawing.swift").read_text(encoding="utf-8")
        tick = re.search(r"static func tick\(_ value: Double\) -> String \{(.*?)\n    \}", drawing, re.S)
        self.assertIsNotNone(tick)
        self.assertEqual(tick.group(1).strip(), "MGNumberFormat.tick(value)")
        self.assertNotIn("String(format:", drawing)

    def test_formatter_uses_the_standard_library_only(self):
        source = (SOURCES / "MGNumberFormat.swift").read_text(encoding="utf-8")
        self.assertIsNone(re.search(r"(?m)^\s*import\s", source))


if __name__ == "__main__":
    unittest.main()

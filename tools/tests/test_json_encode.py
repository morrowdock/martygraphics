# SPDX-License-Identifier: Apache-2.0
"""Portability step 2 (canonical encode): the shared fixtures, the Python model and the guards on the encoder."""

import json
from pathlib import Path
import random
import re
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import json_encode as je  # noqa: E402
import semantic_fixtures as semantic  # noqa: E402

SOURCES = je.ROOT / "Sources" / "MartyGraphics"
ENCODER = SOURCES / "MGJSONEncode.swift"
CHECK = je.ROOT / "tools" / "json-encode" / "check" / "main.swift"
XCTEST = je.ROOT / "Tests" / "MartyGraphicsTests" / "JSONEncodeTests.swift"
GENERATOR = re.compile(r"// BEGIN SWEEP GENERATOR.*?// END SWEEP GENERATOR\n", re.S)
BOM = chr(0xFEFF)


def case_text(case):
    if "hex" in case:
        return bytes.fromhex(case["hex"]).decode("utf-8")
    return case["text"]


def objects_of(value):
    """The key list of every object in an expanded value."""
    kind, payload = value
    if kind == "a":
        for v in payload:
            yield from objects_of(v)
    elif kind == "o":
        yield [k for k, _ in payload]
        for _, v in payload:
            yield from objects_of(v)


def exact(value):
    return all(je.is_exact_keys(keys) for keys in objects_of(value))


class JSONEncodeFixtureTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.doc = json.loads(je.CASES.read_text(encoding="utf-8"))
        cls.by_name = {c["name"]: c for c in cls.doc["cases"]}

    def test_fixtures_are_current(self):
        self.assertEqual(je.CASES.read_text(encoding="utf-8"), je.render(je.build()),
                         "run python3 tools/json_encode.py --write")
        self.assertEqual(je.main(["--check"]), 0)

    def test_fixture_shape(self):
        self.assertEqual(self.doc["format"], je.FORMAT)
        self.assertEqual(set(self.doc), {"format", "note", "cases"})
        self.assertEqual(len(self.by_name), len(self.doc["cases"]))
        self.assertGreaterEqual(len(self.doc["cases"]), 100)
        for case in self.doc["cases"]:
            keys = set(case) - {"foundation", "foundationUnstable"}
            self.assertIn(keys, ({"name", "why", "value", "text", "count"}, {"name", "why", "value", "hex", "count"}))
            self.assertTrue(case["why"])
            text = case_text(case)
            if "text" in case and text is not None:
                # JSON readers drop a leading U+FEFF from strings, so text that holds one is written as hex.
                self.assertNotIn(BOM, text)
            self.assertEqual(case["count"], None if text is None else len(text.encode("utf-8")), case["name"])

    def test_model_matches_every_fixture(self):
        for case in self.doc["cases"]:
            self.assertEqual(je.encode(je.expand(case["value"])), case_text(case), case["name"])

    def test_foundation_text_only_outside_the_domain(self):
        for case in self.doc["cases"]:
            inside = exact(je.expand(case["value"]))
            if case.get("foundationUnstable"):
                self.assertIs(case["foundationUnstable"], True)
                self.assertIn(case["name"], je.UNSTABLE)
                self.assertFalse(inside, case["name"])
                self.assertNotIn("foundation", case)
            if "foundation" not in case:
                continue
            # A recorded difference: a key outside the domain, the same members and size, another order.
            self.assertFalse(inside, case["name"])
            self.assertIn(case["name"], je.FOUNDATION)
            text = case_text(case)
            self.assertNotEqual(case["foundation"], text)
            self.assertEqual(len(case["foundation"].encode("utf-8")), case["count"])
            self.assertEqual(json.loads(case["foundation"]), json.loads(text))

    def test_fixtures_cover_the_contract(self):
        text = {name: case_text(case) for name, case in self.by_name.items()}
        self.assertEqual(text["number 0.1"], "0.10000000000000001")
        self.assertEqual(text["number -0.0"], "-0")
        self.assertEqual(text["number 1e+17"], "1e+17")
        self.assertEqual(text["number 9.999999999999998e+16"], "99999999999999984")
        self.assertEqual(text["number 1e+23"], "9.9999999999999992e+22")
        self.assertEqual(text["number 0.0001"], "0.0001")
        self.assertEqual(text["number 1e-05"], "1.0000000000000001e-05")
        self.assertEqual(text["number 5e-324"], "4.9406564584124654e-324")
        self.assertEqual(text["number 2.9802322387695312e-08"], "2.9802322387695312e-08")
        self.assertIsNone(text["refused nan"])
        self.assertIsNone(text["refused nested minus-infinity"])
        self.assertEqual(text["bools-and-numbers"], "[true,1,false,0]")
        self.assertEqual(text["string 61.2f.62"], '"a/b"')
        controls = text["string " + ".".join("%x" % i for i in range(32))]
        self.assertTrue(controls.startswith('"' + chr(92) + "u0000"))
        self.assertIn(chr(92) + "b" + chr(92) + "t" + chr(92) + "n" + chr(92) + "u000b" + chr(92) + "f" + chr(92) + "r", controls)
        self.assertEqual(text["string 2028.2029"], '"' + chr(0x2028) + chr(0x2029) + '"')
        self.assertEqual(text["string feff.61"], '"' + BOM + 'a"')
        self.assertEqual(text["keys case"], '{"a":null,"A":null,"b":null,"B":null,"z":null,"Z":null}')
        self.assertTrue(text["keys numeric"].startswith('{"a":null,"a0":null,"a1":null,"a2":null,"a9b":null,'))
        self.assertEqual(text["outside cycle"], '{"00a":null,"0a' + chr(127) + '":null,"0A":null}')
        self.assertIsNotNone(text["depth 64 arrays"])
        self.assertIsNone(text["depth 65 arrays"])
        self.assertIsNotNone(text["depth 64 objects"])
        self.assertIsNone(text["depth 65 objects"])

    def test_semantic_runner_skips_the_folder(self):
        self.assertIn("json-encode", semantic.OWN_MANIFEST)


class KeyOrderTests(unittest.TestCase):
    def test_rules(self):
        order = ["", " ", "_", "-", "~a", "$a", "0", "00", "01", "1", "9", "10", "a", "A", "a01b", "a9", "a10", "b"]
        for i, a in enumerate(order):
            for b in order[i + 1:]:
                self.assertEqual(je.key_compare(a, b), -1, (a, b))
                self.assertEqual(je.key_compare(b, a), 1, (a, b))
        # Numbers by value; Foundation's comparator reads 2^64 as 0 (a UInt64 that wraps).
        self.assertEqual(je.key_compare("18446744073709551616", "1"), 1)
        self.assertEqual(je.apple_compare("18446744073709551616", "1"), -1)
        self.assertTrue(je.is_exact("a" * 64) and not je.is_exact("a" * 65))
        self.assertTrue(je.is_exact("x" + "9" * 19) and not je.is_exact("x" + "9" * 20))
        self.assertFalse(je.is_exact("caf" + chr(0xE9)))
        self.assertFalse(je.is_exact_keys(["a1", "a01"]))
        self.assertTrue(je.is_exact_keys(["wheel01", "wheel02", "wheel10", "Title", "title"]))

    def test_foundation_comparator_is_not_transitive(self):
        cycle = ["0A", "00a", "0a" + chr(127)]
        self.assertEqual([je.apple_compare(cycle[i], cycle[(i + 1) % 3]) for i in range(3)], [-1, -1, -1])
        self.assertFalse(je.is_exact_keys(cycle))
        self.assertEqual(je.sorted_keys(cycle), ["00a", "0a" + chr(127), "0A"])
        self.assertEqual(je.sorted_keys(list(reversed(cycle))), ["00a", "0a" + chr(127), "0A"])

    def test_total_order(self):
        rng = random.Random(0x4B4559)
        alphabet = "aAbBzZ0019_-. !~$" + chr(1) + chr(9) + chr(127) + chr(0xE9) + chr(0x4E2D)
        for _ in range(20000):
            a, b, c = ("".join(rng.choice(alphabet) for _ in range(rng.randrange(7))) for _ in range(3))
            ab, bc, ac = je.key_compare(a, b), je.key_compare(b, c), je.key_compare(a, c)
            self.assertEqual(ab, -je.key_compare(b, a), (a, b))
            self.assertEqual(ab == 0, a == b, (a, b))
            if ab < 0 and bc < 0:
                self.assertLess(ac, 0, (a, b, c))

    def test_equals_foundation_in_the_domain(self):
        # In the domain Foundation's comparator never records a zero-padding tie, so it is the total order.
        rng = random.Random(0x444F4D)
        alphabet = "aAbBzZ0019_-.,!~$ " + chr(1) + chr(9) + chr(127)
        compared = 0
        for _ in range(50000):
            a, b = ("".join(rng.choice(alphabet) for _ in range(rng.randrange(8))) for _ in range(2))
            if a == b or not je.is_exact_keys([a, b]):
                continue
            compared += 1
            self.assertEqual(je.apple_compare(a, b), je.key_compare(a, b), (a, b))
        self.assertGreater(compared, 30000)


class JSONEncodeSourceTests(unittest.TestCase):
    def test_encoder_uses_the_standard_library_only(self):
        text = ENCODER.read_text(encoding="utf-8")
        self.assertIsNone(re.search(r"^\s*(@\w+\s+)*import\s", text, re.M))
        code = "\n".join(line for line in text.splitlines() if not line.lstrip().startswith("//"))
        for name in ("JSONSerialization", "NSString", "Data(", "Locale", "CharacterSet"):
            self.assertNotIn(name, code)

    def test_sweep_generator_is_the_same_in_both_checks(self):
        blocks = [GENERATOR.search(p.read_text(encoding="utf-8")) for p in (CHECK, XCTEST)]
        self.assertTrue(all(blocks))
        self.assertEqual(blocks[0].group(0), blocks[1].group(0))


if __name__ == "__main__":
    unittest.main()

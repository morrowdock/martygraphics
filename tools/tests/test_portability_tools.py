# SPDX-License-Identifier: Apache-2.0
"""The portability map stays current and the semantic fixtures keep their Python-checkable meaning."""

import copy
import importlib.util
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from unittest.mock import patch

TOOLS = Path(__file__).resolve().parents[1]


def load(name):
    spec = importlib.util.spec_from_file_location(name, TOOLS / f"{name}.py")
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


sys.path.insert(0, str(TOOLS))
portability_map = load("portability_map")
semantic = load("semantic_fixtures")


class PortabilityMapTests(unittest.TestCase):
    def test_python_import_inventory_ignores_embedded_swift(self):
        rows = dict(portability_map.python_rows())
        imports = rows["tools/verify_release_install.py"]
        self.assertIn("subprocess", imports)
        self.assertNotIn("Foundation", imports)
        self.assertNotIn("MartyGraphics", imports)

    def test_generated_block_is_current(self):
        result = subprocess.run([sys.executable, str(TOOLS / "portability_map.py"), "--check"],
                                capture_output=True, text=True)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_build_outputs_are_not_scanned(self):
        # A Mac run builds tools/SceneValidator before this suite; SwiftPM leaves generated Swift (resource accessors,
        # test runners) in its .build folder. Hidden folders are build outputs or environments, never sources.
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            for name in ["Sources/Kit/Kit.swift", "tools/Pkg/Sources/Tool/main.swift", "tools/run.py",
                         "tools/Pkg/.build/debug/Kit.build/DerivedSources/resource_bundle_accessor.swift",
                         "tools/Pkg/.swiftpm/xcode/Generated.swift", "tools/.venv/lib/site.py"]:
                (root / name).parent.mkdir(parents=True, exist_ok=True)
                (root / name).write_bytes(b"import Foundation\n" if name.endswith(".swift") else b"import os\n")
            with patch.object(portability_map, "ROOT", root):
                self.assertEqual([portability_map.rel(p) for p in portability_map.swift_files()],
                                 ["Sources/Kit/Kit.swift", "tools/Pkg/Sources/Tool/main.swift"])
                self.assertEqual([path for path, _ in portability_map.python_rows()], ["tools/run.py"])

    def test_strip_hides_comments_and_strings(self):
        code = portability_map.strip_swift('let a = "CGFloat" // CGPoint\n/* SCNNode */ let b: CGSize\n')
        self.assertNotIn("CGFloat", code)
        self.assertNotIn("CGPoint", code)
        self.assertNotIn("SCNNode", code)
        self.assertIn("CGSize", code)
        self.assertEqual(code.count("\n"), 2)

    def test_local_names_are_not_platform_symbols(self):
        files = {f["path"]: f for f in portability_map.scan()}
        explainer = files["Sources/MartyGraphics/Explainer/MGExplainer.swift"]
        self.assertNotIn("SwiftUI", explainer["symbols"])   # its nested `enum View` is not SwiftUI
        self.assertIn("CoreGraphics", files["Sources/MartyGraphics/MGLayout.swift"]["symbols"])

    def test_core_candidates_exist(self):
        for path in portability_map.CORE:
            self.assertTrue((portability_map.ROOT / path).is_file(), path)


class SemanticFixtureTests(unittest.TestCase):
    def test_missing_corpus_fails(self):
        with patch.object(semantic, "FIXTURES", TOOLS / "missing_semantic_fixtures"):
            totals, failures = semantic.run()
        self.assertEqual(totals["fixtures"], 0)
        self.assertTrue(failures)

    def test_corpus_passes(self):
        totals, failures = semantic.run()
        self.assertEqual(failures, [])
        self.assertGreater(totals["fixtures"], 50)
        self.assertGreater(totals["pending"], 0)

    def doc(self):
        return {"format": semantic.FORMAT, "input": {"utf8": '{"v":1,"items":[{"id":"a","k":"body","at":[1,1]}]}'},
                "entry": "MGParser.scene(data:)",
                "expect": [{"check": "outcome", "expect": {"result": "accept"}, "python": "checked", "swift": "pending-mac"}]}

    def test_parity_claims_fail_closed(self):
        semantic.validate_shape(self.doc())
        for swift in ("confirmed", "pass", "not-applicable"):
            doc = self.doc()
            doc["expect"][0]["swift"] = swift
            with self.assertRaises(semantic.Mismatch):
                semantic.validate_shape(doc)

    def test_closed_keys(self):
        doc = self.doc()
        doc["parity"] = True
        with self.assertRaises(semantic.Mismatch):
            semantic.validate_shape(doc)
        doc = self.doc()
        doc["expect"][0]["verified"] = True
        with self.assertRaises(semantic.Mismatch):
            semantic.validate_shape(doc)

    def test_python_cannot_claim_swift_only_checks(self):
        doc = self.doc()
        doc["expect"][0] = {"check": "resolved", "expect": {}, "python": "checked", "swift": "pending-mac"}
        with self.assertRaises(semantic.Mismatch):
            semantic.validate_shape(doc)

    def test_wrong_reason_is_reported(self):
        doc = self.doc()
        doc["input"] = {"utf8": '{"v":2,"items":[{"id":"a","k":"body","at":[1,1]}]}'}
        doc["expect"][0]["expect"] = {"result": "reject", "reason": "scene.dim"}
        data, _ = semantic.materialize(doc["input"], semantic.FIXTURES)
        with self.assertRaises(semantic.Mismatch):
            semantic.check_entry(doc["expect"][0], data, None)

    def patch(self, text):
        return self.patch_entry({"utf8": text})

    def patch_entry(self, entry):
        scene = b'{"v":1,"title":"Dot","items":[{"id":"a","k":"body","at":[1,1]}]}'
        row = semantic.model_patches(scene, [entry])[0]
        return row.get("reason", "accept"), row["title"]

    def test_patch_model_keeps_the_first_repeated_value(self):
        # MGPatch.parse decodes like every JSON Data entry point: only scenes refuse a repeated key.
        self.assertEqual(self.patch('{"v":1,"ops":[{"op":"title","title":"First","title":7}]}'), ("accept", "First"))
        self.assertEqual(self.patch('{"v":1,"v":2,"rev":0,"ops":[{"op":"title","title":"B"}],"rev":5}'), ("accept", "B"))

    def test_patch_model_reason_names_are_bounded(self):
        # MGParser.reasonKeys: at most four names, and `?` for a name that is not 1 to 24 ASCII letters, digits or _.
        op = '{"op":"title","title":"B"}'
        cases = {'{"v":1,"ops":[%s],"a b":1,"zz":2,"c":3,"d":4,"e":5}' % op: "patch.unknown.?,c,d,e",
                 '{"v":1,"ops":[{"op":"x y"}]}': "patch.op.?",
                 '{"v":1,"ops":[{"op":"%s"}]}' % ("q" * 25): "patch.op.?",
                 '{"v":1,"ops":[{"op":"zap"}]}': "patch.op.zap",
                 '{"v":1,"ops":[{"op":"title","title":"B","é":1}]}': "patch.title.unknown.?"}
        for text, reason in cases.items():
            with self.subTest(text=text):
                self.assertEqual(self.patch(text), (reason, "Dot"))

    def test_patch_model_decodes_like_swift(self):
        # Each outcome was read from MGPatch.parse and MGScene.applying in a Linux build of the Swift sources.
        op = '"ops":[{"op":"title","title":"B"}]'
        cases = {'{"v":1,"v":1e999,%s}' % op: "patch.json",           # +inf refuses the text, also in a dropped value
                 '{"v":1,"v":-1e999,%s}' % op: "accept",              # -inf refuses only a value that is kept
                 '{"v":1,"\ufeffv":2,%s}' % op: "accept",             # one leading U+FEFF is dropped from a key
                 '{"\ufeffv":1,"v":2,%s}' % op: "accept",
                 '{"v":1,"\ufeffrev":7,%s}' % op: "patch.stale",
                 '{"v":1,"ops":[{"op":"title","title":"\ufeffB"}]}': "accept",
                 '{"v":1,"\u00e9":1,"e\u0301":2,%s}' % op: "patch.unknown.?",
                 '{"v":1,%s,}' % op: "accept",
                 '{"v":1e00000,%s}' % op: "patch.json",
                 '{"v":1,"ops":[{"op":"title","title":"\\ud800"}]}': "patch.json",
                 "null": "patch.json", "[1]": "patch.object",
                 '{"v":1,"ops":%s%s}' % ("[" * 64, "]" * 64): "patch.depth"}
        for text, outcome in cases.items():
            with self.subTest(text=ascii(text[:70])):
                self.assertEqual(self.patch(text), (outcome, "B" if outcome == "accept" else "Dot"))

    def test_patch_size_counts_the_swift_number_spelling(self):
        # 400 times 0.1 is 1.6 KB of input, but 0.10000000000000001 in canonical JSON, so over 4 KiB.
        text = '{"v":1,"ops":[{"op":"camera","camera":{"zoom":[%s1]}}]}' % ("0.1," * 400)
        self.assertLess(len(text), semantic.PATCH_BYTES)
        self.assertEqual(self.patch(text), ("patch.object", "Dot"))
        self.assertEqual(self.patch(text.replace("0.1,", "0.5,")), ("camera.zoom", "Dot"))

    def test_patch_model_refuses_numbers_out_of_range(self):
        for number in ("1e999", "-1e999", "NaN"):
            with self.subTest(number=number):
                self.assertEqual(self.patch('{"v":1,"rev":%s,"ops":[{"op":"title","title":"B"}]}' % number), ("patch.json", "Dot"))

    def test_direct_patch_refusals_are_rows(self):
        # MGJSON.checkEntry: a number no double holds, then the nesting. What no MGJSON holds is patch.json.
        def step(index):
            return {"v": 1, "ops": [{"op": "step", "index": index}]}

        def camera(levels, value=1):
            for _ in range(levels):
                value = [value]
            return {"v": 1, "ops": [{"op": "camera", "camera": value}]}

        title = [{"op": "title", "title": "B"}]
        cycle = []
        cycle += [cycle, cycle]
        cases = [(step(10 ** 309), "patch.number"), (step(-10 ** 5000), "patch.number"),
                 (step(float("nan")), "patch.number"), (step(float("-inf")), "patch.number"),
                 ({"v": 1, "rev": 10 ** 309, "ops": title}, "patch.number"), (camera(1, 10 ** 309), "patch.number"),
                 (step(10 ** 308), "patch.step"), (step(True), "patch.step"), ({"v": True, "ops": title}, "patch.ops"),
                 # The patch, its ops and the op are three levels: 61 more make the limit of 64.
                 (camera(61), "camera"), (camera(62), "patch.depth"), (camera(5000), "patch.depth"),
                 (camera(62, float("nan")), "patch.number"), (camera(0, cycle), "patch.depth"),
                 ({"v": 1, "ops": title, 1: 1}, "patch.json"), (camera(1, {1: 1}), "patch.json"),
                 ({"v": 1, "ops": [{"op": "title", "title": chr(0xD800)}]}, "patch.json"),
                 ({"v": 1, "ops": title, chr(0xD800): 1}, "patch.json"), (camera(1, {1}), "patch.json"),
                 (b"{}", "patch.json"), ({"utf8": chr(0xD800)}, "patch.json"), ({"utf8": 5}, "patch.missing"),
                 ({"v": 1, "ops": title}, "accept"),
                 ({"v": 1, "ops": title + [{"op": "set", "id": "a", "key": "at", "value": (2, 2)}]}, "accept")]
        for index, (entry, outcome) in enumerate(cases):
            with self.subTest(case=index, outcome=outcome):
                self.assertEqual(self.patch_entry(entry), (outcome, "B" if outcome == "accept" else "Dot"))

    def test_raw_patch_with_a_long_integer_is_refused(self):
        for sign in ("", "-"):
            with self.subTest(sign=sign):
                text = '{"v":1,"rev":%s%s,"ops":[{"op":"title","title":"B"}]}' % (sign, "1" * 4301)
                self.assertEqual(self.patch(text), ("patch.json", "Dot"))

    def test_format_model(self):
        cases = {0.004: "0", -0.004: "0", 12.25: "12.2", 99999.5: "100000", 1234.5: "1234", 9.999: "10"}
        for value, text in cases.items():
            self.assertEqual(semantic.model_format(value, ""), text, value)
        self.assertEqual(semantic.model_format(30, "°"), "30°")
        self.assertEqual(semantic.model_format(float("nan"), "N"), "—")

    def test_failed_patch_keeps_scene(self):
        scene = b'{"v":1,"items":[{"id":"dot","k":"body","at":[3,4]}]}'
        rows = semantic.model_patches(scene, [
            {"v": 1, "ops": [{"op": "title", "title": "Kept"}]},
            {"v": 1, "rev": 1, "ops": [{"op": "title", "title": "Lost"}, {"op": "set", "id": "dot", "key": "at", "value": [99, 4]}]},
        ])
        self.assertEqual([r["result"] for r in rows], ["accept", "reject"])
        self.assertEqual(rows[1]["reason"], "body.at")
        self.assertEqual((rows[1]["revision"], rows[1]["title"]), (1, "Kept"))

    def test_patch_model_does_not_mutate_input(self):
        root = {"v": 1, "items": [{"id": "dot", "k": "body", "at": [3, 4]}]}
        before = copy.deepcopy(root)
        with self.assertRaises(semantic.PatchError):
            semantic.apply_patch(root, 0, [{"op": "set", "id": "dot", "key": "at", "value": [99, 4]}], None)
        self.assertEqual(root, before)

    def test_inline_padding(self):
        data, _ = semantic.materialize({"utf8": "{}", "padToBytes": 5}, semantic.FIXTURES)
        self.assertEqual(data, b"{}   ")
        with self.assertRaises(semantic.Mismatch):
            semantic.materialize({"utf8": "{}", "hex": "00"}, semantic.FIXTURES)
        with self.assertRaises(semantic.Mismatch):
            semantic.materialize("../../../README.md", semantic.FIXTURES)

    def test_expected_files_are_json(self):
        for path in semantic.FIXTURES.rglob("*.json"):
            json.loads(path.read_text(encoding="utf-8"))


if __name__ == "__main__":
    unittest.main()

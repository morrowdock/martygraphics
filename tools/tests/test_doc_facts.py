# SPDX-License-Identifier: Apache-2.0
"""Facts the pages state about the format match the sources, and links to a heading in this repository resolve."""

from pathlib import Path
import json
import re
import subprocess
import sys
import tempfile
import time
import unicodedata
import unittest
from urllib.parse import unquote, urlsplit

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))

import scene_v1_check  # noqa: E402
import validate_local  # noqa: E402

FENCE = re.compile(r" {0,3}(`{3,}|~{3,})")
# One choice of two options: `x` with `y`, or `r`.
CURVE_FORMS = [[["x", "y"], ["r"]]]
HEADING = re.compile(r" {0,3}#{1,6}[ \t]+(.*)")
# `[text](target)`, the target with at most one level of parentheses. The classes exclude the opening brackets, so many
# unclosed ones cost linear time.
INLINE_LINK = re.compile(r"\[([^\[\]]*)\]\((?:[^()]|\([^()]*\))*\)")


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


def anchors(text):
    """The fragments GitHub makes for the headings of a page, plus explicit `<a id>` names. Repeats are numbered as
    github-slugger does: a number that an earlier heading already has is skipped."""
    found, seen, fence = set(), {}, None
    for line in text.splitlines():
        mark = FENCE.match(line)
        if mark:
            if fence is None:
                fence = mark[1]
            elif mark[1][0] == fence[0] and len(mark[1]) >= len(fence):
                fence = None
            continue
        if fence:
            continue
        found.update(re.findall(r'<a (?:id|name)="([^"]+)"', line))
        heading = HEADING.match(line)
        if heading:
            title = INLINE_LINK.sub(r"\1", heading[1].strip().rstrip("#").rstrip()).lower()
            slug = "".join(c for c in title if c in " -_" or unicodedata.category(c)[0] in "LMN").replace(" ", "-")
            name = slug
            while name in seen:
                seen[slug] += 1
                name = f"{slug}-{seen[slug]}"
            seen[name] = 0
            found.add(name)
    return found


def kinds():
    """The wire names of `MGKind`, in source order."""
    source = read("Sources/MartyGraphics/MGModel.swift")
    body = source[source.index("public enum MGKind"):source.index("public static let in3D")]
    cases = re.findall(r"^    case (.+)$", body, re.M)
    return [match[2] or match[1] for line in cases for match in re.finditer(r'(\w+)(?: = "(\w+)")?', line)]


def alternatives(rule):
    """The either/or keys of an item schema: each choice is a list of options, each option a list of keys."""
    return [[option["required"] for option in part["oneOf"]] for part in rule.get("allOf", ()) if "oneOf" in part]


def broken_heading_links(root, names):
    """`page: link` for each link to a Markdown page in the repository whose fragment is not one of its headings."""
    root, cache, broken = root.resolve(), {}, []
    for name in names:
        page = root / name
        for link in validate_local.markdown_links(page.read_text(encoding="utf-8")):
            split = urlsplit(link)
            target = (page.parent / unquote(split.path)).resolve() if split.path else page
            if split.scheme or not split.fragment or target.suffix != ".md":
                continue
            if target not in cache:
                cache[target] = anchors(target.read_text(encoding="utf-8"))
            if unquote(split.fragment) not in cache[target]:
                broken.append(f"{name}: {link}")
    return broken


class DocFacts(unittest.TestCase):
    def test_kinds_reader(self):
        schema = json.loads(read("docs/schemas/scene-v1.draft.schema.json"))
        refs = [rule["$ref"].rpartition("/")[2] for rule in schema["$defs"]["item"]["oneOf"]]
        self.assertEqual(sorted(kinds()), sorted(refs))

    def test_concepts_lists_every_kind_and_its_required_keys(self):
        page = read("docs/CONCEPTS.md")
        section = page[page.index("## Items"):page.index("## Steps")]
        rows = dict(re.findall(r"^\| `(\w+)` \| .+ \| ([^|]+) \|$", section, re.M))
        self.assertEqual(list(rows), kinds())
        schema = json.loads(read("docs/schemas/scene-v1.draft.schema.json"))["$defs"]
        for kind, cell in rows.items():
            with self.subTest(kind=kind):
                choices = alternatives(schema[kind]) + CURVE_FORMS * (kind == "curve")
                stated = set(schema[kind]["required"]) - {"id", "k"}
                stated.update(key for choice in choices for option in choice for key in option)
                self.assertEqual(set(re.findall(r"`(\w+)`", cell)), stated)
                for first, second in choices:
                    self.assertRegex(cell, rf"`{first[-1]}`[^`]*\bor `{second[0]}`")

    def test_curve_forms(self):
        # MGParser refuses any other mix with `curve.form`; the schema cannot say so, so the checker is asked.
        curve = {"id": "c", "k": "curve", "at": [1, 1], "w": 4, "h": 4, "xr": [-2, 2], "yr": [-2, 2]}
        values = {"x": "cos(theta)", "y": "sin(theta)", "r": "1"}
        accepted = []
        for keys in ("", "x", "y", "r", "xy", "xr", "yr", "xyr"):
            item = curve | {key: values[key] for key in keys}
            try:
                scene_v1_check.check(json.dumps({"v": 1, "items": [item]}).encode())
                accepted.append(list(keys))
            except scene_v1_check.Invalid as error:
                self.assertEqual(str(error), "curve.form", keys)
        self.assertEqual(sorted(accepted), sorted(CURVE_FORMS[0]))

    def test_concepts_names_every_scene_key(self):
        page = read("docs/CONCEPTS.md")
        section = page[page.index("## The scene"):page.index("**Coordinates.**")]
        schema = json.loads(read("docs/schemas/scene-v1.draft.schema.json"))
        self.assertEqual({key for key in schema["properties"] if f"`{key}`" not in section}, set())

    def test_stated_kind_counts(self):
        for path, pattern in (("README.md", r"(\d+) item kinds"), ("docs/FAQ.md", r"\[(\d+) kinds\]")):
            with self.subTest(path=path):
                self.assertEqual(re.findall(pattern, read(path)), [str(len(kinds()))])

    def test_anchor_names(self):
        page = "# A `b.c`: d\n## Same\n## Same\n```\n# not one\n```\n## [Link](x.md) + é_1\n"
        self.assertEqual(anchors(page), {"a-bc-d", "same", "same-1", "link--é_1"})
        self.assertEqual(anchors("# [A](b_(c).md) d\n"), {"a-d"})

    def test_repeated_headings_never_share_an_anchor(self):
        self.assertEqual(anchors("# Here\n# Here\n# Here-1\n"), {"here", "here-1", "here-1-1"})
        self.assertEqual(anchors("# Here-1\n# Here\n# Here\n"), {"here-1", "here", "here-2"})

    def test_unclosed_delimiters_take_linear_time(self):
        # Eight times the text takes about 8 times as long when linear and up to 64 times when quadratic.
        def seconds(text):
            best = float("inf")
            for _ in range(5):
                start = time.perf_counter()
                anchors(text)
                best = min(best, time.perf_counter() - start)
            return best

        for part in ("[", "[a](", "[a](b(", '<a id="'):
            with self.subTest(part=part):
                short, long = ("# " + part * (size // len(part)) for size in (4_000, 32_000))
                self.assertLess(seconds(long), 24 * seconds(short))

    def test_broken_heading_links_are_found(self):
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            (root / "docs").mkdir()
            (root / "docs/b.md").write_text("# There\n[up](../a.md#top) [gone](../a.md#gone)\n", encoding="utf-8")
            (root / "a.md").write_text("# Top\n[ok](docs/b.md#there) [bad](docs/b.md#here) [in](#top) [out](#nope)\n"
                                       "[web](https://example.org/x.md#any) [source](b.swift#L1)\n", encoding="utf-8")
            self.assertEqual(broken_heading_links(root, ["a.md", "docs/b.md"]),
                             ["a.md: docs/b.md#here", "a.md: #nope", "docs/b.md: ../a.md#gone"])

    def test_heading_links_resolve(self):
        pages = subprocess.check_output(["git", "ls-files", "-z", "*.md"], cwd=ROOT).decode().split("\0")
        self.assertEqual(broken_heading_links(ROOT, filter(None, pages)), [])


if __name__ == "__main__":
    unittest.main()

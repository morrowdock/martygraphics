# SPDX-License-Identifier: Apache-2.0
"""Facts the pages state about the format match the sources, and links to a heading in this repository resolve."""

from pathlib import Path
import json
import re
import subprocess
import sys
import unicodedata
import unittest
from urllib.parse import unquote, urlsplit

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT / "tools"))

import validate_local  # noqa: E402

FENCE = re.compile(r" {0,3}(`{3,}|~{3,})")
HEADING = re.compile(r" {0,3}#{1,6}[ \t]+(.*)")


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


def anchors(text):
    """The fragments GitHub makes for the headings of a page, repeats numbered, plus explicit `<a id>` names."""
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
            title = re.sub(r"\[([^\]]*)\]\([^)]*\)", r"\1", heading[1].strip().rstrip("#").rstrip()).lower()
            slug = "".join(c for c in title if c in " -_" or unicodedata.category(c)[0] in "LMN").replace(" ", "-")
            repeat = seen.get(slug, 0)
            seen[slug] = repeat + 1
            found.add(f"{slug}-{repeat}" if repeat else slug)
    return found


def kinds():
    """The wire names of `MGKind`, in source order."""
    source = read("Sources/MartyGraphics/MGModel.swift")
    body = source[source.index("public enum MGKind"):source.index("public static let in3D")]
    cases = re.findall(r"^    case (.+)$", body, re.M)
    return [match[2] or match[1] for line in cases for match in re.finditer(r'(\w+)(?: = "(\w+)")?', line)]


class DocFacts(unittest.TestCase):
    def test_kinds_reader(self):
        schema = json.loads(read("docs/schemas/scene-v1.draft.schema.json"))
        refs = [rule["$ref"].rpartition("/")[2] for rule in schema["$defs"]["item"]["oneOf"]]
        self.assertEqual(sorted(kinds()), sorted(refs))

    def test_concepts_lists_every_kind_and_its_required_keys(self):
        page = read("docs/CONCEPTS.md")
        section = page[page.index("## Items"):page.index("## Steps")]
        rows = dict(re.findall(r"^\| `(\w+)` \| .+ \| (.+) \|$", section, re.M))
        self.assertEqual(list(rows), kinds())
        schema = json.loads(read("docs/schemas/scene-v1.draft.schema.json"))["$defs"]
        for kind, cell in rows.items():
            with self.subTest(kind=kind):
                required = set(schema[kind]["required"]) - {"id", "k"}
                self.assertLessEqual(required, set(re.findall(r"`(\w+)`", cell)))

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

    def test_heading_links_resolve(self):
        pages = subprocess.check_output(["git", "ls-files", "-z", "*.md"], cwd=ROOT).decode().split("\0")
        cache, broken, checked = {}, [], 0
        for name in filter(None, pages):
            page = ROOT / name
            for link in validate_local.markdown_links(page.read_text(encoding="utf-8")):
                split = urlsplit(link)
                target = (page.parent / unquote(split.path)).resolve() if split.path else page
                if split.scheme or not split.fragment or target.suffix != ".md":
                    continue
                checked += 1
                if target not in cache:
                    cache[target] = anchors(target.read_text(encoding="utf-8"))
                if unquote(split.fragment) not in cache[target]:
                    broken.append(f"{name}: {link}")
        self.assertEqual(broken, [])
        self.assertGreater(checked, 100)


if __name__ == "__main__":
    unittest.main()

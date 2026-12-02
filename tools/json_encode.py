# SPDX-License-Identifier: Apache-2.0
"""Portability step 2 (canonical encode): the shared fixtures and a Python copy of `MGJSONEncode`.

`docs/fixtures/semantics/json-encode/cases.json` lists `MGJSON` values and the canonical text that
`JSONSerialization.data(withJSONObject: value.any, options: [.sortedKeys, .withoutEscapingSlashes,
.fragmentsAllowed])` writes for them on macOS 27.2.1 (`MGJSON.canonicalData`), with its size
(`canonicalByteCount`). This file is a third copy of the rules, after the Swift `MGJSONEncode` and Foundation:

- numbers: C `printf("%.17g")`; Python's `%` operator rounds the exact binary value once, half to even, as printf
  does, and at 17 digits Apple's `%g` tie quirk cannot occur (an exact tie keeps a 2 or a 7);
- strings: `"` and `\\` escaped, `\\b \\t \\n \\f \\r`, other controls below U+0020 as `\\u00xx`, everything else as UTF-8;
- keys: `key_compare`, the total order of `MGJSONKeyOrder` (ICU root primary weights, then case, then code points).
  It equals Foundation's order for the keys of an object in the exact domain (`is_exact_keys`). `apple_compare` is a
  model of Foundation's own comparator (CoreFoundation's `CFStringCompareWithOptionsAndLocale` with `numeric`,
  `caseInsensitive`, `forcedOrdering` and a locale), which agreed with 416,384 measured ASCII pairs. It is not
  transitive (`0A` < `00a` < `0a` DEL < `0A`), so it is only used to check the domain (see
  docs/PORTABILITY-STEP2-ENCODE.md).

Value nodes: `["n"]`, `["t"]`, `["f"]`, `["d", "<16 hex digits of the bit pattern>"]`, `["s", text]`,
`["a", [node, ...]]`, `["o", [[key, node], ...]]` and `["nest", "a" or "o", depth, node]` (that many arrays, or
objects with the key `"k"`, around `node`). A text or key with U+FEFF is written `{"scalars": "feff.61"}`, because JSON
readers drop a leading U+FEFF from strings. `text` is the canonical text (`hex` when it holds U+FEFF), `null` when
the value is refused (a non-finite number, nesting over 64). Where Foundation's order differs (keys outside the exact
domain), `foundation` holds Foundation's text, measured on macOS 27.2.1; `foundationUnstable` marks a case where
Foundation's comparator is not transitive, so its order can change between processes and only the size is compared.

    python3 tools/json_encode.py --write   # regenerate the fixtures
    python3 tools/json_encode.py --check   # exit 1 when they are stale
"""

import argparse
import functools
import json
from pathlib import Path
import struct
import sys

ROOT = Path(__file__).resolve().parents[1]
CASES = ROOT / "docs" / "fixtures" / "semantics" / "json-encode" / "cases.json"
FORMAT = "mg-json-encode/1"
MAX_DEPTH = 64
MASK = (1 << 64) - 1
SYMBOLS = "\t\n\x0b\x0c\r _-,;:!?.'\"()[]{}@*/\\&#%`^+<=>|~$"
RANK = {c: i for i, c in enumerate(SYMBOLS)}
PUNCTUATION = set("!\"#%&'()*,-./:;?@[\\]_{}")


# ---------------------------------------------------------------- key order

def _digit(c):
    return "0" <= c <= "9"


def _lower(c):
    return chr(ord(c) + 32) if "A" <= c <= "Z" else c


def _elements(s):
    """ICU root weights for the ASCII subset: (group, weight, case) per element; controls are ignorable."""
    out = []
    i = 0
    while i < len(s):
        c = s[i]
        if _digit(c):
            j = i
            while j < len(s) and _digit(s[j]):
                j += 1
            v = s[i:j].lstrip("0")
            out.append(((1, len(v), v), False))
            i = j
            continue
        if c in RANK:
            out.append(((0, RANK[c]), False))
        elif ("a" <= c <= "z") or ("A" <= c <= "Z"):
            out.append(((2, _lower(c)), c <= "Z"))
        elif ord(c) >= 128:
            out.append(((3, ord(c)), False))
        i += 1
    return out


def _cmp(x, y):
    return (x > y) - (x < y)


def _collate(a, b):
    ea, eb = _elements(a), _elements(b)
    for x, y in zip(ea, eb):
        if x[0] != y[0]:
            return _cmp(x[0], y[0])
    if len(ea) != len(eb):
        return _cmp(len(ea), len(eb))
    for x, y in zip(ea, eb):
        if x[1] != y[1]:
            return 1 if x[1] else -1
    return _cmp([ord(c) for c in a], [ord(c) for c in b])


def _back(s, at):
    if at == 0:
        return 0
    k = at - 1
    while k > 0 and s[k] in PUNCTUATION:
        k -= 1
    return k


def apple_compare(a, b):
    """-1, 0 or 1: a model of Foundation's comparator for ASCII keys (not transitive; checks only)."""
    i = j = recorded = 0
    while i < len(a) and j < len(b):
        c1 = a[i] if recorded == 0 else _lower(a[i])
        c2 = b[j] if recorded == 0 else _lower(b[j])
        if _digit(c1) and _digit(c2):
            v1, i1 = 0, i
            while i1 < len(a) and _digit(a[i1]):
                v1 = (v1 * 10 + ord(a[i1]) - 48) & MASK
                i1 += 1
            v2, j1 = 0, j
            while j1 < len(b) and _digit(b[j1]):
                v2 = (v2 * 10 + ord(b[j1]) - 48) & MASK
                j1 += 1
            if v1 != v2:
                return -1 if v1 < v2 else 1
            if recorded == 0 and i1 - i != j1 - j:
                recorded = -1 if i1 - i < j1 - j else 1
            i, j = i1, j1
            continue
        if c1 != c2:
            return _collate(a[_back(a, i):], b[_back(b, j):])
        i += 1
        j += 1
    if i < len(a):
        return 1
    if j < len(b):
        return -1
    return recorded


def key_compare(a, b):
    """-1, 0 or 1: `MGJSONKeyOrder.compare`, a total order (primary weights, case, code points)."""
    return _collate(a, b)


def _tokens(s):
    """Characters and digit runs: (text, value) with the value's leading zeros dropped, None for a character."""
    out, i = [], 0
    while i < len(s):
        if not _digit(s[i]):
            out.append((s[i], None))
            i += 1
            continue
        j = i
        while j < len(s) and _digit(s[j]):
            j += 1
        out.append((s[i:j], s[i:j].lstrip("0")))
        i = j
    return out


def padding_first(a, b):
    """True when the first token that differs is a pair of digit runs with the same value (`x1` and `x01`)."""
    for x, y in zip(_tokens(a), _tokens(b)):
        if x[0] != y[0]:
            return x[1] is not None and y[1] is not None and x[1] == y[1]
    return False


def is_exact_keys(keys):
    """`MGJSONKeyOrder.isExact(_:)` for the keys of one object."""
    keys = list(keys)
    return all(is_exact(k) for k in keys) and not any(
        padding_first(a, b) for i, a in enumerate(keys) for b in keys[i + 1:])


def is_exact(key):
    """`MGJSONKeyOrder.isExact`: ASCII, at most 64 UTF-16 units, no run of more than 19 digits."""
    if len(key.encode("utf-16-le")) // 2 > 64 or any(ord(c) >= 128 for c in key):
        return False
    return all(len(run) <= 19 for run in "".join(c if _digit(c) else " " for c in key).split())


def sorted_keys(keys):
    return sorted(keys, key=functools.cmp_to_key(key_compare))


# ---------------------------------------------------------------- encoder

def number(d):
    if d == 0:
        return "-0" if struct.pack(">d", d)[0] & 0x80 else "0"
    return "%.17g" % d


def string(s):
    out = ['"']
    for c in s:
        o = ord(c)
        if c == '"':
            out.append('\\"')
        elif c == "\\":
            out.append("\\\\")
        elif o in (8, 9, 10, 12, 13):
            out.append({8: "\\b", 9: "\\t", 10: "\\n", 12: "\\f", 13: "\\r"}[o])
        elif o < 32:
            out.append("\\u%04x" % o)
        else:
            out.append(c)
    out.append('"')
    return "".join(out)


def text_of(item):
    """A fixture text or key: a string, or {"scalars": "feff.61"}."""
    if isinstance(item, dict):
        return "".join(chr(int(h, 16)) for h in item["scalars"].split(".") if h)
    return item


def expand(node):
    """The node with `nest` expanded, as (kind, payload) tuples; objects keep their member list."""
    kind = node[0]
    if kind == "nest":
        _, inner, depth, leaf = node
        value = expand(leaf)
        for _ in range(depth):
            value = ("a", [value]) if inner == "a" else ("o", [("k", value)])
        return value
    if kind == "a":
        return ("a", [expand(n) for n in node[1]])
    if kind == "o":
        return ("o", [(text_of(k), expand(v)) for k, v in node[1]])
    if kind == "s":
        return ("s", text_of(node[1]))
    if kind == "d":
        return ("d", struct.unpack(">d", bytes.fromhex(node[1]))[0])
    return (kind, None)


def encode(value, level=0):
    """Canonical text, or None (non-finite number, nesting over 64). Later duplicate keys replace earlier ones."""
    kind, payload = value
    if kind == "n":
        return "null"
    if kind in ("t", "f"):
        return "true" if kind == "t" else "false"
    if kind == "d":
        return number(payload) if payload == payload and abs(payload) != float("inf") else None
    if kind == "s":
        return string(payload)
    if level >= MAX_DEPTH:
        return None
    if kind == "a":
        parts = [encode(v, level + 1) for v in payload]
        return None if None in parts else "[" + ",".join(parts) + "]"
    members = dict(payload)
    parts = []
    for k in sorted_keys(list(members)):
        v = encode(members[k], level + 1)
        if v is None:
            return None
        parts.append(string(k) + ":" + v)
    return "{" + ",".join(parts) + "}"


# ---------------------------------------------------------------- fixtures

def d(x):
    return ["d", struct.pack(">d", x).hex()]


def s(text):
    return ["s", {"scalars": ".".join("%x" % ord(c) for c in text)} if "\ufeff" in text else text]


def obj(*keys, value=None):
    return ["o", [[{"scalars": ".".join("%x" % ord(c) for c in k)} if "\ufeff" in k else k, value or ["n"]] for k in keys]]


ASCII = [chr(i) for i in range(128)]

# (name, why, node). Names are unique.
CASE_LIST = [
    ("null", "literal at the top (fragments)", ["n"]),
    ("true", "a bool, not the number 1", ["t"]),
    ("false", "a bool, not the number 0", ["f"]),
    ("empty-array", "no white space", ["a", []]),
    ("empty-object", "no white space", ["o", []]),
    ("nested-empty", "containers in containers", ["a", [["a", []], ["o", []]]]),
    ("mixed", "the probe's mixed object", ["o", [["b", ["a", [d(1.0), ["t"], s("x")]]], ["a", ["n"]]]]),
    ("bools-and-numbers", "true and 1, false and 0 stay apart", ["a", [["t"], d(1.0), ["f"], d(0.0)]]),
]

NUMBERS = [
    (0.0, "zero"), (-0.0, "negative zero keeps its sign"), (1.0, "integer"), (-1.0, "negative integer"),
    (0.1, "17 digits, not the shortest 0.1"), (0.2, "17 digits"), (0.3, "17 digits: 0.29999999999999999"),
    (1.1, "17 digits"), (1.5, "exact, short"), (100.0, "integer, no exponent"), (123.456, "17 digits"),
    (1 / 3, "17 digits"), (1e15, "integer"), (1e16, "integer, 17 digits"),
    (99999999999999984.0, "largest double below 1e17: still fixed"), (1e17, "%g switches to e+17 at 10^17"),
    (1.2345678901234568e17, "exponent form with 17 digits"), (1e21, "exponent form"), (1e22, "exponent form"),
    (1e23, "9.9999999999999992e+22"), (2.0 ** 53, "2^53"), (2.0 ** 53 + 2, "2^53 + 2"),
    (2.0 ** 63, "2^63 as a double"), (2.0 ** 64, "2^64 as a double"), (4294967295.0, "UInt32 max"),
    (1.7976931348623157e308, "largest double"), (-1.7976931348623157e308, "most negative double"),
    (5e-324, "smallest subnormal: 4.9406564584124654e-324"), (-5e-324, "negative subnormal"),
    (2.2250738585072014e-308, "smallest normal"), (2.225073858507201e-308, "largest subnormal"),
    (1e-4, "0.0001: fixed form"), (0.00009999999999999999, "below 1e-4: exponent form"),
    (1e-5, "exponent form e-05"), (1e-7, "exponent form"), (1e100, "exponent form, three digits"),
    (1e-100, "negative exponent, three digits"), (2.0 ** -25, "exact 18-digit tie: rounds to even (...312)"),
    (12345678901234.4375, "exact 18-digit tie: rounds up to odd ...438"), (0.5, "exact, short"),
    (5.0443e28, "5.0442999999999997e+28 (probe)"), (-1.2345670000000001e308, "probe value"),
    (3.141592653589793, "pi"), (299792458.0, "integer"), (6.02214076e23, "exponent form"),
    (1.602176634e-19, "exponent form"),
]
for x, why in NUMBERS:
    CASE_LIST.append(("number %r" % x if x != 0 or struct.pack(">d", x)[0] == 0 else "number -0.0", why, d(x)))
CASE_LIST.append(("numbers-in-array", "numbers inside a container", ["a", [d(0.1), d(-0.0), d(1e17), d(5e-324)]]))
for name, bits in (("nan", "7ff8000000000000"), ("infinity", "7ff0000000000000"), ("minus-infinity", "fff0000000000000")):
    CASE_LIST.append(("refused " + name, "not finite: refused (canonicalData empty, canonicalByteCount Int.max)", ["d", bits]))
    CASE_LIST.append(("refused nested " + name, "not finite inside an object", ["o", [["a", d(1.0)], ["b", ["d", bits]]]]))

STRINGS = [
    ("", "empty"), ("".join(chr(i) for i in range(32)), "every control: \\b \\t \\n \\f \\r named, the others \\u00xx"),
    ('"', "quote"), ("\\", "backslash"), ("a/b", "slash unescaped"), ("</script>", "slash unescaped"),
    ("\x7f", "DEL raw"), ("\x80\x85\xa0", "C1 controls and NBSP raw"), ("\u2028\u2029", "line and paragraph separators raw"),
    ("\ufeffa", "leading U+FEFF kept"), ("a\ufeff", "trailing U+FEFF kept"), ("\ufffe\uffff", "noncharacters raw"),
    ("\U0001f600", "non-BMP raw UTF-8"), ("\U0001f1fa\U0001f1f8", "flag pair"), ("e\u0301", "combining mark, not normalized"),
    ("\u212b", "angstrom sign, not normalized"), ("\ud7ff\ue000", "around the surrogates"), ("\U0010ffff", "last code point"),
    ("\x00a", "NUL then text"), ("tab\there", "tab inside text"),
]
for text, why in STRINGS:
    CASE_LIST.append(("string " + ".".join("%x" % ord(c) for c in text) if text else "string empty", why, s(text)))
CASE_LIST.append(("string as key", "keys use the same escapes", obj("a/b", '"q"', "\\", "\x01", "\n")))

KEYS = [
    ("keys ascii single", "all 128 ASCII characters as keys: controls first by code point, then white space, "
     "punctuation and symbols in ICU root order, digits, letters with lower case first", ASCII),
    ("keys case", "lower case before upper case, letters alphabetic first", ["a", "A", "b", "B", "z", "Z"]),
    ("keys words", "case-insensitive primary order", ["title", "Title", "TITLE", "type", "types", "id", "ID", "Id"]),
    ("keys numeric", "digit runs by value", ["a1", "a2", "a10", "a0", "a", "A10", "x9y", "x10y", "a9b", "a10a"]),
    ("keys digits", "numbers by value", ["0", "1", "10", "9", "2", "100", "1a", "10a"]),
    ("keys leading space and punctuation", "white space and punctuation before digits and letters",
     [" a", "_a", "-a", "a", "$a", "~a", "0a"]),
    ("keys controls", "controls are ignorable in ICU, then code points", ["a\x01b", "ab", "a\x02b", "a\x01", "a", "\x01a"]),
    ("keys punctuation back", "the ICU step starts back over punctuation", ["a.-b", "a.-B", "a!x", "a!X", "a.b", "a,b"]),
    ("keys empty", "the empty key is first", ["", "a", " ", "\x00"]),
    ("keys json names", "scene-like keys", ["version", "title", "items", "kind", "id", "x0", "x1", "x10", "x2",
                                            "fromValue", "from_value", "from-value", "FROM"]),
    ("keys 64", "64 ASCII characters: the longest exact key", ["a" * 64, "a" * 63 + "B", "a" * 63 + "b", "A" * 64]),
]
for name, why, keys in KEYS:
    CASE_LIST.append((name, why, obj(*keys)))

# Outside the exact domain (non-ASCII, longer than 64): the stand-in order. `FOUNDATION` holds Foundation's text.
OUTSIDE = [
    ("outside latin", "non-ASCII letters: Foundation sorts \xe9 with e", ["e", "\xe9", "f", "E", "z"]),
    ("outside sharp s", "\xdf and ss", ["\xdf", "ss", "st", "sr"]),
    ("outside width", "fullwidth letters", ["\uff21", "A", "B", "\uff41"]),
    ("outside scripts", "Greek, Cyrillic, CJK, emoji", ["\u03b1", "\u044f", "\u4e2d", "\U0001f600", "a", "\uff61"]),
    ("outside uint64 wrap", "CoreFoundation reads digit runs as a UInt64 that wraps: 18446744073709551616 reads as 0",
     ["18446744073709551616", "18446744073709551617", "0", "1", "2", "18446744073709551615"]),
    ("outside long digits", "runs past 19 digits: Foundation's comparator is not transitive", ["123456789012345678901234567890", "99999999999999999999",
                                                 "100000000000000000000", "9"]),
    ("outside zero padding", "equal numbers written with other zero padding: Foundation puts the shorter first",
     ["a1", "a01", "a001", "a0", "a00", "a", "0", "00", "01", "002", "2"]),
    ("outside zero padding case", "after an equal digit run of another length Foundation folds case", ["01aB", "1ab", "1aC"]),
    ("outside cycle", "Foundation's comparator is not transitive here: 0A < 00a < 0a DEL < 0A", ["0A", "00a", "0a\x7f"]),
    ("outside long", "65 ASCII characters and more: CoreFoundation compares in pieces",
     ["a" * 65, "a" * 64 + "B", "A" * 65, "a" * 70 + "1", "a" * 70 + "01"]),
]
for name, why, keys in OUTSIDE:
    CASE_LIST.append((name, why, obj(*keys)))

CASE_LIST += [
    ("depth 64 arrays", "64 nested arrays: the deepest value encoded", ["nest", "a", 64, d(1.0)]),
    ("depth 65 arrays", "65 nested arrays: refused", ["nest", "a", 65, d(1.0)]),
    ("depth 64 objects", "64 nested objects", ["nest", "o", 64, ["n"]]),
    ("depth 65 objects", "65 nested objects: refused", ["nest", "o", 65, ["n"]]),
    ("depth 64 scalar inside", "a scalar at level 64 is fine", ["nest", "a", 63, ["a", [s("x")]]]),
]

# Cases where Foundation's comparator is not transitive: its order may change between processes.
UNSTABLE = {"outside cycle"}

# Foundation's text where it differs from the stand-in order, measured on macOS 27.2.1 (see the step page).
FOUNDATION = {name: bytes.fromhex(h).decode("utf-8") for name, h in (
    ("outside latin", "7b2265223a6e756c6c2c2245223a6e756c6c2c22c3a9223a6e756c6c2c2266223a6e756c6c2c227a223a6e756c6c7d"),
    ("outside sharp s", "7b227372223a6e756c6c2c227373223a6e756c6c2c22c39f223a6e756c6c2c227374223a6e756c6c7d"),
    ("outside width", "7b22efbd81223a6e756c6c2c2241223a6e756c6c2c22efbca1223a6e756c6c2c2242223a6e756c6c7d"),
    ("outside scripts", "7b22efbda1223a6e756c6c2c22f09f9880223a6e756c6c2c2261223a6e756c6c2c22ceb1223a6e756c6c2c22d18f223a"
                        "6e756c6c2c22e4b8ad223a6e756c6c7d"),
    ("outside uint64 wrap",
     "7b2230223a6e756c6c2c223138343436373434303733373039353531363136223a6e756c6c2c2231223a6e756c6c2c22"
     "3138343436373434303733373039353531363137223a6e756c6c2c2232223a6e756c6c2c223138343436373434303733"
     "373039353531363135223a6e756c6c7d"),
    ("outside zero padding",
     "7b2230223a6e756c6c2c223030223a6e756c6c2c223031223a6e756c6c2c2232223a6e756c6c2c22303032223a6e756c"
     "6c2c2261223a6e756c6c2c226130223a6e756c6c2c22613030223a6e756c6c2c226131223a6e756c6c2c22613031223a"
     "6e756c6c2c2261303031223a6e756c6c7d"),
    ("outside long",
     "7b2261616161616161616161616161616161616161616161616161616161616161616161616161616161616161616161"
     "61616161616161616161616161616161616161223a6e756c6c2c22414141414141414141414141414141414141414141"
     "4141414141414141414141414141414141414141414141414141414141414141414141414141414141414141223a6e75"
     "6c6c2c226161616161616161616161616161616161616161616161616161616161616161616161616161616161616161"
     "616161616161616161616161616161616161616161616161616131223a6e756c6c2c2261616161616161616161616161"
     "616161616161616161616161616161616161616161616161616161616161616161616161616161616161616161616161"
     "6161616161616161613031223a6e756c6c2c226161616161616161616161616161616161616161616161616161616161"
     "616161616161616161616161616161616161616161616161616161616161616161616142223a6e756c6c7d"),
)}


def build():
    cases = []
    names = set()
    for name, why, node in CASE_LIST:
        assert name not in names, name
        names.add(name)
        text = encode(expand(node))
        case = {"name": name, "why": why, "value": node}
        if text is not None and "\ufeff" in text:
            case["hex"] = text.encode("utf-8").hex()
        else:
            case["text"] = text
        case["count"] = None if text is None else len(text.encode("utf-8"))
        if name in FOUNDATION:
            case["foundation"] = FOUNDATION[name]
        if name in UNSTABLE:
            case["foundationUnstable"] = True
        cases.append(case)
    return {
        "format": FORMAT,
        "note": "Generated by tools/json_encode.py; see docs/PORTABILITY-STEP2-ENCODE.md. Values: node form in the "
                "generator's docstring. text/hex: the canonical bytes; null when refused. foundation: "
                "JSONSerialization's text on macOS 27.2.1 where its key order differs (keys outside the exact domain); "
                "foundationUnstable: Foundation's order is not defined (its comparator is not transitive).",
        "cases": cases,
    }


def render(doc):
    return json.dumps(doc, indent=1, ensure_ascii=True) + "\n"


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split("\n")[0])
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--write", action="store_true")
    mode.add_argument("--check", action="store_true")
    args = parser.parse_args(argv)
    text = render(build())
    if args.write:
        CASES.parent.mkdir(parents=True, exist_ok=True)
        CASES.write_text(text, encoding="utf-8", newline="\n")
        return 0
    if not CASES.is_file() or CASES.read_text(encoding="utf-8") != text:
        print("stale: run python3 tools/json_encode.py --write", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())

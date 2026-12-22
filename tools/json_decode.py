# SPDX-License-Identifier: Apache-2.0
"""Portability step 2 (JSON decode): a Python model of the decoder and the shared fixtures.

`docs/fixtures/semantics/json-decode/cases.json` lists JSON inputs and the value tree that `JSONSerialization` plus
`MGJSON(any:)` gives for them on macOS 27.2.1, which `MGJSONDecode` (Swift standard library only) must give too. This
file is a third, independent copy of the rules in docs/PORTABILITY-STEP2-JSON.md:

- one leading UTF-8 byte order mark; whitespace is space, tab, line feed and carriage return only;
- without fragments the top-level value is an array or an object; one trailing comma is allowed after the last member;
- a repeated key keeps its first value; one U+FEFF at the start of a decoded string or key is dropped;
- numbers: `Int64`, then `UInt64` for integers; more than 17 digits (not counting the `0` of `0.`) go through the
  Foundation `Decimal` of swift-foundation 6.1, which truncates and whose `doubleValue` is not correctly rounded; the
  rest are correctly rounded doubles. An exponent written with more than four characters is refused; +inf is refused;
  -inf is kept and then refused by `MGJSON(any:)`; ±2^53 from a double moves one step away from zero.

A value tree is written as a "dump": `N`, `T`, `F`, `D<hex bit pattern>`, `S<code points in hex, dot-separated>`,
`A[...]`, `O{key:value,...}` with keys sorted by code points. The Swift tests and the standalone check write the same.

    python3 tools/json_decode.py --write   # regenerate the fixtures
    python3 tools/json_decode.py --check   # exit 1 when they are stale
"""

import argparse
import json
import math
from pathlib import Path
import struct
import sys
import unicodedata

ROOT = Path(__file__).resolve().parents[1]
CASES = ROOT / "docs" / "fixtures" / "semantics" / "json-decode" / "cases.json"
FORMAT = "mg-json-decode/1"
MAX_DEPTH = 64
EXACT_LIMIT = 2.0 ** 53


class Refused(Exception):
    """The system parser refuses the text."""


def double_hex(d):
    return struct.pack(">d", d).hex()


def dump(value):
    if value is None:
        return "N"
    if value is True:
        return "T"
    if value is False:
        return "F"
    if isinstance(value, float):
        return "D" + format(struct.unpack(">Q", struct.pack(">d", value))[0], "x")
    if isinstance(value, str):
        return "S" + ".".join(format(ord(c), "x") for c in value)
    if isinstance(value, list):
        return "A[" + ",".join(dump(v) for v in value) + "]"
    keys = sorted(value, key=lambda k: [ord(c) for c in k])
    return "O{" + ",".join(dump(k) + ":" + dump(value[k]) for k in keys) + "}"


# Numbers ------------------------------------------------------------------------------------------------------------

def decimal_double(token):
    """`Decimal(string:)` at swift-foundation 6.1, then `doubleValue`; None when there is no value."""
    negative = token.startswith("-")
    body = token[1:] if negative else token
    mantissa, _, exp_text = body.lower().partition("e")
    int_part, _, frac_part = mantissa.partition(".")
    significand, exponent, full = 0, 0, False
    for ch in int_part:
        nxt = significand * 10 + int(ch)
        if not full and nxt < 2 ** 128:
            significand = nxt
            continue
        full = True
        if exponent == 127:
            return None
        exponent += 1
    for ch in frac_part:
        if full:
            continue
        nxt = significand * 10 + int(ch)
        if nxt >= 2 ** 128:
            full = True
            continue
        significand = nxt
        if exponent == -128:
            return None
        exponent -= 1
    if exp_text:
        sign = -1 if exp_text.startswith("-") else 1
        digits = exp_text.lstrip("+-")
        e = 0
        for ch in digits:
            e = e * 10 + int(ch)
            if e > 254:
                return None
        exponent += sign * e
        if not -128 <= exponent <= 127:
            return None
    if significand:
        while significand % 10 == 0:
            significand //= 10
            exponent += 1
        while exponent > 127:
            significand *= 10
            exponent -= 1
    else:
        negative = False
    d = 0.0
    words = []
    while significand:
        words.append(significand & 0xFFFF)
        significand >>= 16
    for w in reversed(words):
        d = d * 65536 + float(w)
    for _ in range(abs(exponent)):
        d = d / 10.0 if exponent < 0 else d * 10.0
    return -d if negative else d


def signed_value(v):
    """`MGJSON.number(of:)` for an `Int64`."""
    d = float(v)
    if abs(d) < EXACT_LIMIT or d >= 2.0 ** 63:
        return d
    if abs(int(d)) < abs(v):
        return math.nextafter(d, math.inf if v > 0 else -math.inf)
    return d


def unsigned_value(u):
    """`MGJSON.number(of:)` for a `UInt64` above `Int64.max`."""
    d = float(u)
    if d < 2.0 ** 64 and int(d) < u:
        return math.nextafter(d, math.inf)
    return d


def number_value(token, int_digits, int_is_zero, frac_digits, exponent_chars):
    """(value, kept) for a number token in JSON grammar; raises Refused."""
    if exponent_chars > 4:
        raise Refused
    negative = token.startswith("-")
    # 2^64 has 20 digits, so a longer integer fits neither type; `int` refuses text over 4,300 digits (Python 3.11).
    if frac_digits == 0 and exponent_chars == 0 and int_digits <= 20:
        v = int(token)
        if -(2 ** 63) <= v < 2 ** 63:
            return signed_value(v), True
        if 0 <= v < 2 ** 64:
            return unsigned_value(v), True
    digits = int_digits + frac_digits - (1 if int_is_zero else 0)
    if digits > 17:
        d = decimal_double(token)
        if d is None:
            raise Refused
    else:
        d = float(token)
        if d == math.inf:
            raise Refused
    if not math.isfinite(d):
        return d, False
    if abs(d) == EXACT_LIMIT:
        d = math.nextafter(d, math.inf if d > 0 else -math.inf)
    return d, True


# Text ---------------------------------------------------------------------------------------------------------------

class Reader:
    def __init__(self, data):
        self.b = data
        self.i = 0

    def peek(self):
        return self.b[self.i] if self.i < len(self.b) else None

    def space(self):
        while self.peek() in (0x20, 0x09, 0x0A, 0x0D):
            self.i += 1

    def expect(self, c):
        if self.peek() != c:
            raise Refused
        self.i += 1

    def document(self, fragments):
        if self.b[:3] == b"\xef\xbb\xbf":
            self.i = 3
        self.space()
        if self.peek() is None:
            raise Refused
        if not fragments and self.peek() not in (ord("["), ord("{")):
            raise Refused
        value = self.value(0)
        self.space()
        if self.i != len(self.b):
            raise Refused
        return value

    def value(self, level):
        c = self.peek()
        if c is None:
            raise Refused
        if c == ord("{"):
            return self.object(level)
        if c == ord("["):
            return self.array(level)
        if c == ord('"'):
            return self.string(), True
        for word, v in ((b"true", True), (b"false", False), (b"null", None)):
            if c == word[0]:
                if self.b[self.i:self.i + len(word)] != word:
                    raise Refused
                self.i += len(word)
                return v, True
        return self.number()

    def closes(self, close):
        self.space()
        if self.peek() == close:
            self.i += 1
            return True
        self.expect(ord(","))
        self.space()
        if self.peek() == close:
            self.i += 1
            return True
        return False

    def array(self, level):
        if level >= MAX_DEPTH:
            raise Refused
        self.i += 1
        out, kept = [], True
        self.space()
        if self.peek() == ord("]"):
            self.i += 1
            return out, True
        while True:
            v, good = self.value(level + 1)
            out.append(v)
            kept = kept and good
            if self.closes(ord("]")):
                return out, kept

    def object(self, level):
        if level >= MAX_DEPTH:
            raise Refused
        self.i += 1
        out, kept, seen = {}, True, set()
        self.space()
        if self.peek() == ord("}"):
            self.i += 1
            return out, True
        while True:
            if self.peek() != ord('"'):
                raise Refused
            key = self.string()
            self.space()
            self.expect(ord(":"))
            self.space()
            v, good = self.value(level + 1)
            # Swift strings compare by canonical equivalence; the first spelling and value are kept.
            if unicodedata.normalize("NFD", key) not in seen:
                seen.add(unicodedata.normalize("NFD", key))
                out[key] = v
                kept = kept and good
            if self.closes(ord("}")):
                return out, kept

    def hex4(self):
        text = self.b[self.i:self.i + 4]
        if len(text) < 4 or any(ch not in b"0123456789abcdefABCDEF" for ch in text):
            raise Refused
        self.i += 4
        return int(text, 16)

    def string(self):
        self.i += 1
        out = []
        while True:
            c = self.peek()
            if c is None or c < 0x20:
                raise Refused
            if c == ord('"'):
                self.i += 1
                break
            if c == ord("\\"):
                out.append(self.escape())
                continue
            out.append(self.scalar())
        text = "".join(out)
        return text[1:] if text.startswith("\ufeff") else text

    def escape(self):
        if self.i + 1 >= len(self.b):
            raise Refused
        c = chr(self.b[self.i + 1])
        self.i += 2
        simple = {'"': '"', "\\": "\\", "/": "/", "b": "\b", "f": "\f", "n": "\n", "r": "\r", "t": "\t"}
        if c in simple:
            return simple[c]
        if c != "u":
            raise Refused
        unit = self.hex4()
        if 0xDC00 <= unit <= 0xDFFF:
            raise Refused
        if not 0xD800 <= unit <= 0xDBFF:
            return chr(unit)
        if self.b[self.i:self.i + 2] != b"\\u":
            raise Refused
        self.i += 2
        low = self.hex4()
        if not 0xDC00 <= low <= 0xDFFF:
            raise Refused
        return chr(0x10000 + ((unit - 0xD800) << 10) + (low - 0xDC00))

    def scalar(self):
        lead = self.b[self.i]
        if lead < 0x80:
            self.i += 1
            return chr(lead)
        count = 2 if lead >> 5 == 0b110 else 3 if lead >> 4 == 0b1110 else 4 if lead >> 3 == 0b11110 else 0
        try:
            ch = self.b[self.i:self.i + count].decode("utf-8") if count else ""
        except UnicodeDecodeError:
            ch = ""
        if len(ch) != 1:
            raise Refused
        self.i += count
        return ch

    def number(self):
        start = self.i
        if self.peek() == ord("-"):
            self.i += 1
        int_digits = self.digits()
        if int_digits == 0 or (int_digits > 1 and self.b[self.i - int_digits] == ord("0")):
            raise Refused
        int_is_zero = int_digits == 1 and self.b[self.i - 1] == ord("0")
        frac_digits = exponent_chars = 0
        if self.peek() == ord("."):
            self.i += 1
            frac_digits = self.digits()
            if frac_digits == 0:
                raise Refused
        if self.peek() in (ord("e"), ord("E")):
            self.i += 1
            signed = self.peek() in (ord("+"), ord("-"))
            if signed:
                self.i += 1
            n = self.digits()
            if n == 0:
                raise Refused
            exponent_chars = n + (1 if signed else 0)
        token = self.b[start:self.i].decode("ascii")
        return number_value(token, int_digits, int_is_zero, frac_digits, exponent_chars)

    def digits(self):
        start = self.i
        while self.peek() is not None and 0x30 <= self.peek() <= 0x39:
            self.i += 1
        return self.i - start


def decode(data, fragments=False):
    """The value of UTF-8 JSON bytes, or None when the decoder refuses them (Python `None` for JSON null is boxed)."""
    try:
        value, kept = Reader(data).document(fragments)
    except Refused:
        return Refused
    return value if kept else Refused


def expected(data, fragments=False):
    value = decode(data, fragments)
    return None if value is Refused else dump(value)


# Fixtures -----------------------------------------------------------------------------------------------------------

def _text(s):
    return s.encode("utf-8", "surrogatepass")


BOM = "\ufeff"
# (name, text or bytes, fragments, about). Text is UTF-8 encoded; bytes are given as they are.
INPUTS = (
    ("empty-object", "{}", False, "empty object"),
    ("empty-array", "[]", False, "empty array"),
    ("whitespace", " \t\r\n{ \"a\" : [ 1 , 2 ] }\n", False, "space, tab, carriage return and line feed"),
    ("form-feed", "\x0c{}", False, "form feed is not JSON whitespace"),
    ("nbsp", "\u00a0{}", False, "U+00A0 is not JSON whitespace"),
    ("empty", "", False, "no bytes"),
    ("only-space", " ", False, "whitespace only"),
    ("bom", BOM + "{\"a\":1}", False, "one leading UTF-8 byte order mark is skipped"),
    ("bom-bom", BOM + BOM + "{}", False, "a second leading byte order mark is refused"),
    ("space-bom", " " + BOM + "{}", False, "a byte order mark after whitespace is refused"),
    ("bom-between", "{" + BOM + "}", False, "a byte order mark between tokens is refused"),
    ("bom-after", "[1]" + BOM, False, "a byte order mark after the value is refused"),
    ("bom-only", BOM, True, "a byte order mark with no value"),
    ("bom-fragment", BOM + " 1", True, "byte order mark, space, number fragment"),
    ("top-number", "1", False, "a top-level number without fragments is refused"),
    ("top-number-fragment", "1", True, "a top-level number with fragments"),
    ("top-string-fragment", "\"s\"", True, "a top-level string with fragments"),
    ("top-literals-fragment", " true ", True, "a top-level literal with fragments"),
    ("garbage-after", "[1]x", False, "text after the value"),
    ("two-values", "[1] [2]", False, "two values"),
    ("trailing-comma-array", "[1,]", False, "one trailing comma after the last element is allowed"),
    ("trailing-comma-object", "{\"a\":1,}", False, "one trailing comma after the last member is allowed"),
    ("trailing-comma-space", "[1 , \n]", False, "a trailing comma with whitespace around it"),
    ("trailing-comma-nested", "{\"a\":[1,],}", False, "trailing commas at two levels"),
    ("comma-only-array", "[,]", False, "a comma with no element is refused"),
    ("comma-only-object", "{,}", False, "a comma with no member is refused"),
    ("double-comma", "[1,,]", False, "two commas are refused"),
    ("leading-comma", "[,1]", False, "a leading comma is refused"),
    ("missing-comma", "[1 2]", False, "elements without a comma"),
    ("missing-colon", "{\"a\" 1}", False, "a member without a colon"),
    ("number-key", "{1:2}", False, "a key that is not a string"),
    ("single-quotes", "{'a':1}", False, "single-quoted key"),
    ("comment", "/* c */ {}", False, "comments are refused"),
    ("literals", "[true,false,null]", False, "the three literals"),
    ("literal-typo", "[tru]", False, "a broken literal"),
    ("literal-case", "[True]", False, "literals are lower case"),
    ("literal-long", "[nulll]", False, "a literal followed by a letter"),
    ("unterminated", "[1", False, "unterminated array"),
    ("unterminated-string", "[\"abc", False, "unterminated string"),
    ("duplicate-key", "{\"a\":1,\"a\":2}", False, "a repeated key keeps its first value"),
    ("duplicate-key-three", "{\"a\":1,\"b\":2,\"a\":3}", False, "the first of three"),
    ("duplicate-key-escaped", "{\"\\u0061\":1,\"a\":2}", False, "keys compare after their escapes are decoded"),
    ("duplicate-key-dropped-infinity", "{\"a\":1,\"a\":-1e400}", False,
     "a dropped value is never converted, so its -inf does not refuse the object"),
    ("duplicate-key-kept-infinity", "{\"a\":-1e400,\"a\":1}", False, "a kept -inf refuses the whole value"),
    ("duplicate-key-feff", "{\"" + BOM + "k\":1,\"k\":2}", False, "U+FEFF at the start of a key is dropped, so this repeats k"),
    ("equivalent-keys-after-feff", "{\"" + BOM + "\u00e9\":1,\"e\u0301\":2}", False,
     "U+FEFF and U+00E9, then e U+0301: different to the repeated-key scan, canonically equivalent once the decoder "
     "drops the U+FEFF. The decoder keeps the first; the old path kept the second (recorded difference 1)"),
    ("nul-key", "{\"a\\u0000\":1,\"a\":2}", False, "an escaped NUL makes a different key"),
    ("case-keys", "{\"a\":1,\"A\":2}", False, "keys are case-sensitive"),
    ("escapes", "[\"\\b\\f\\n\\r\\t\\\"\\\\\\/\"]", False, "every simple escape"),
    ("escape-unknown", "[\"\\a\"]", False, "an unknown escape"),
    ("escape-upper-u", "[\"\\U0041\"]", False, "\\U is not an escape"),
    ("escape-short-hex", "[\"\\u004\"]", False, "three hex digits"),
    ("escape-bad-hex", "[\"\\u00G1\"]", False, "a non-hex digit"),
    ("escape-nul", "[\"\\u0000\"]", False, "an escaped NUL is kept"),
    ("surrogate-pair", "[\"\\ud83d\\ude00\",\"\\uDBFF\\uDFFF\"]", False, "surrogate pairs, both cases"),
    ("surrogate-high-alone", "[\"\\ud800\"]", False, "a lone high surrogate"),
    ("surrogate-low-alone", "[\"\\udc00\"]", False, "a lone low surrogate"),
    ("surrogate-high-letter", "[\"\\ud800\\u0041\"]", False, "a high surrogate before a letter"),
    ("surrogate-reversed", "[\"\\udfff\\ud800\"]", False, "low before high"),
    ("raw-tab", "[\"\t\"]", False, "a raw tab in a string"),
    ("raw-newline", "[\"a\nb\"]", False, "a raw line feed in a string"),
    ("raw-del", "[\"\x7f\"]", False, "a raw DEL is allowed"),
    ("raw-non-ascii", "[\"\u00e9\u4e2d\U0001f600\u2028\"]", False, "two-, three- and four-byte UTF-8"),
    ("decomposed", "[\"e\u0301\",\"\u00e9\"]", False, "strings keep their scalars"),
    ("feff-start", "[\"" + BOM + "a\"]", False, "U+FEFF at the start of a string is dropped"),
    ("feff-start-escaped", "[\"\\ufeffa\"]", False, "an escaped U+FEFF at the start is dropped too"),
    ("feff-twice", "[\"" + BOM + BOM + "a\"]", False, "only the first U+FEFF is dropped"),
    ("feff-escaped-then-raw", "[\"\\ufeff" + BOM + "a\"]", False, "the escaped one is first"),
    ("feff-only", "[\"" + BOM + "\"]", False, "a string that is only U+FEFF becomes empty"),
    ("feff-middle", "[\"a" + BOM + "b\",\"a" + BOM + "\"]", False, "U+FEFF elsewhere is kept"),
    ("feff-after-escape", "[\"\\n" + BOM + "a\"]", False, "U+FEFF after another scalar is kept"),
    ("fffe", "[\"\ufffe\"]", False, "U+FFFE is kept"),
    ("invalid-utf8", b"[\"\xc3\"]", False, "a truncated UTF-8 sequence"),
    ("invalid-utf8-surrogate", b"[\"\xed\xa0\x80\"]", False, "UTF-8 for a surrogate"),
    ("invalid-utf8-overlong", b"[\"\xc0\xaf\"]", False, "an overlong UTF-8 sequence"),
    ("invalid-utf8-high", b"[\"\xf4\x90\x80\x80\"]", False, "UTF-8 past U+10FFFF"),
    ("nul-after", b"[1]\x00", False, "a NUL byte after the value"),
    ("nul-fragment", b"1\x00", True, "a NUL byte after a fragment"),
    ("depth-64", "[" * 64 + "]" * 64, False, "64 levels"),
    ("depth-65", "[" * 65 + "]" * 65, False, "65 levels: MGJSON(any:) refuses it"),
    ("depth-64-object", "[" * 63 + "{}" + "]" * 63, False, "an object at level 64"),
    ("depth-65-object", "[" * 64 + "{}" + "]" * 64, False, "an object at level 65"),
    ("mixed", "{\"a\":[1,{\"b\":null}],\"c\":\"d\",\"e\":-0.0,\"f\":true}", False, "a mixed tree"),
)

NUMBERS = (
    ("0", "zero"), ("-0", "an integer -0 is +0"), ("-0.0", "a double -0.0 keeps its sign"), ("0e0", "zero with an exponent"),
    ("-0e0", "negative zero with an exponent"), ("1", "integer"), ("-1", "negative integer"), ("1.5", "double"),
    ("1E2", "capital E"), ("1e+2", "plus sign"), ("1e-2", "minus sign"), ("0.1", "not exact in binary"),
    ("0.30000000000000004", "17 digits after 0. stay a double"),
    ("9007199254740991", "2^53 - 1"), ("9007199254740992", "2^53 as an integer is exact"),
    ("9007199254740993", "2^53 + 1 rounds to 2^53, then one step up"), ("9007199254740995", "rounds up to 2^53 + 4"),
    ("-9007199254740993", "negative"), ("9007199254740992.0", "2^53 as a double moves one step up"),
    ("9007199254740993.0", "rounds to 2^53, then one step up"), ("-9007199254740992.0", "one step down"),
    ("9.007199254740992e15", "2^53 with an exponent"), ("4503599627370497.5", "a tie below 2^53"),
    ("9223372036854775807", "Int64.max"), ("9223372036854775808", "UInt64"), ("9223372036854775809", "UInt64, one step up"),
    ("-9223372036854775808", "Int64.min"), ("-9223372036854775809", "below Int64.min: Decimal"),
    ("18446744073709551615", "UInt64.max"), ("18446744073709551616", "2^64: Decimal"),
    ("123456789012345678901234567890", "a long integer: Decimal"),
    ("1.2345678901234567", "17 digits: double"), ("1.23456789012345678", "18 digits: Decimal"),
    ("0.12345678901234567", "17 digits after 0.: double"), ("0.123456789012345678", "18 digits after 0.: Decimal"),
    ("0.000000000000000001", "18 digits after 0., most of them zeros: Decimal"),
    ("1.0000000000000000", "17 digits with zeros: double"), ("1.00000000000000000", "18 digits with zeros: Decimal"),
    ("-0.000000000000000000", "a negative Decimal zero is +0"),
    ("1.00000000000000011102230246251565404236316680908203125", "Decimal doubleValue is not correctly rounded"),
    ("0.1000000000000000055511151231257827021181583404541015625", "the exact value of 0.1"),
    ("9007199254740993.00000000000000000001", "Decimal near 2^53"),
    ("999999999999999999999999999999999999999", "39 nines: the last digit is truncated, not rounded"),
    ("340282366920938463463374607431768211455", "2^128 - 1 fits the Decimal significand"),
    ("340282366920938463463374607431768211456", "2^128 does not: the last digit is dropped"),
    ("1" + "0" * 160, "compact and regrow at exponent 127"),
    ("3" + "0" * 165, "the largest power that fits"), ("4" + "0" * 165, "Decimal overflow"),
    ("1" + "0" * 166, "Decimal overflow"), ("1" + "0" * 200 + "e-100", "the exponent overflows before e-100 applies"),
    ("0." + "0" * 127 + "1", "Decimal 1e-128"), ("0." + "0" * 128 + "1", "Decimal underflow"),
    ("0." + "0" * 89 + "123456789012345678901234567890123456789", "exponent -128 exactly"),
    ("0." + "0" * 90 + "123456789012345678901234567890123456789", "one fraction digit too many"),
    ("123456789012345678e-128", "Decimal with exponent -128"), ("123456789012345678e-129", "below -128"),
    ("123456789012345678e127", "Decimal with exponent 127"), ("123456789012345678e128", "above 127"),
    ("0.000000000000000000e127", "Decimal zero"), ("0.000000000000000000e146", "Decimal zero, exponent too big"),
    ("1e308", "large double"), ("1.7976931348623157e308", "the largest double"), ("1.7976931348623159e308", "+inf: refused"),
    ("1e309", "+inf: refused"), ("-1e309", "-inf: parsed, then refused by MGJSON(any:)"),
    ("1e-400", "underflows to 0"), ("-1e-400", "underflows to -0"), ("5e-324", "the smallest subnormal"),
    ("2.4703282292062327e-324", "rounds to 0"), ("2.4703282292062328e-324", "rounds to the smallest subnormal"),
    ("1e0001", "four exponent characters"), ("1e+001", "four exponent characters"), ("1e+0001", "five: refused"),
    ("1e-1000", "five: refused"), ("1e1000", "four, +inf: refused"), ("-1e1000", "four, -inf"), ("1e-999", "four: 0"),
    ("0e1000", "zero with a four-character exponent"), ("0e+1000", "five: refused"),
    ("123456789012345678e+0001", "five characters on the Decimal path: refused"),
    ("01", "leading zero"), ("-01", "leading zero after minus"), ("00", "two zeros"), ("1.", "no fraction digits"),
    (".5", "no integer digits"), ("+1", "plus sign"), ("-", "minus only"), ("1e", "no exponent digits"),
    ("1e+", "no exponent digits"), ("0x10", "hex"), ("1.e5", "no fraction digits"), ("-.5", "no integer digits"),
    ("Infinity", "not JSON"), ("NaN", "not JSON"), ("1_000", "not JSON"),
)


# What JSONSerialization and MGJSON(any:) gave on macOS 27.2.1 where it differs from the decoder (recorded difference 1
# in docs/PORTABILITY-STEP2-JSON.md: the old path keeps one of two canonically equivalent keys by NSDictionary hash
# order, here the decomposed spelling and its value).
FOUNDATION = {
    "equivalent-keys-after-feff": "O{S65.301:D4000000000000000}",
}


def cases():
    out = []
    for name, text, fragments, about in INPUTS:
        data = text if isinstance(text, bytes) else _text(text)
        entry = {"name": name}
        # JSON readers drop U+FEFF from string values (Apple at the start, Linux corelibs elsewhere too), so inputs
        # that hold one are kept as hex.
        try:
            if b"\xef\xbb\xbf" in data:
                raise UnicodeError
            entry["utf8"] = data.decode("utf-8")
        except UnicodeError:
            entry["hex"] = data.hex()
        entry.update({"fragments": fragments, "value": expected(data, fragments), "about": about})
        if name in FOUNDATION:
            entry["foundation"] = FOUNDATION[name]
        out.append(entry)
    for token, about in NUMBERS:
        for fragments in (False, True):
            text = token if fragments else "[" + token + "]"
            short = token if len(token) <= 40 else "%s...%s (%d characters)" % (token[:20], token[-10:], len(token))
            name = ("number-top " if fragments else "number ") + short
            out.append({"name": name, "utf8": text, "fragments": fragments, "value": expected(_text(text), fragments),
                        "about": about})
    return out


# Scene-level parity with tools/scene_v1_check.py: `reason` is the Python checker's; `expectedDifference` records
# Swift's reason (`MGParser.scene(data:)`) where it differs. Both decoders are unchanged by this step; both repeated-key
# scans drop one U+FEFF at the start of a key, as the decoder does (duplicate-key parity, 2026-12-02).
SCENE = '{"v":1,"title":%s,"items":[{"id":"dot","k":"body","at":[3,4]}]%s}'
SCENES = (
    ("plain", SCENE % ('"Ab"', ""), None, None, "baseline"),
    ("trailing-comma", SCENE % ('"Ab"', ","), "json", None,
     "JSONSerialization (and so the decoder) allows one trailing comma; Python's json module does not"),
    ("title-leading-feff", SCENE % ('"' + BOM + 'Ab"', ""), "title", None,
     "Swift drops U+FEFF at the start of a string and accepts the title; Python keeps it and refuses it as Cf"),
    ("title-leading-feff-escaped", SCENE % ('"\\ufeffAb"', ""), "title", None, "the same, written as an escape"),
    ("key-leading-feff", '{"v":1,"title":"Ab","items":[{"id":"dot","k":"body","at":[3,4]}],"' + BOM + 'title":"Cd"}',
     "scene.key.duplicate.title", None,
     "Swift's decoder drops U+FEFF from the key, so it repeats title; both repeated-key scans drop it too and refuse "
     "the scene, so neither side picks a value"),
    ("equivalent-keys-after-feff",
     '{"v":1,"title":"Ab","items":[{"id":"dot","k":"body","at":[3,4]}],"' + BOM + '\u00e9":1,"e\u0301":2}',
     "scene.key.duplicate.e_", None,
     "canonically equivalent once the U+FEFF is dropped; both repeated-key scans drop it and compare canonically, so "
     "both refuse the scene before any decoder runs"),
    ("exponent-five-characters", '{"v":1,"title":"Ab","items":[{"id":"dot","k":"body","at":[3,4e+0000]}]}', None, "json",
     "JSONSerialization refuses an exponent written with more than four characters; Python reads it"),
    ("exponent-four-characters", '{"v":1,"title":"Ab","items":[{"id":"dot","k":"body","at":[3,4e+000]}]}', None, None,
     "four exponent characters are read by both"),
)


def scene_cases():
    out = []
    for name, text, reason, swift, about in SCENES:
        entry = {"name": name, "utf8": text, "reason": reason, "about": about}
        if swift is not None or name in ("trailing-comma", "title-leading-feff", "title-leading-feff-escaped"):
            entry["expectedDifference"] = {"swiftReason": swift, "why": about}
        out.append(entry)
    return out


def build():
    return {
        "format": FORMAT,
        "about": ("Shared JSON decode fixtures (portability step 2, seam 1). `cases`: input bytes (`utf8` text or "
                  "`hex`), whether fragments are allowed, and the value tree that the decoder gives (`value`, a "
                  "dump; null = refused), which is what JSONSerialization plus MGJSON(any:) gives on macOS 27.2.1 "
                  "except where `foundation` records the old result. `scenes`: scene bytes and "
                  "the Python checker's reason; an `expectedDifference` records Swift's reason where it differs. See "
                  "docs/PORTABILITY-STEP2-JSON.md."),
        "cases": cases(),
        "scenes": scene_cases(),
    }


def render(doc):
    return json.dumps(doc, ensure_ascii=False, indent=1) + "\n"


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    group = parser.add_mutually_exclusive_group(required=True)
    group.add_argument("--write", action="store_true")
    group.add_argument("--check", action="store_true")
    args = parser.parse_args(argv)
    text = render(build())
    if args.write:
        CASES.parent.mkdir(parents=True, exist_ok=True)
        CASES.write_text(text, encoding="utf-8", newline="\n")
        return 0
    current = CASES.read_text(encoding="utf-8") if CASES.exists() else ""
    if current != text:
        print("stale: run python3 tools/json_decode.py --write", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())

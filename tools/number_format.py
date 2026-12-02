# SPDX-License-Identifier: Apache-2.0
"""Portability step 2 (numbers): the shared number-formatting fixtures.

`docs/fixtures/semantics/number-format/cases.json` lists doubles by bit pattern and the text that Apple
`String(format:)` and each MartyGraphics wrapper gives for them. Two paths:

- `SPECS` (no locale): C printf `%f` and `%e`. Python's `%` operator writes the expected text; it rounds the exact
  binary value once, half to even, as printf does. Printf `%g` is left out: Apple's keeps trailing zeros after some
  exact ties (`%.6g` of 1589505 is `1.58950e+06`), Python's and glibc's do not.
- `POSIX_SPECS` (`locale: Locale(identifier: "en_US_POSIX")`): CoreFoundation formats through ICU. `posix_general`
  is a model of that path, observed on macOS 27.2.1: the shortest round-trip decimal (`repr`) rounded half to even,
  the `E±XX` form when the magnitude is below 1e-4 or above 10^precision, and `NaN`/`INF`.

The Swift `NumberFormatTests` check the same file against Foundation (Apple only) and against `MGNumberFormat` (any
host); see docs/PORTABILITY-STEP2-NUMBERS.md.

    python3 tools/number_format.py --write   # regenerate the fixtures
    python3 tools/number_format.py --check   # exit 1 when they are stale
"""

import argparse
from decimal import Decimal, ROUND_HALF_EVEN
import json
import math
from pathlib import Path
import struct
import sys

ROOT = Path(__file__).resolve().parents[1]
CASES = ROOT / "docs" / "fixtures" / "semantics" / "number-format" / "cases.json"
FORMAT = "mg-number-format/1"
# printf conversions the fixtures pin: the three `MGPhysics.format` precisions and `%.3e`.
SPECS = ("%.0f", "%.1f", "%.2f", "%.3e")
# The same conversions with the `en_US_POSIX` locale: `%.4g` is the video tick; `%.6g` is a second precision.
POSIX_SPECS = ("%.4g", "%.6g")
NAN = struct.unpack(">d", bytes.fromhex("7ff8000000000000"))[0]
NEGATIVE_NAN = struct.unpack(">d", bytes.fromhex("fff8000000000000"))[0]

# (value, why). Each value is listed once; the order is the file order.
VALUES = (
    (0.0, "zero"),
    (-0.0, "negative zero: printf keeps the sign; label and tick show 0"),
    (1.0, "integer"),
    (42.0, "integer"),
    (100.0, "label switches to %.0f at 100"),
    (1920.0, "integer, the largest canvas size"),
    (10000.0, "%.4g switches to the exponent form at 10^4"),
    (-10000.0, "the smallest video axis range value"),
    (9999.0, "largest integer that %.4g prints in full"),
    (1589505.0, "an integer tie at %.6g: rounds down to 1.5895E+06; Apple printf %.6g prints 1.58950e+06"),
    (345050.0, "an integer tie at %.4g: 3.45E+05; Apple printf %.4g prints 3.450e+05"),
    (0.5, "exact tie: %.0f rounds to even 0"),
    (1.5, "exact tie: %.0f rounds to even 2"),
    (2.5, "exact tie: %.0f rounds to even 2"),
    (-2.5, "negative exact tie"),
    (3.5, "exact tie: %.0f rounds to even 4"),
    (0.125, "exact tie at the third decimal"),
    (0.375, "exact tie at the third decimal"),
    (0.25, "exact tie at the second decimal"),
    (12.25, "exact tie at %.1f: rounds to even 12.2"),
    (12.75, "exact tie at %.1f: rounds to even 12.8"),
    (12.35, "not a tie: the double is below 12.35"),
    (999.5, "exact tie at %.0f with a carry to 1000"),
    (1234.5, "exact tie at %.0f and %.4g: even 1234"),
    (1235.5, "exact tie at %.0f and %.4g: even 1236"),
    (1.0625, "exact tie at %.4g: even 1.062"),
    (1.0635, "binary below the tie: printf %.4g 1.063; the locale path rounds 1.0635 half to even, 1.064"),
    (1.0645, "binary above the tie: printf %.4g 1.065; the locale path gives 1.064"),
    (1.1875, "exact tie at %.4g: odd, rounds up to 1.188"),
    (12345.0, "exact tie at %.4g in the exponent form: 1.234e+04"),
    (12355.0, "exact tie at %.4g in the exponent form: 1.236e+04"),
    (9999.5, "exact tie at %.4g: the locale path keeps the fixed form, 10000"),
    (10000.000000000002, "the next double above 10^4: the locale path switches to E+04"),
    (10000.4, "above 10^4: the locale path uses 1E+04"),
    (99995.0, "exact tie at %.4g: carries to 1e+05"),
    (0.005, "the double is above 0.005: %.2f gives 0.01"),
    (0.015, "the double is below 0.015: %.2f gives 0.01"),
    (0.025, "the double is above 0.025: %.2f gives 0.03"),
    (0.045, "the double is above 0.045"),
    (1.005, "the double is below 1.005: %.2f gives 1.00"),
    (2.675, "the double is below 2.675: %.2f gives 2.67"),
    (9.995, "the double is below 9.995: %.2f gives 9.99"),
    (9.999, "%.2f carries to 10.00"),
    (99.95, "%.1f carries to 100.0"),
    (99.995, "%.2f carries"),
    (0.004, "%.2f rounds to zero"),
    (-0.004, "%.2f gives -0.00; label shows 0"),
    (-0.005, "negative, above the tie"),
    (0.1, "not exact"),
    (0.30000000000000004, "0.1 + 0.2"),
    (1.0 / 3.0, "repeating"),
    (2.0 / 3.0, "repeating, rounds up"),
    (-0.3 + (0.6 - -0.3) * (1 / 3), "the second of 4 ticks on [-0.3, 0.6]: cancels to -5.55e-17, %.4g uses the exponent form"),
    (3.141592653589793, "pi"),
    (9.81, "standard gravity"),
    (0.333333, "a short decimal"),
    (123456.7, "label uses %.0f"),
    (0.0001, "%.4g keeps the fixed form at 10^-4"),
    (0.00009999999999999999, "the next double below 10^-4: the locale path uses 1E-04"),
    (0.00009999, "%.4g uses the exponent form below 10^-4"),
    (0.000099995, "near 10^-4: printf %.4g 9.999e-05, the locale path 1E-04 (it rounds the decimal 9.9995e-05)"),
    (1e-05, "exponent with two digits"),
    (-1e-10, "negative small tick"),
    (1e-07, "small"),
    (1e-100, "three exponent digits"),
    (1e-300, "very small"),
    (2.2250738585072014e-308, "smallest normal double"),
    (5e-324, "smallest subnormal double"),
    (-5e-324, "negative subnormal: %.2f gives -0.00"),
    (123456789.0, "nine digits"),
    (2.0 ** 53, "2^53"),
    (1e21, "10^21: fixed notation keeps every digit"),
    (-1e21, "negative 10^21"),
    (1e22, "10^22, exact in binary"),
    (1e23, "10^23: the double is 99999999999999991611392"),
    (123456789012345678901234.0, "large, not exact"),
    (1e100, "very large"),
    (1.7976931348623157e308, "largest double: %.0f prints 309 digits"),
    (float("inf"), "infinity"),
    (float("-inf"), "negative infinity"),
    (NAN, "NaN: printf prints nan; label shows a dash"),
    (NEGATIVE_NAN, "NaN with the sign bit: printf still prints nan"),
)


def bits(value):
    return struct.pack(">d", value).hex()


def label(value):
    """`MGPhysics.format(value, unit: "")`."""
    if not math.isfinite(value):
        return "—"
    magnitude = abs(value)
    text = "%.*f" % (0 if magnitude >= 100 else 1 if magnitude >= 10 else 2, value)
    if "." in text:
        text = text.rstrip("0").rstrip(".")
    return "0" if text == "-0" else text


def posix_general(value, precision):
    """`String(format: "%.<precision>g", locale: Locale(identifier: "en_US_POSIX"), value)` on Apple platforms."""
    if math.isnan(value):
        return "-NaN" if math.copysign(1, value) < 0 else "NaN"
    if math.isinf(value):
        return "-INF" if value < 0 else "INF"
    sign = "-" if math.copysign(1, value) < 0 else ""
    p = max(1, precision)
    a = abs(value)
    if a == 0:
        return sign + "0"
    shortest = Decimal(repr(a))
    rounded = shortest.quantize(Decimal(1).scaleb(shortest.adjusted() - p + 1), rounding=ROUND_HALF_EVEN).normalize()
    if a < 0.0001 or a > 10.0 ** p:
        digits = "".join(map(str, rounded.as_tuple().digits))
        mantissa = digits[0] + ("." + digits[1:] if len(digits) > 1 else "")
        exponent = rounded.adjusted()
        return sign + mantissa + "E" + ("-" if exponent < 0 else "+") + "%02d" % abs(exponent)
    return sign + format(rounded, "f")


def tick(value):
    """`MGVideoDrawing.tick(value)`: `%.4g` with the `en_US_POSIX` locale, negative zero shown as `0`."""
    return posix_general(0.0 if value == 0 else value, 4)


def build():
    seen = set()
    cases = []
    for value, why in VALUES:
        key = bits(value)
        if key in seen:
            raise ValueError("listed twice: %r" % value)
        seen.add(key)
        text = {spec: spec % value for spec in SPECS}
        text.update({"POSIX " + spec: posix_general(value, int(spec[2:-1])) for spec in POSIX_SPECS})
        text["label"] = label(value)
        text["tick"] = tick(value)
        cases.append({"bits": key, "value": repr(value), "why": why, "text": text})
    return {
        "format": FORMAT,
        "about": "Doubles by IEEE 754 bit pattern (big-endian hex) and the text Apple String(format:) gives: each spec "
                 "without a locale (printf), each 'POSIX' spec with Locale(identifier: \"en_US_POSIX\") (ICU), "
                 "`label` = MGPhysics.format(_:unit:) with an empty unit, `tick` = MGVideoDrawing.tick(_:). "
                 "Generated by tools/number_format.py.",
        "specs": list(SPECS),
        "posixSpecs": list(POSIX_SPECS),
        "cases": cases,
    }


def render(doc):
    return json.dumps(doc, indent=2, ensure_ascii=False) + "\n"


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
        print("stale: run python3 tools/number_format.py --write", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())

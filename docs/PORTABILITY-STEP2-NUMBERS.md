# Portability step 2: number formatting

[Proposal](PORTABILITY-PROPOSAL.md) · [Portability map](PORTABILITY-MAP.md#suggested-seams) · [Fixtures](fixtures/semantics/number-format/cases.json) · [Generator](../tools/number_format.py) · [Text classes (seam 3)](PORTABILITY-STEP2-TEXT.md)

Status: **one seam, implemented and tested on macOS 27.2.1.** This is seam 4 of the
[portability map](PORTABILITY-MAP.md#suggested-seams). `MGPhysics.format(_:unit:)` and the programmatic video axis
ticks no longer call Foundation `String(format:)`. They use one formatter written with the Swift standard library
only. On macOS 27.2.1 its text is byte-identical to the Foundation code it replaces for every shared fixture and for
1,000,000 seeded doubles ([Mac mini evidence](#mac-mini-evidence)). No file moved, no public API changed, and no reason
code or limit changed. No Windows, Linux or browser support is claimed.

## What changes

`MGNumberFormat` (`Sources/MartyGraphics/MGNumberFormat.swift`) has no `import`. The portability map therefore lists
it as `other`, a stricter group than Foundation-only.

| Function | Gives the text of |
| --- | --- |
| `MGNumberFormat.fixed(_:decimals:)` | `String(format: "%.<d>f", v)` |
| `MGNumberFormat.scientific(_:decimals:)` | `String(format: "%.<d>e", v)` |
| `MGNumberFormat.posixGeneral(_:significant:)` | `String(format: "%.<p>g", locale: Locale(identifier: "en_US_POSIX"), v)` |
| `MGNumberFormat.label(_:)` | the number text of `MGPhysics.format(_:unit:)` |
| `MGNumberFormat.tick(_:)` | `MGVideoDrawing.tick(_:)` |

`MGPhysics.format` keeps its `isFinite` guard and its unit rule, and takes the number text from `label`.
`MGVideoDrawing.tick` returns `MGNumberFormat.tick(value)`. There is no printf `%g` (see
[Apple printf `%g` is not C `%g`](#apple-printf-g-is-not-c-g)).

### Apple `String(format:)` has two number paths

The map named "`%.4g` with `en_US_POSIX`" as one formatter case. A probe on the Mac mini showed that the locale
argument selects a different algorithm:

- **No locale** (`MGPhysics.format`): C `printf`. Foundation gave the same bytes as the host `vsnprintf` for all 750
  probes (75 doubles × 10 conversions: `%.0f`, `%.1f`, `%.2f`, `%.10f`, `%.3e`, `%.0e`, `%.1g`, `%.4g`, `%.6g`,
  `%.17g`).
- **With a locale** (`MGVideoDrawing.tick`): CoreFoundation formats the number with ICU. 333 of the same 750
  probes gave other text.

The two paths differ in the digits, the switch to exponent form, and the spelling (mini probe, macOS 27.2.1):

| Value | `%.4g`, no locale | `%.4g`, `en_US_POSIX` | Why |
| --- | --- | --- | --- |
| 10000 | `1e+04` | `10000` | The locale path uses the exponent form only above 10^4. |
| 9999.5 | `1e+04` | `10000` | Same rule, applied to the value before rounding. |
| 12345 | `1.234e+04` | `1.234E+04` | Capital `E`. |
| 1.0635 | `1.063` | `1.064` | The double is below 1.0635. printf rounds the binary value; ICU rounds the decimal `1.0635`, half to even. |
| 1.0645 | `1.065` | `1.064` | The double is above 1.0645; the decimal `1.0645` is a tie. |
| 9.9995e-05 | `9.999e-05` | `1E-04` | The decimal rounds up to 1E-04. The exponent form is chosen before rounding. |
| 5e-324 | `4.941e-324` | `5E-324` | The shortest decimal of the smallest subnormal is `5e-324`. |
| NaN, −NaN, ∞ | `nan`, `nan`, `inf` | `NaN`, `-NaN`, `INF` | |

The existing test `ProgrammaticVideoTests.testTickFormattingUsesDoubleAndNormalizesZero` already pins
`tick(12345) == "1.234E+04"`. A printf-only formatter would have broken it, and it would also have changed the tick
glyph count that programmatic video validation adds up.

### Apple printf `%g` is not C `%g`

The first version of this change also had a printf `%g` (`general`), written to the C rule: in exponent form, trailing
fraction zeros are removed. Python and glibc follow that rule; the Linux check found 0 differences in 1,000,000 doubles.
The first gated mini run of the same check (commit `a42f10f`, 1,000,000 doubles) found 295 differences:

| Value | Conversion | Apple `vsnprintf` and `String(format:)` | C rule (glibc, Python) |
| --- | --- | --- | --- |
| 1589505 | `%.6g` | `1.58950e+06` | `1.5895e+06` |
| −345050 | `%.4g` | `-3.450e+05` | `-3.45e+05` |
| 789605 | `%.5g` | `7.8960e+05` | `7.896e+05` |

The check prints the first 50 differences. All 50 are printf `%g` of an integer below 10^15 whose rounding to the
precision is an exact tie that goes down to a digit 0. The rerun without printf `%g` (same seed, so the same doubles
and the same `%f` and `%e` conversions) had 0 differences, so all 295 were printf `%g`. A probe of 455 other values ×
9 precisions (integers, half-integers and small values, none of them a tie that goes down to a 0) gave 0 differences.

The pattern matches David Gay's `dtoa` in mode 2: its fast path strips trailing zeros, but an exact tie falls back to
its small-integer path, which keeps them. (This is inferred from the public `dtoa` source, not from Apple's.) Near-ties
at large exponents can take the same fallback, so a copy of this behaviour could not be proven complete from a sample.

No switched caller uses printf `%g`, so `general` was removed. The call site that still uses printf `%g`
(`Solid/MGSolidAnnotationMotion.swift:554`, `%.6g`) must handle this case in its own seam.

## Behaviour contract

### printf path: `fixed`, `scientific`, `label`

1. The digits come from the **exact** binary value: `m · 2^e` is expanded into decimal with integer arithmetic. There is
   no floating-point step, no libm, no locale and no global state.
2. The value is rounded once, **half to even**. A tie happens only when the double is exactly halfway: `%.0f` of 0.5,
   1.5, 2.5 gives `0`, `2`, `2`; `%.1f` of 12.25 gives `12.2`. A decimal literal that looks like a tie is not one:
   2.675 is stored below 2.675, so `%.2f` gives `2.67`.
3. A negative value keeps its sign even when it rounds to zero: `%.2f` of −0.004 is `-0.00`, of −0.0 is `-0.00`.
   (`label` then shows `0`, as before.)
4. `%f` never switches to exponent form: 1e21 is `1000000000000000000000`, 1e23 is `99999999999999991611392`, and the
   largest double prints all 309 digits.
5. `%e` has exactly the requested fraction digits and at least two exponent digits (`1.000e-05`, `4.941e-324`). A
   rounding carry moves the exponent (`%.3e` of 9999.5 is `1.000e+04`).
6. NaN is `nan` (also with the sign bit set); infinity is `inf` or `-inf`.

### `en_US_POSIX` path: `posixGeneral`, `tick`

These rules were observed on macOS 27.2.1 (and match the same CoreFoundation and ICU code in
swift-corelibs-foundation on Linux). Apple does not document them; the fixtures and the sweep pin them.

1. The digits come from the **shortest decimal that reads back as the same double**. `MGNumberFormat.shortest` takes
   them from the standard library's `Double.description`.
2. Those decimal digits are rounded to the precision (0 counts as 1), **half to even**.
3. The exponent form is used when the magnitude **before rounding** is below 0.0001 or above 10^precision. Otherwise
   the number is positional, without trailing fraction zeros. 10000 with `%.4g` is `10000`; the next double above it is
   `1E+04`.
4. The exponent form is `d.dddE±XX` with at least two exponent digits and no trailing fraction zeros.
5. Negative zero is `-0`; `tick` shows it as `0`, as before. NaN is `NaN` or `-NaN` (sign bit); infinity is `INF` or
   `-INF`.

### Both paths

The decimal point is always `.`. There is no digit grouping, no padding and no `+` sign on the number.

## Consumers

### Switched to `MGNumberFormat`

| Call site (after this change) | Symbol | Was |
| --- | --- | --- |
| `MGPhysics.swift:83` | `MGPhysics.format(_:unit:)` | `String(format: "%.\(digits)f", v)`, then the trimming that `label` now does |
| `MGVideoDrawing.swift:36` | `MGVideoDrawing.tick(_:)` | `String(format: "%.4g", locale: Locale(identifier: "en_US_POSIX"), normalized)` |

### Code that reaches the switched functions

These callers get the new formatter with no change of their own.

- `MGPhysics.format` is public API. In this package it has 33 call sites:
  - `MGParser.swift:827` and `:874`: number cells in arrays and tables are stored as their display text, and the
    cell-text limit is measured on that text. A different text could change accept or refuse.
  - `MGLesson.swift:207`: an `eq` check without a tolerance compares the display text of both numbers.
  - `Solid/MGSolidFacts.swift:76`, `:100`, `:135`, `:513`, `:514` and `:520`: learner-facing Solid numbers and their checks.
  - `MGTemplates.swift:51`, `:88`, `:92`, `:94`, `:348`, `:363`, `:383` and `:386`: template parameter reasons and node text.
  - `MGModel.swift:137` (`MGValue.text`), `MGDescribe.swift:85` and `:136`, `MGGeometryPack.swift:126` and `:134`,
    `MGAudioGraph.swift:53`, `Solid/MGSolidFrames.swift:163`.
  - Drawing: `MGCanvasRenderer.swift:1072`, `:1114`, `:1173`, `:1218`, `:1293` and `:1327`;
    `MartyGraphicsExplainerView.swift:415`; `MartyGraphicsLessonView.swift:323` and `:333`.
- `MGVideoDrawing.tick` is internal. `MGVideoDrawing.ticks(_:)` calls it for every axis and number-line tick:
  - `MGProgrammaticVideo.swift:96`: validation adds the tick text to the glyph budget of the layer. A different text
    could change accept or refuse.
  - `MGVideoDrawing.swift:105`, `:115` and `:184`: frame drawing, text bounds and the layout check.

### Python and web copies

- `tools/mg_expr.py` `format_number` (the `MGReadout` mirror) and `tools/semantic_fixtures.py` `model_format` copy
  `MGPhysics.format` with Python's `%.*f`, which rounds like printf. `tools/tests/test_number_format.py` checks both
  against every fixture `label`.
- **Python does not format ticks anywhere.** `posix_general` in `tools/number_format.py` is a model of the locale path
  that writes the fixtures; the Swift tests check those fixtures against Foundation.
- The web prototype's `formatFixed` and `format` (`tools/web-renderer/src/format.ts`) also copy `MGPhysics.format`, with
  exact `BigInt` arithmetic. This step does not check them against the new fixtures (that needs a Node build); its own
  `engine.unit.test.mjs` cases are unchanged.

### Not switched in this step

These still use `String(format:)`. Each is a later, separate change.

| Call site | Conversion | Why it waits |
| --- | --- | --- |
| `MGSliders.swift:47`, `:75`, `:114` and `:118` | `%.Nf`, `%.Ne` | Slider snapping and compact text; `tools/mg_expr.py` has its own mirror. `fixed` and `scientific` cover them. |
| `Solid/MGSolidFacts.swift:141` and `:145` | `%.Nf`, `%.2e` | Solid fact text, a different rule from `label`. |
| `Solid/MGSolidAnchorCheck.swift:120`, `:181` and `:239` | `%.1f`, `%.3f` | Solid anchor-check reasons. |
| `Solid/MGSolidAnnotationMotion.swift:554` | `%.6g` | Solid motion reasons. Printf `%g` needs the Apple tie rule above. |
| `Solid/MGSolidStillChecks.swift:227` | `%.2f` and a regular expression | Still-check reasons. |
| `MartyGraphicsMLKit/MGMLRendering.swift:650` | `%.4g` (any precision) with `en_US_POSIX` | The same locale path as `tick`, but in another module; `MGNumberFormat` is internal. |
| `MGEngine.swift:72`, `MGVideoExport.swift:39`, `Solid/MGSolidStillChecks.swift:50`, `MartyGraphicsMLKit/MGMLExport.swift:71` | `%02x`, `%02d`, `\u%04x`, `%05d` | Integers, not doubles. |

`tools/tests/test_number_format.py` fails if `MGPhysics.swift` or `MGVideoDrawing.swift` uses `String(format:)` again,
or if `MGNumberFormat.swift` gets an `import`.

## Fail-safe behaviour

- **Not-finite values.** `MGPhysics.format` still returns `—` before it formats; `label` does the same on its own. A
  parsed scene cannot give `tick` a NaN or an infinity: the schema bounds every range value to −10000…10000 and
  `ticks` to 2…20. If one arrives anyway, `tick` gives the Foundation text (`NaN`, `INF`), not a crash.
- **Precision.** A precision is clamped to 0…100. A negative precision counts as 0. Foundation would print more than
  100 digits; no caller can reach that (the switched callers pass 0, 1, 2 and 4). The longest text is therefore the
  309 integer digits of the largest double, a point and 100 decimals.
- **No partial state.** Every function is pure: no cache, no lock, no global, no allocation that depends on input size
  beyond the digits. It is safe to call from any thread.
- **Host changes.** The text no longer depends on the host's libc, Foundation, ICU or locale data. If a later Apple OS
  changes the Foundation text, the formatter keeps the pinned text and `NumberFormatTests.testFixturesMatchFoundation`
  and `testSeededSweepMatchesFoundation` fail on that OS. The difference must then be reviewed, as for seam 3.
- **Standard library.** The locale path reads its digits from `Double.description`, whose shortest round-trip digits
  are part of the Swift runtime on every platform. A change there would fail the shared fixtures on every host.

## Tests and fixtures

| Test | Runs where | Checks |
| --- | --- | --- |
| `NumberFormatTests.testFixturesMatchFoundation` | Apple only | Every fixture: each printf spec = `String(format:)`, each POSIX spec = `String(format:locale:)`, `label` and `tick` = the code before this change. |
| `NumberFormatTests.testSeededSweepMatchesFoundation` | Apple only | `MG_NUMBER_SWEEP` seeded doubles (default 20,000): per double, the old and new `MGPhysics.format` and `tick`, four printf conversions plus a random `%f` and `%e` precision (0…17), and the POSIX `%.4g`, `%.6g` and a random precision (0…17). Any difference fails. |
| `NumberFormatTests.testSharedFixtures`, `testStepOneFormatFixture`, `testPrecisionBoundsAndNonFinite` | any Swift host | The fixtures through `MGNumberFormat`, `MGPhysics.format` and `MGVideoDrawing.tick`; the step-1 corpus case `numeric/format`; clamping and non-finite text. |
| `tools/number-format/check/main.swift` | any Swift host, **ran on Linux and macOS** | Compiles only `MGNumberFormat.swift`: the fixtures, then a seeded sweep (default 1,000,000) against the host `vsnprintf`, `String(format:)` and `String(format:locale:)`. |
| `tools/tests/test_number_format.py` | Python | Fixtures current and well formed; coverage of the contract; the two paths differ where the table says; `mg_expr.format_number`, `model_format` and the generator models agree with every fixture; no `String(format:)` in the switched files. |

The sweep generator (SplitMix64, seed `0x4D474E554D464D54`) is the same in the XCTest and the standalone check, so
both see the same doubles. It cycles through four kinds: a random finite bit pattern (every exponent, subnormals
included), a decimal `k/10^d` (decimal ties), an exact binary tie `k/2^j`, and a random significand with a binary
exponent in −80…80 (label and tick sizes). The signs are random.

The fixtures are in [`fixtures/semantics/number-format/cases.json`](fixtures/semantics/number-format/cases.json),
written by `python3 tools/number_format.py --write`. Each case gives the double as its IEEE 754 bit pattern (so −0.0
and NaN with the sign bit are exact), a readable `value`, the reason it is there, and the expected text of
`%.0f`, `%.1f`, `%.2f`, `%.3e`, `POSIX %.4g`, `POSIX %.6g`, `label` and `tick`. The 82 cases cover:

- zero and negative zero; integers (1, 42, 100, 1920, 9999, ±10000);
- exact ties at each precision (0.5, 1.5, 2.5, −2.5, 3.5, 0.125, 0.375, 0.25, 12.25, 12.75, 999.5, 1234.5, 1235.5,
  1.0625, 1.1875, 12345, 12355, 9999.5, 99995, and the integer ties 1589505 and 345050 of the Apple printf `%g`
  finding) and decimal near-ties (0.005, 0.015, 0.025, 0.045, 1.005, 2.675, 9.995,
  12.35, 1.0635, 1.0645, 9.9995e-05);
- carries (9.999, 99.95, 99.995, 999.5, 9999.5, 99995);
- the `%g` and locale boundaries (0.0001 and the double below it, 10000 and the double above it, 10000.4);
- small values (1e-05 … 1e-300, the smallest normal and subnormal doubles, ±);
- large values (2^53, ±1e21, 1e22, 1e23, 1.2345678901234569e23, 1e100, the largest double);
- a tick that cancels to −5.55e-17; 0.1 + 0.2; 1/3; 2/3; π;
- ∞, −∞, NaN and NaN with the sign bit.

The [semantic fixture runner](../tools/semantic_fixtures.py) skips the `number-format/` folder, which has its own tests.

## Linux

The package does not build on Linux. The standalone check needs only `MGNumberFormat.swift`:

```sh
swiftc -O Sources/MartyGraphics/MGNumberFormat.swift tools/number-format/check/main.swift -o number-format-check
./number-format-check . 1000000
```

On Linux it compares with glibc `vsnprintf` and swift-corelibs-foundation. Corelibs builds `String(format:locale:)`
from the same CoreFoundation and ICU code as Apple, so it is a second host for the locale path. One known difference
is not in the sweep: glibc prints NaN with the sign bit as `-nan`, Apple as `nan`. The fixtures follow Apple.

## Rollback

Revert the step-2 commit. Nothing else depends on it:

- `MGNumberFormat` is internal. No public API, wire format, limit or reason code changed.
- `MGPhysics.format` and `MGVideoDrawing.tick` change one expression each. Going back to `String(format:)` changes them
  back.
- The fixtures, the generator, the Python test and the standalone check can stay. They do not depend on the Swift
  change.

## Mac mini evidence

All runs were on the Mac mini (macOS 27.2.1, build 26B131, Apple Swift 6.4.2) on 2026-12-02, 03:05–04:15 ET. They
used a scratch APFS clone, a `mini-mem.sh` GREEN check before every heavy step, and the heavy-job gate. Nothing was
installed; no xcodebuild and no simulator. Memory stayed GREEN at every sample (lowest free 42 %, swap 1,103 MB,
pressure level 1, largest process tree 932 MiB during the first build).

| Run | Source | Result |
| --- | --- | --- |
| Probe | 75 doubles × 10 conversions, `String(format:)` with and without `en_US_POSIX`, and `vsnprintf` | No locale = `vsnprintf` in 750 of 750. The locale path differs in 333 ([two paths](#apple-stringformat-has-two-number-paths)). |
| r1 build | `a42f10f`, `swift build --build-tests --jobs 1`, type-check warnings at 200 ms | Complete (86.3 s), 0 errors, 0 type-check warnings. The only other warnings are old deprecations. |
| r1 check | `tools/number-format/check`, `swiftc -O`, 1,000,000 doubles | **295 differences, all printf `%g`** ([the finding](#apple-printf-g-is-not-c-g)). The run was stopped before its test shards. |
| Probe 2 | 455 values × 9 precisions, `%g` and `%e`, none of them an integer tie | 0 differences. |
| r2 build | `0b820f0` (printf `%g` removed), incremental | Complete (9.9 s), 0 errors, 0 type-check warnings. |
| r2 check | the same check, 1,000,000 doubles | 82 fixtures, 9,000,000 texts against `vsnprintf`, `String(format:)` and `String(format:locale:)`: **0 failures** (68 s). |
| Targeted | `NumberFormatTests` with `MG_NUMBER_SWEEP=1000000`, then 19 classes that reach the switched code (programmatic video, captions, parser and fixture round trips, lessons, readouts, templates, sliders, Solid facts and reports), 6 shards, `--no-parallel` | 20 classes, 246 tests, 0 failures. The sweep: **1,000,000 doubles, 11,000,000 texts, 0 mismatches** with the code before this change (257 s). |
| Full suite | 46 shards (144 classes), `--no-parallel`, default sweep (20,000) | **1,357 run (= `--list-tests`), 1,353 passed, 0 failures, 4 skipped.** |

The 4 skips are not related to this change: a host accessibility check (`BoardTransitionHostTests`) and three writers
that need an environment variable (`GraphKindTests.testRenderReviewStills`,
`NativeWebParityFrameTests.testWriteNativeParityFrames`, `ChipRasterDeterminismTests.testChipRasterHashes`).

The standalone check also ran on Linux (Swift 6.4.3, Ubuntu 22.04 on WSL2, glibc and swift-corelibs-foundation) at
`0b820f0`: 82 fixtures, 1,000,000 doubles, 9,000,000 texts, 0 failures.

Not run: iOS (no simulator was used), older macOS versions, and the XCTest cases on Linux.

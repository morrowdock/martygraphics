# Portability step 2: canonical encode

[Proposal](PORTABILITY-PROPOSAL.md) · [Portability map](PORTABILITY-MAP.md#suggested-seams) · [Fixtures](fixtures/semantics/json-encode/cases.json) · [Model and generator](../tools/json_encode.py) · [Text classes (seam 3)](PORTABILITY-STEP2-TEXT.md) · [Number formatting (seam 4)](PORTABILITY-STEP2-NUMBERS.md)

Status: **switched** (decision (a), 2026-12-02; see [STATUS](#status)). This is seam 2 of the
[portability map](PORTABILITY-MAP.md#suggested-seams). `MGJSON.canonicalData` and `canonicalByteCount` now come from
`MGJSONEncode`, written with the Swift standard library only, instead of `JSONSerialization.data(withJSONObject:options:)`
with `[.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed]`. On macOS 27.2.1 it gives the same bytes for every value
whose object keys are in the [exact domain](#key-order) (ASCII keys of at most 64 characters with no run of more than
19 digits), and the same size for every value, so no limit changes. Outside the domain only the member order can
differ, and it is now the same in every process: the [recorded difference](#recorded-differences), accepted. On the Mac
mini, 1,342,741 seeded values with only exact keys gave 0 differences, and the full suite passed with the switch
([Mac mini evidence](#mac-mini-evidence)). No file moved, and no public API, limit or reason code changed. No Windows,
Linux or browser support is claimed.

## What changes

| File | Holds |
| --- | --- |
| `Sources/MartyGraphics/MGJSONEncode.swift` | `MGJSONEncode.bytes(_:keyOrder:)` and `count(_:)`: `MGJSON` to canonical UTF-8. `number(_:)` (C `%.17g`), `string(_:into:)` (escapes). `MGJSONKeyOrder`: the key order. |
| `Sources/MartyGraphics/MGModel.swift` | `canonicalData` (`encoded`) and `canonicalByteCount` call `MGJSONEncode`. |

The file has no `import`. It uses `MGNumberFormat.exact` and `MGNumberFormat.Digits` from
[seam 4](PORTABILITY-STEP2-NUMBERS.md) for the exact decimal digits of a double. The portability map lists it as
`other`, a stricter group than Foundation-only.

## What `JSONSerialization` writes on macOS 27.2.1

Three probe runs on the Mac mini (macOS 27.2.1, build 26B131, Apple Swift 6.4.2) encoded the values that `MGJSON.any`
makes (`NSNull`, `Bool`, `Double`, `String`, `[Any]`, `[String: Any]`) with the options above:

| Topic | macOS 27.2.1 | Evidence |
| --- | --- | --- |
| White space | None. `[]`, `{}`, `{"a":null,"b":[1,true,"x"]}`. | Probe 1 |
| Literals | `null`, `true`, `false`. A `Bool` is never a number. | Probe 1 |
| Numbers | **C `printf("%.17g")`**: the exact binary value rounded once to 17 significant digits, half to even; the exponent form `e±XX` when the decimal exponent is below −4 or at least 17; trailing fraction zeros removed. Not the shortest round trip: `0.1` is `0.10000000000000001`, `1e23` is `9.9999999999999992e+22`, `100` is `100`, `1e17` is `1e+17`, −0 is `-0`. | 324,014 doubles (random bit patterns, integers, short decimals, powers of 2 and 10) and 115,772 exact and near ties: every one equals Python's `'%.17g' % x` |
| Strings | `"` and `\` escaped; U+0008, U+0009, U+000A, U+000C, U+000D as `\b \t \n \f \r`; the other code points below U+0020 as `\u00xx` with lowercase hex; every other code point as UTF-8, including `/`, DEL, U+0085, U+2028, U+2029, U+FEFF and non-BMP text. No normalization (`e` U+0301 and U+212B stay as they are). Keys use the same rules. | Every code point U+0000…U+10FFFF (surrogates excepted) as a string: 34 are escaped |
| Key order | **`compare(_:options: [.numeric, .caseInsensitive, .forcedOrdering], range:, locale:)`**, that is CoreFoundation's `CFStringCompareWithOptionsAndLocale` with ICU. Not UTF-16, code point or Swift `<` order. | 8,911 pool pairs and 58,330 random pairs: that comparator agreed on all of them, UTF-16 order on 79 %, Swift `<` on 79 % |

### Numbers: why `%.17g` has no tie quirk here

Seam 4 found that Apple printf `%g` keeps trailing zeros after an exact tie that rounds down to a 0
([Apple printf `%g`](PORTABILITY-STEP2-NUMBERS.md#apple-printf-g-is-not-c-g)). At 17 digits this cannot occur. A tie at
17 significant digits needs an exact decimal value of 18 significant digits ending in 5. An integer of 18 digits is
above 2^53, so as a double it is even and has no such tie. A fraction m·2^−k (m odd, k ≥ 2) ends in 25 or 75, so the
17th digit is 2 or 7, and the rounded text never ends in a zero. The probe's 95,786 exact 18-digit ties all gave the C
result.

### Key order

CoreFoundation compares two keys in three steps (swift-corelibs-foundation `CFString.c`
`CFStringCompareWithOptionsAndLocale` and `CFStringUtilities.c` `_CFCompareStringsWithLocale`, Apache-2.0; checked
against the measured pairs, not assumed):

1. **Scan.** Both keys are read together. Two runs of ASCII digits compare by value, read into a `UInt64` that wraps
   on overflow. Equal values of different lengths record "the shorter run first" if nothing is recorded yet. Letters
   fold to lower case only after something is recorded. At the first other difference, the rest goes to step 2.
2. **ICU.** Each key from one character before the difference (further back over ASCII punctuation) goes to an ICU
   root collator: numeric on, primary strength first, then secondary, then case level and tertiary, then code points.
   For ASCII that gives: controls other than U+0009…U+000D are ignorable; then white space, punctuation and symbols in
   this order: tab, line feed, U+000B, U+000C, carriage return, space, ``_ - , ; : ! ? . ' " ( ) [ ] { } @ * / \ & # % ` ^ + < = > | ~ $``;
   then numbers by value (leading zeros ignored); then letters, lower case before upper case.
3. **End.** When one key runs out first it is first; else the recorded result.

`MGJSONKeyOrder` copies these steps for ASCII. A model of them in Python (`tools/json_encode.py` `key_compare`)
agreed with Foundation on all 416,384 pairs of probe 2: the 128 × 128 single characters, 150,000 random structured
pairs and 250,000 near pairs (one case flip, inserted zero or control, deletion or replacement).

**The exact domain** (`MGJSONKeyOrder.isExact`): ASCII keys of at most 64 UTF-16 units with no run of more than 19
digits. Outside it:

- **More than 64 UTF-16 units.** CoreFoundation compares in pieces (`_CFCompareStringsWithLocale` with a range that
  does not fit its 64-unit inline buffer). The sweeps found no difference there, but the piecewise path was not
  modelled, so these keys are outside the claim.
- **Non-ASCII.** ICU's full root tables apply (`é` sorts with `e`, fullwidth `ａ` with `a`). `MGJSONKeyOrder` gives
  every non-ASCII code point its own weight after the letters, in code point order.
- **A run of 20 or more digits.** Step 1 compares the wrapped `UInt64`, step 2 the true value, so Foundation's
  comparator is **not transitive** there: for `81m883876672569352707544632`, `81m88387667256935270754463` and
  `81m` DEL `88387667256935270754463` it says a < b, b < c and c < a. Its sorted output then depends on the order in
  which the dictionary hands over the keys, which follows Swift's per-process hash seed. Probe 3 ran one binary 20
  times: two such triples came out in three different orders; a control set in the domain came out the same each
  time. So the old `canonicalData` was not deterministic for these keys. `MGJSONKeyOrder` keeps the same two-step
  comparison but first puts the keys in code point order, so its result is the same in every process.

`MGJSONKeyOrder.sorted` always sorts the code-point-ordered keys, so no dictionary order reaches the output.

## Behaviour contract

`MGJSONEncode.bytes(value)` returns the bytes of `JSONSerialization.data(withJSONObject: value.any, options:
[.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed])` on macOS 27.2.1 for every value that `canonicalData`
encodes (finite numbers, nesting at most 64) and whose object keys are all in the exact domain. For every value it
encodes, `count(value)` equals that output's size, and `bytes(value, keyOrder: <Foundation's comparator>)` equals
that output byte for byte, except where Foundation's comparator is not transitive (a 20-digit run), where no order is
defined. It returns nil where `canonicalData` is empty.

- **Size.** Member order never changes the size, so `count` writes the value without sorting. The 8 KiB scene, 4 KiB
  patch, snapshot, control and line limits measure `canonicalByteCount`; `count` gives its value for every value, whatever the keys.
- **Fail closed alone.** The encoder refuses a non-finite number and nesting deeper than 64 (`maxDepth` =
  `MGLimits.depth`) by itself, and never recurses deeper than 64 levels. `canonicalData` still runs `measure()` first.
- **Deterministic.** The same value gives the same bytes in every process.

## Consumers

### Switched

One change in `MGModel.swift`: `encoded` (behind `canonicalData` and `canonicalString`) returns `MGJSONEncode.bytes`,
and `canonicalByteCount` returns `MGJSONEncode.count`, which does not sort keys. Both still run `measure()` first and
refuse the same values. Every consumer of the two properties, and what a key outside the domain changes for it:

| Consumer | Uses | Effect outside the domain |
| --- | --- | --- |
| Scene, patch, lesson, explainer, snapshot, control and line limits (`checkEntry`, `MGLessonSnapshot`, `MGLesson`, `MGLessonSession`, `MGExplainerState`, Solid parser and components) | `canonicalByteCount` | None: the size is exact for every value. |
| `MGLesson` and `MGExplainer` `statementStream`, session replay (`trial.feed`) | `canonicalString` | Member order of objects with such keys; replay parses the text again. |
| Lesson and explainer snapshots (`MGExplainerState` stores the lesson snapshot and views as JSON text) | `canonicalString` | Member order inside the stored text; `restore` parses it, so an old snapshot reads back the same value. |
| `MGLessonState.canonical` (public; "determinism checks and fingerprints") | `canonicalData` | Member order only for an out-of-domain key in the scene source, the controls or the beat. A parsed scene holds only its closed ASCII keys and template parameter names (1 to 16 lowercase ASCII letters, digits or `_`), all in the domain, so validated content gives the same bytes as before. |
| Solid `annotationFingerprint` (SHA-256 over the source's `canonicalString` and other fields) | `canonicalString` | Computed when a document compiles and compared only in the same process (`checkedFingerprint`, view and renderer); never stored or exported. |
| `MG3DView` scene signature | `canonicalString` | Compared only with itself in the same process. |
| `MGProgrammaticVideo.parse` (`JSONDecoder` reads `canonicalData`) | `canonicalData` | None: a decoder does not see the order. |

**Audit (2026-12-02).** No stored hash, digest, cache key, golden file, export receipt or protocol document depends on
the member order of an out-of-domain key. Export manifests and reports (`MGSolidRenderPlan`, `MGSolidReport`,
`MGExplainerReport`) hash the raw source files, not canonical bytes. The documents (`CAPABILITIES`, `CONCEPTS`,
`LESSONS`, `EXPLAINER`) state sizes of canonical JSON, which do not change. The web renderer
(`tools/web-renderer/src/json.ts`) and the Python checkers compute their own sizes and text and are not compared with
Swift's bytes. The full suite passed with the switch, so no test pins an in-domain text that changed.

### Not in this seam

| Call site | Use | Why |
| --- | --- | --- |
| `Solid/MGSolidReport.swift` | `JSONSerialization.data`, pretty printed, sorted | Report text with other options, not `canonicalData`. |
| `MartyGraphicsMLKit/MGMLKit.swift` | `JSONSerialization.jsonObject` | Another module (decode). |
| `MGJSON.any`, `MGJSON(any:)` | Foundation values for hosts | Public API, unchanged. |

## Recorded differences

1. **Member order for keys outside the exact domain** (non-ASCII, longer than 64 UTF-16 units, or a run of 20 or more
   digits). For example `{"e","E","é","f","z"}`: Foundation wrote `e`, `E`, `é`, `f`, `z`; the encoder writes `é`
   last. The size and every member's bytes are the same. The fixtures `outside latin`, `outside sharp s`,
   `outside width` and `outside scripts` record Foundation's text in `foundation`.

   For keys with a run of 20 or more digits Foundation had no stable order: its comparator is not transitive there
   ([Key order](#key-order)), and probe 3 ran one binary 20 times with two such key sets and got three different
   member orders for each, while a control set in the domain gave one order. The old `canonicalData` of such a value
   could change from one process to the next. The encoder's order is the same in every process.

   **Decided 2026-12-02: (a), switch with this order.** Reasons: Foundation's order was already not deterministic for
   20-digit runs; the size is exact everywhere, so no limit moves; parsed scene ids and keys are ASCII and short; and
   the [consumer audit](#switched) found no stored digest that depends on the order. Not chosen: (b) keep Foundation's
   comparator on Apple platforms for objects with such a key (keeps a Foundation dependency and the non-determinism),
   and (c) do not switch.

## Tests and fixtures

| Test | Runs where | Checks |
| --- | --- | --- |
| `JSONEncodeTests.testSharedFixtures` | any Swift host | Every fixture through `bytes` and `count`. |
| `JSONEncodeTests.testLimitsAgreeWithThePackage`, `testFailsClosedAndCountsWithoutTheSort` | any Swift host | `maxDepth`; refusals at depth 65 and for NaN and ±∞; `count` = size; a sorted key list. |
| `JSONEncodeTests.testKeyOrderIsATotalOrderInTheDomain` | any Swift host | 20,000 seeded key triples: antisymmetric, transitive, no ties. |
| `JSONEncodeTests.testFixturesMatchFoundation` | Apple only | Every fixture against `JSONSerialization` (or its recorded `foundation` text), with Foundation's comparator, and `canonicalByteCount`. |
| `JSONEncodeTests.testSeededSweepMatchesFoundation` | Apple only | `MG_ENCODE_SWEEP` seeded values (default 20,000): same bytes in the domain, same size everywhere, same bytes with Foundation's comparator; `canonicalData` and `canonicalByteCount`; two ASCII key pairs per value against Foundation's comparator. |
| `tools/json-encode/check/main.swift` | any Swift host | Compiles only `MGJSONEncode.swift` and `MGNumberFormat.swift`. Fixtures; a seeded sweep (default 1,000,000 values, 2,000,000 key triples); on Apple platforms against `JSONSerialization` and Foundation's comparator, elsewhere antisymmetry and transitivity in the domain. |
| `tools/tests/test_json_encode.py` | Python | Fixtures current and well formed; the Python model against every fixture; recorded `foundation` texts only outside the domain, with the same members and size; key-order rules and a seeded total-order check; no `import` and no Foundation names in the encoder; the sweep generator is the same text in both Swift files. |

The fixtures are in [`fixtures/semantics/json-encode/cases.json`](fixtures/semantics/json-encode/cases.json), written
by `python3 tools/json_encode.py --write`. Each case gives the value as a node (`["n"]`, `["t"]`, `["d", bits]`,
`["s", text]`, `["a", […]]`, `["o", [[key, node], …]]`, `["nest", kind, depth, node]`), the canonical `text` (`hex` when
it holds U+FEFF, which JSON readers drop from a string's start), its `count`, and `foundation` for a recorded
difference. The 106 cases cover literals and containers; 46 numbers (−0, 17-digit spellings, the 1e17 and 1e−4
switches, 18-digit ties both ways, subnormals, the largest double, 2^53, 2^63, 2^64); NaN and ±∞; 20 strings (every
control, quote, backslash, slash, DEL, C1, U+2028/U+2029, U+FEFF first and last, non-BMP, combining marks); key order
(all 128 ASCII characters in one object, case, digit runs and leading zeros, punctuation, controls, the 64-unit edge);
the outside-the-domain keys; and depth 64 and 65.

The sweep generator (SplitMix64, seed `0x4D47454E434F4445`) is the same text in the XCTest and in the standalone check,
between `BEGIN SWEEP GENERATOR` and `END SWEEP GENERATOR`. It writes random values (nested arrays and objects, chains of
60 to 66 levels), numbers (bit patterns, integers, short decimals, 18-digit ties, the 1e17, 1e−4 and 2^53 edges and
their neighbours, non-finite values), strings (ASCII, controls, escapes, Latin-1, U+2028, U+FEFF, BMP and non-BMP,
combining marks) and keys: ASCII identifier pieces, digit runs with leading zeros and up to 25 digits, punctuation,
white space and controls; near copies of a sibling key; and non-ASCII or longer than 64 units.

## Linux

The package does not build on Linux. The standalone check needs only two files:

```sh
swiftc -O Sources/MartyGraphics/MGJSONEncode.swift Sources/MartyGraphics/MGNumberFormat.swift \
    tools/json-encode/check/main.swift -o json-encode-check
./json-encode-check . 1000000
```

On Linux it checks the fixtures, `count`, determinism and the total order in the domain. It does not compare with
swift-corelibs-foundation, whose `JSONSerialization` writes other numbers (the shortest round trip) and sorts keys
another way.

## Other Apple OS versions

Not measured. The rules come from Foundation and ICU code that Apple ships with the OS. On another version
`JSONSerialization` may differ; the encoder does not. `testFixturesMatchFoundation` and
`testSeededSweepMatchesFoundation` fail on a system whose `JSONSerialization` differs.

## Rollback

Revert the switch commit (`MGModel.swift` only): `canonicalData` and `canonicalByteCount` call `JSONSerialization`
again, with its key order. Nothing else depends on it. `MGJSONEncode` is internal; its tests, fixtures and tools can stay.

## Mac mini evidence

All runs were on the Mac mini (macOS 27.2.1, build 26B131, Apple Swift 6.4.2) on 2026-12-02. They used a scratch
directory, a `mini-mem.sh` GREEN check before every heavy step, and the heavy-job gate. Nothing was installed; no
xcodebuild and no simulator.

| Run | Source | Result |
| --- | --- | --- |
| Probe 1 | `JSONSerialization`, `swiftc -O` | Key order: 8,911 pool pairs and 58,330 random pairs, all equal to `compare(options: [.numeric, .caseInsensitive, .forcedOrdering], locale:)` with the root or current locale. Strings: every code point, 34 escaped. Numbers: 324,014 doubles, all `%.17g`. |
| Probe 2 | the same | 115,772 doubles near or at 17-digit ties: all `%.17g`. 416,384 ASCII key pairs with five comparator variants; JSON order = comparator on 19,569 pairs. |
| Probe 3 | the same, 20 processes | Non-transitive triples: three different orders; control set: one order. |
| Check (pre-commit) | `tools/json-encode/check`, 200,000 values | 106 fixtures: 101 equal, 5 with keys outside the domain differ (now recorded). 134,597 values with only exact keys: 0 differences; 64,153 with a key outside: 9,386 in another order, sizes equal; 397,500 key pairs: 0 differences from Foundation's comparator. |
| e1 build | `e56a17c` (`fcd7a3d` plus the held switch of `canonicalData`), fresh APFS clone, `swift build --build-tests --jobs 1`, type-check warnings at 200 ms | Complete (87.9 s), 0 errors, 0 type-check warnings. The other warnings are older deprecations and stale-file notes of the cloned build folder. |
| e1 check | `tools/json-encode/check`, `swiftc -O`, 1,000,000 values | **PASS.** 106 fixtures, 4 with a recorded Foundation text. 671,650 values with only exact keys: **0 differences**. 321,769 with a key outside: 46,928 in another order, sizes equal, and the same bytes with Foundation's comparator (70 with a 20-digit key not compared). 1,986,838 key pairs: 0 differences from Foundation's comparator (96 s). |
| e1 targeted | `JSONEncodeTests` with `MG_ENCODE_SWEEP=1000000`, then 34 classes that reach `canonicalData` or `canonicalByteCount` (deep-JSON guards, bounds, parser, patches, repeated keys, numbers, lessons, programmatic video, explainers and their snapshots, round trip and protocol fixtures, Solid hardening, components and limits, arrows, dimensions, templates, streams, public engine), 7 shards | 252 tests; 1 failure, `testSharedFixtures`: a test error (below). The sweep: **1,000,000 values, 671,091 with only exact keys: 0 differences**; `canonicalData` = encoder and `canonicalByteCount` = size on every value; 322,113 with a key outside (46,667 in another order, sizes equal); 1,780,698 key pairs, 0 differences (871 s). Every other class passed with `canonicalData` switched. |
| e2 build | `635bc3a` (`6925837`, the test fix, plus the held switch), incremental | Complete (4.7 s), 0 errors, 0 type-check warnings. |
| e2 `JSONEncodeTests` | default sweep (20,000) | 6 tests, 0 failures. |
| e2 full suite | 47 shards (145 classes in 3 test targets), `--no-parallel`, `canonicalData` switched | **1,363 run (= `--list-tests`), 1,359 passed, 0 failures, 4 skipped.** |
| r3 build | `cf98ba0`: the switch, merged with origin/main `90b97df` (#136, JSON decode), fresh APFS clone | Complete (88.3 s), 0 errors, 0 type-check warnings. |
| r3 check | the standalone check, 1,000,000 values | **PASS.** 671,650 values with only exact keys: 0 differences; 1,986,838 key pairs: 0 differences. Outside the domain 46,945 values in another order (46,928 in e1: Foundation's order for 20-digit runs is not the same in every process), sizes equal. |
| r3 targeted | `JSONEncodeTests`, `JSONDecodeTests`; `SceneParseParityTests`, `TextClassTests`, `DeepJSONGuardTests`, `EngineBoundsTests`, `ParserRegressionTests`, `StreamRegressionTests`, `RepeatedKeyTests`, `PatchAtomicityTests`, `UnicodeNumbersTests`, `ProtocolFixtureTests`, `RoundtripFixTests`, `SceneRobustnessTests`, `NumberFormatTests`, `LessonCoreTests`, `LessonStreamTests`, `ProgrammaticVideoTests`, `PublicEngineTests`, `SceneTextParityTests`; 4 shards | **179 tests, 0 failures, 0 skipped.** |

The test error: `testSharedFixtures` required a recorded Foundation text for every fixture with a key outside the
domain. Three such fixtures (`outside long`, `outside uint64 wrap`, `outside long digits`) have none because
Foundation writes the same order for them. Commit `6925837` checks only what a recorded text claims; no `Sources` file
changed. The 4 skips are not related to this change: a host accessibility check (`BoardTransitionHostTests`) and three
writers that need an environment variable (`GraphKindTests.testRenderReviewStills`,
`NativeWebParityFrameTests.testWriteNativeParityFrames`, `ChipRasterDeterminismTests.testChipRasterHashes`).

Memory: GREEN at all 1,175 samples (lowest free 41 %, swap 1,096 MB, pressure level 1, largest process tree 898 MiB,
the build). The gate queued three shards behind another stream's jobs; none ran in parallel. Logs: 156 files copied
back and checked with `sha256sum -c` (tarball sha256 `d65ad274…ae7d`). Cleanup: no coordinator, runner, test or check
process and no gate ticket or lock left; the repository clone (1.0 GB), the bundles, binaries and large probe logs were
deleted; 3 MB of logs stay in the scratch directory.

Linux (StarkPC WSL2, Ubuntu 22.04.5, Swift 6.4.3), 2026-12-02, at `fcd7a3d` and again at `cf98ba0`: the standalone
check, 106 fixtures, 1,000,000 values, 1,796,859 key triples in the domain antisymmetric and transitive, **PASS**; no
type-check warning at 200 ms. At `cf98ba0` the JSON decode check (seam 1) also passed: 1,000,000 inputs, 2,000,000
decodes.

r3 (2026-12-02, 12:47-12:53 ET): GREEN at all 114 samples (lowest free 50 %). Logs: 21 files, `sha256sum -c` OK
(tarball sha256 `2cc885bf…ce15`); the clone, bundle and binary were deleted.

Not run: iOS (no simulator was used), older macOS versions, and the XCTest cases on Linux.

## STATUS

As of 2026-12-02, 12:55 ET: **switched (decision (a)), merged with origin/main (#136, JSON decode) and verified on the
merged head** (r3 above: build, standalone check, `JSONEncodeTests`, `JSONDecodeTests` and 18 parser and model
classes; Linux checks; 325 Python tool tests).

- **Done:** `MGJSONEncode` and `MGJSONKeyOrder`; the switch of `canonicalData` and `canonicalByteCount`; fixtures (106
  values) and the Python model; `JSONEncodeTests`; the standalone check; the Python test; the consumer audit; this
  page; map, CHANGELOG and FILES.json.
- **Verified on macOS 27.2.1 (before the merge):** byte-identical output for every value with only exact keys (0
  differences in 1,342,741 such values across the XCTest and standalone sweeps, and on 102 of 106 fixtures); the same
  size for every encodable value of both sweeps; the same bytes with Foundation's comparator for every value whose
  comparator is transitive; `MGJSONKeyOrder` = Foundation's comparator on 3,767,536 ASCII key pairs. With the switch,
  the full suite passed: 1,363 run, 0 failures, 4 skipped.
- **Decided:** recorded difference 1, option (a) (2026-12-02).

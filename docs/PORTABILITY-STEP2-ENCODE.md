# Portability step 2: canonical encode

[Proposal](PORTABILITY-PROPOSAL.md) · [Portability map](PORTABILITY-MAP.md#suggested-seams) · [Fixtures](fixtures/semantics/json-encode/cases.json) · [Model and generator](../tools/json_encode.py) · [Text classes (seam 3)](PORTABILITY-STEP2-TEXT.md) · [Number formatting (seam 4)](PORTABILITY-STEP2-NUMBERS.md)

Status: **switched** (decision (a), 2026-12-02; see [STATUS](#status)). This is seam 2 of the
[portability map](PORTABILITY-MAP.md#suggested-seams). `MGJSON.canonicalData` and `canonicalByteCount` now come from
`MGJSONEncode`, written with the Swift standard library only, instead of `JSONSerialization.data(withJSONObject:options:)`
with `[.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed]`. On macOS 27.2.1 it gives the same bytes for every value
in the [exact domain](#key-order): every object's keys are ASCII, at most 64 UTF-16 units, without a run of more than
19 digits, and no two keys of one object first differ in the zero padding of a number (`x1` and `x01`). It gives the
same size for every value, so no limit changes. Outside the domain only the member order can differ, and it is now the
same in every process, where Foundation's was not always: the [recorded difference](#recorded-differences), accepted.
Hosts that hash `canonicalData` see a new digest only for values outside the domain
([host compatibility](#host-compatibility)). No file moved, and no public API, limit or reason code changed. No
Windows, Linux or browser support is claimed.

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

A model of these steps in Python (`tools/json_encode.py` `apple_compare`) agreed with Foundation on all 416,384 pairs of
probe 2: the 128 × 128 single characters, 150,000 random structured pairs and 250,000 near pairs (one case flip,
inserted zero or control, deletion or replacement).

**Foundation's comparator is not transitive**, so `MGJSONKeyOrder` does not copy it:

- **Zero padding.** `0A` < `00a` (equal numbers, the shorter first, then case folds), `00a` < `0a` DEL (the first key
  runs out), and `0a` DEL < `0A` (no record yet, so ICU decides on case). All three keys are short ASCII.
- **A run of 20 or more digits.** Step 1 compares the wrapped `UInt64`, step 2 the true value: for
  `81m883876672569352707544632`, `81m88387667256935270754463` and `81m` DEL `88387667256935270754463` it says a < b,
  b < c and c < a.

Its sorted output on such keys depends on the order in which the dictionary hands them over, which follows Swift's
per-process hash seed. Probe 3 ran one binary 20 times: two 20-digit triples came out in three different orders each;
a control set in the domain came out the same each time. So the old `canonicalData` was not deterministic for these
keys.

**The order `MGJSONKeyOrder` uses** is the total order of step 2 applied to the whole key: primary weights (numbers by
value, leading zeros ignored), then case (lower first), then code points. Non-ASCII code points get a weight after the
letters, in code point order. A total order makes the sort well defined, so no dictionary order reaches the output.

**The exact domain** (`MGJSONKeyOrder.isExact(_:)`, for the keys of one object): every key ASCII, at most 64 UTF-16
units, no run of more than 19 digits; and no two keys whose first differing token is a pair of digit runs with the
same value (`MGJSONKeyOrder.hasPaddingPair`). There Foundation never records anything in step 1: the keys agree up to
the first difference, so ICU on the rest decides as ICU on the whole key, and Foundation's order is this total order.
Outside it:

- **Zero padding** (`x1` and `x01` in one object, more exactly a first difference in the padding): Foundation puts the
  shorter first and folds case after it; this order uses case first, then code points (`01` before `1`).
- **More than 64 UTF-16 units.** CoreFoundation compares in pieces (`_CFCompareStringsWithLocale` with a range that
  does not fit its 64-unit inline buffer); not modelled.
- **Non-ASCII.** ICU's full root tables apply (`é` sorts with `e`, fullwidth `ａ` with `a`).
- **A run of 20 or more digits:** Foundation's wrapped values, see above.

Ids that are zero padded but distinct as numbers (`wheel01`, `wheel02`, `wheel10`) are in the domain: their first
differences are numbers of different value.

## Behaviour contract

`MGJSONEncode.bytes(value)` returns the bytes of `JSONSerialization.data(withJSONObject: value.any, options:
[.sortedKeys, .withoutEscapingSlashes, .fragmentsAllowed])` on macOS 27.2.1 for every value that `canonicalData`
encodes (finite numbers, nesting at most 64) and whose objects are all in the exact domain. For every value it encodes,
`count(value)` equals that output's size, and `bytes(value, keyOrder: <Foundation's comparator>)` equals that output
byte for byte, except where Foundation's comparator is not transitive (zero padding, 20-digit runs), where its order
is not defined. It returns nil where `canonicalData` is empty.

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
| `MGLessonState.canonical` (public; "determinism checks and fingerprints") | `canonicalData` | Member order of objects outside the domain in the scene source. Scene keys and declared template parameter names (1 to 16 lowercase ASCII letters, digits or `_`) are ASCII, but a **raw template** takes free-form JSON parameters (`MGTemplate.validate`: only numbers, nesting and bytes are checked), and `MGParser` keeps them in `scene.source`; so any key can reach it. A host that stores a digest of it can see a new digest for such a scene. |
| LessonDemo `RotationLesson.fingerprint` (FNV-1a over `MGLessonState.canonical`) | `canonicalData` | Shown in the demo and compared within one run (slider against script); not stored. Its scene has only fixed ASCII keys. |
| Solid CLI `marty-solid components` (`catalog().canonicalString` on standard output) | `canonicalString` | Member order of the printed catalog. Its object keys are fixed names and component parameter names (`MGParser.identifier`: ASCII letters, digits and `_`, at most 24); only two names that first differ in zero padding fall outside the domain. Not compared with stored output in this repository. |
| Solid `annotationFingerprint` (SHA-256 over the source's `canonicalString` and other fields) | `canonicalString` | Computed when a document compiles and compared only in the same process (`checkedFingerprint`, view and renderer); never stored or exported. |
| `MG3DView` scene signature | `canonicalString` | Compared only with itself in the same process. |
| `MGProgrammaticVideo.parse` (`JSONDecoder` reads `canonicalData`) | `canonicalData` | None: a decoder does not see the order. |

**Audit in this repository (2026-12-02, corrected after review).** `canonicalByteCount` and decoders never see the
order. The documents (`CAPABILITIES`, `CONCEPTS`, `LESSONS`, `EXPLAINER`) state sizes of canonical JSON, which do not
change. Export manifests and reports written by this package (`MGSolidRenderPlan`, `MGSolidReport`,
`MGExplainerReport`) hash the source bytes they are given; a host that gives them `canonicalData` gets the digest of
those bytes. The web renderer (`tools/web-renderer/src/json.ts`) and the Python checkers compute their own sizes and
text and are not compared with Swift's bytes. No golden file pins a canonical text that changes: the full suite passed
with the switch. The first audit said that only in-domain keys reach `MGLessonState.canonical`; that was wrong for
raw templates (above).

### Host compatibility

Two hosts were read (read-only) for uses of `canonical`, `canonicalData`, `canonicalString` and fingerprints:

| Host (checkout read) | Use | Persisted? | Effect |
| --- | --- | --- | --- |
| morrowdock/marty, `release/resync` `70d8015` (`Sources/MartyEngine`) | `MartyJSON.ref(json)` = `"sha256:" + sha256(json.canonicalData)`: the document ref given to the model and the in-memory document cache | The cache is in memory; a ref the cache does not hold gets `cache.miss` ("send the full document again") | A ref is only valid in the process that made it. A value outside the domain gets another ref after the update; the client resends the document. |
| the same, `Render.swift` | Render directory key = sha256 of the engine revision (`MartyPin.engineRevision`), render format, the ref, size and component refs; `manifest.json` in the caches directory stores `ref` and the source sha256 (`MGSolidSource(data: json.canonicalData)`) | **Yes: `manifest.json` on disk holds digests of `canonicalData`.** | A new engine revision changes every render key, so a new build never reuses or compares an old manifest. A stored manifest of a document outside the domain names a ref that the new engine computes differently. |
| the same, `MartyEngine.swift` (component check) | `"source": {"bytes", "sha256"}` of `canonicalData` in the tool result | Returned to the caller, not stored by the host | Same digest change for a component outside the domain. |
| CollinCraig/Morrowdock, `slice/hide-unreviewed` `3d09680c` (`native-study/App/MartyLiveLesson.swift`) | Saves `session.snapshot().canonicalData` under a key that hashes the **raw lesson JSON text**, not canonical bytes; restores by parsing | Yes, the snapshot bytes | None: `restore` parses the text, so member order does not matter, and the key does not depend on the encoder. |
| the same (`MartyLiveLesson.swift`) | `facts.canonicalString` in a prompt | No | Member order in a prompt. |

**marty's engine revision.** `MartyPin.engineRevision` (`Sources/MartyEngine/JSONOut.swift`) is written by hand, but it
is the pinned MartyGraphics commit: `MartyEngineTests.testPinMatchesPackageResolved` fails unless `Package.swift` and
`Package.resolved` name the same commit, and the pull request template says a re-pin updates it. The current pin
(`8d1ab5e`) does not hold this change. So any re-pin to a MartyGraphics commit that holds it changes
`engineRevision`, and with it every render key, as FD asked: marty never compares a manifest across this change. No
marty change is needed beyond the normal re-pin.

Other Morrowdock `canonical` and `fingerprint` names (`WordLedger…`, `PhysicsAnchorWire`, `AILab…`) belong to its own
JSON types, not `MGJSON`.

### Not in this seam

| Call site | Use | Why |
| --- | --- | --- |
| `Solid/MGSolidReport.swift` | `JSONSerialization.data`, pretty printed, sorted | Report text with other options, not `canonicalData`. |
| `MartyGraphicsMLKit/MGMLKit.swift` | `JSONSerialization.jsonObject` | Another module (decode). |
| `MGJSON.any`, `MGJSON(any:)` | Foundation values for hosts | Public API, unchanged. |

## Recorded differences

1. **Member order for keys outside the exact domain** (non-ASCII, longer than 64 UTF-16 units, or a run of 20 or more
   digits, or two keys of one object that first differ in the zero padding of a number). For example
   `{"e","E","é","f","z"}`: Foundation wrote `e`, `E`, `é`, `f`, `z`; the encoder writes `é` last; and
   `{"a1","a01"}`: Foundation wrote `a1` first, the encoder writes `a01` first. The size and every member's bytes are
   the same. Seven fixtures record Foundation's text in `foundation`; `outside cycle` is marked `foundationUnstable`.

   Where Foundation's comparator is not transitive (zero padding, 20-digit runs) it had no stable order: probe 3 ran one
   binary 20 times with two such key sets and got three different member orders for each, while a control set in the
   domain gave one order. The old `canonicalData` of such a value could change from one process to the next. The
   encoder's order is total and the same in every process.

   **Decided 2026-12-02: (a), switch with this order.** Reasons: Foundation's order was already not deterministic for
   20-digit runs and some zero-padded keys; the size is exact everywhere, so no limit moves; parsed scene ids and keys
   are ASCII and short. The [host audit](#host-compatibility) found digests of `canonicalData` that marty stores in
   render manifests; a new engine revision never reads them back. FD confirmed (a) with that finding (2026-12-02), on
   two conditions: the CHANGELOG calls the order of out-of-domain keys a behaviour change and states the in-domain
   guarantee, and the change ships in an engine revision that changes `MartyPin.engineRevision` (it does, see above). Not chosen: (b) keep Foundation's
   comparator on Apple platforms for objects with such a key (keeps a Foundation dependency and the non-determinism),
   and (c) do not switch.

## Tests and fixtures

| Test | Runs where | Checks |
| --- | --- | --- |
| `JSONEncodeTests.testSharedFixtures` | any Swift host | Every fixture through `bytes` and `count`. |
| `JSONEncodeTests.testLimitsAgreeWithThePackage`, `testFailsClosedAndCountsWithoutTheSort` | any Swift host | `maxDepth`; refusals at depth 65 and for NaN and ±∞; `count` = size; a sorted key list. |
| `JSONEncodeTests.testKeyOrderIsTotal` | any Swift host | 20,000 seeded key triples, any keys: antisymmetric, transitive, no ties. |
| `JSONEncodeTests.testNonTransitiveFoundationSetsSortTheSameWay` | any Swift host | The zero-padding cycle and two 20-digit sets: outside the domain, one order for every input order; `hasPaddingPair` and `isExact` on zero-padded ids. |
| `JSONEncodeTests.testFixturesMatchFoundation` | Apple only | Every fixture against `JSONSerialization` (or its recorded `foundation` text; only the size for `foundationUnstable`), with Foundation's comparator, and `canonicalByteCount`. |
| `JSONEncodeTests.testSeededSweepMatchesFoundation` | Apple only | `MG_ENCODE_SWEEP` seeded values (default 20,000), whole values against `JSONSerialization`: same bytes when every object is in the domain, same size everywhere, same bytes with Foundation's comparator where it is transitive; `canonicalData` and `canonicalByteCount`; up to two ASCII key pairs per value in the domain against Foundation's comparator. |
| `tools/json-encode/check/main.swift` | any Swift host | Compiles only `MGJSONEncode.swift` and `MGNumberFormat.swift`. Fixtures; a seeded sweep (default 1,000,000 values and 2,000,000 key triples, any keys: antisymmetric, transitive); on Apple platforms whole values against `JSONSerialization` and in-domain pairs against Foundation's comparator. |
| `tools/tests/test_json_encode.py` | Python | Fixtures current and well formed; the Python model against every fixture; recorded `foundation` texts only outside the domain, with the same members and size; key-order rules; the zero-padding cycle in `apple_compare`; a seeded total-order check; `apple_compare` = `key_compare` on 30,000+ random pairs in the domain; no `import` and no Foundation names in the encoder; the sweep generator is the same text in both Swift files. |

The fixtures are in [`fixtures/semantics/json-encode/cases.json`](fixtures/semantics/json-encode/cases.json), written
by `python3 tools/json_encode.py --write`. Each case gives the value as a node (`["n"]`, `["t"]`, `["d", bits]`,
`["s", text]`, `["a", […]]`, `["o", [[key, node], …]]`, `["nest", kind, depth, node]`), the canonical `text` (`hex` when
it holds U+FEFF, which JSON readers drop from a string's start), its `count`, and `foundation` for a recorded
difference (`foundationUnstable` where Foundation's order is not defined). The 108 cases cover literals and containers; 46 numbers (−0, 17-digit spellings, the 1e17 and 1e−4
switches, 18-digit ties both ways, subnormals, the largest double, 2^53, 2^63, 2^64); NaN and ±∞; 20 strings (every
control, quote, backslash, slash, DEL, C1, U+2028/U+2029, U+FEFF first and last, non-BMP, combining marks); key order
(all 128 ASCII characters in one object, case, digit runs, punctuation, controls, the 64-unit edge); the keys outside the
domain (non-ASCII, longer than 64, 20-digit runs, zero padding, the cycle); and depth 64 and 65.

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

On Linux it checks the fixtures, `count`, determinism and that the order is total. It does not compare with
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
| Check (R1 pre-commit) | the total order, `tools/json-encode/check`, 200,000 values | 108 fixtures: 3 new texts outside the domain measured and recorded. 133,695 values in the domain (33,383 objects with 2+ members): 0 differences. |
| r4 build | `488b6ee`: the total order, the per-object domain, fresh APFS clone | Complete (87.8 s), 0 errors, 0 type-check warnings. |
| r4 check | the standalone check, 1,000,000 values | **PASS.** 108 fixtures (7 recorded Foundation texts, 1 unstable). **667,255 values with every object in the domain (166,105 objects with 2+ members): 0 differences** from `JSONSerialization`. 326,164 with an object outside: 80,890 in another order, sizes equal; the same bytes with Foundation's comparator except 59 where it may not be transitive. 1,986,838 key triples transitive; 1,569,988 pairs in the domain = Foundation's comparator (95 s). |
| r4 targeted | `JSONEncodeTests` (`MG_ENCODE_SWEEP=200000`) and `JSONDecodeTests`, then the 18 parser and model classes of r3, 4 shards | **180 tests, 0 failures, 0 skipped.** The sweep: 133,569 values in the domain, 0 differences; `canonicalData` = encoder and `canonicalByteCount` = size on every value; 316,162 in-domain key pairs = Foundation's comparator. |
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

r4 (2026-12-02, 13:08-13:16 ET): GREEN at all 190 samples (lowest free 52 %). Logs: 22 files, `sha256sum -c` OK
(tarball sha256 `464a9c37…098d`); the clone, bundle and binaries were deleted. Linux at `488b6ee`: the check, 108
fixtures, 1,000,000 values, PASS; 327 Python tool tests pass.

Not run: iOS (no simulator was used), older macOS versions, and the XCTest cases on Linux.

## STATUS

As of 2026-12-02: **switched (decision (a), confirmed by FD with the host finding); after review R1 the key order is a
total order and the parity domain is per object; verified (r4 below).**

- **Done:** `MGJSONEncode` and the total `MGJSONKeyOrder`; the switch of `canonicalData` and `canonicalByteCount`;
  fixtures (108 values) and the Python model; `JSONEncodeTests`; the standalone check; the Python test; the corrected
  consumer audit and the host audit; this page; map, CHANGELOG and FILES.json.
- **Verified on macOS 27.2.1 (r4, `488b6ee`):** byte-identical output for every value whose objects are in the domain
  (0 differences in 800,824 such values across the XCTest and standalone sweeps, 199,590 of their objects with two or
  more members, and on every in-domain fixture); the same size for every encodable value; the order is transitive on
  all 1,986,838 generated triples; it equals Foundation's comparator on 1,886,150 in-domain ASCII pairs; build,
  `JSONEncodeTests`, `JSONDecodeTests` and 18 parser and model classes pass. The full suite last ran on the switch
  before R1 (1,363 run, 0 failures); R1 changed only the order outside the domain, the tests and the docs.
- **Decided:** recorded difference 1, option (a) (2026-12-02), confirmed by FD with the marty manifest finding.

# Portability step 2: JSON decode

[Proposal](PORTABILITY-PROPOSAL.md) · [Portability map](PORTABILITY-MAP.md#suggested-seams) · [Fixtures](fixtures/semantics/json-decode/cases.json) · [Model and generator](../tools/json_decode.py) · [Text classes (seam 3)](PORTABILITY-STEP2-TEXT.md) · [Number formatting (seam 4)](PORTABILITY-STEP2-NUMBERS.md)

Status: **one seam, implemented and tested on macOS 27.2.1** (see [STATUS](#status)). This is seam 1 of the
[portability map](PORTABILITY-MAP.md#suggested-seams). Every JSON `Data` entry point of the package now decodes with
`MGJSONDecode`, written with the Swift standard library only, instead of `JSONSerialization.jsonObject(with:)` followed
by `MGJSON(any:)`. It gives the same value tree, or the same refusal, for every input those entry points pass to a
decoder, apart from one [recorded difference](#recorded-differences): on macOS 27.2.1 the 264 such fixtures and
1,834,762 seeded decodes gave 0 differences from the old path ([Mac mini evidence](#mac-mini-evidence)). No file moved,
no public API changed, and no reason code, limit or check order changed. Canonical encode (seam 2) is
[step 2 (canonical encode)](PORTABILITY-STEP2-ENCODE.md). No Windows, Linux or browser support is claimed.

## What changes

| File | Holds |
| --- | --- |
| `Sources/MartyGraphics/MGJSONDecode.swift` | `MGJSONDecode.value(_:fragments:)`: UTF-8 bytes to `MGJSON?`. `MGJSONReader` (one pass, nesting at most 64) and `MGJSONNumber` (the number rules). |
| `Sources/MartyGraphics/MGJSONDecimal.swift` | `MGJSONDecimal`: the Foundation `Decimal` that the system parser makes of a long number, and its `doubleValue`. `MGUInt128`, because the standard library's `UInt128` needs macOS 15 and iOS 18. |
| `Sources/MartyGraphics/MGModel.swift` | `MGJSON.decode(_:fragments:)` for `Data`. |

Both new files have no `import`. The portability map lists them as `other`, a stricter group than Foundation-only.

## What the system parser does on macOS 27.2.1

The rules come from five probe runs on the Mac mini (macOS 27.2.1, build 26B131, Apple Swift 6.4.2), 3,435 inputs in
all, each decoded with and without `.fragmentsAllowed`. The probe printed the class and `objCType` of every number, the
`Decimal` fields of every `NSDecimalNumber`, and the value after the `MGJSON.number(of:)` rule. Some results differ from
both RFC 8259 and swift-corelibs-foundation:

| Topic | macOS 27.2.1 | Example |
| --- | --- | --- |
| Byte order mark | One leading UTF-8 BOM is skipped. A second one, or one after whitespace or between tokens, is refused. | `EF BB BF {}` → `{}`; `EF BB BF EF BB BF {}` → refused |
| Whitespace | Space, tab, line feed, carriage return only. | `\f{}`, U+00A0, U+2028 → refused |
| Top level | Without fragments: an array or an object. | `1` → refused; with fragments → 1 |
| Trailing comma | **One comma after the last element or member is allowed.** | `[1,]` → `[1]`; `{"a":1,}` → `{"a":1}`; `[,]`, `[1,,]` → refused |
| Repeated key | **The first value is kept.** | `{"a":1,"a":2}` → `{"a":1}` |
| U+FEFF in a string | **One U+FEFF at the start of a decoded string or key is dropped**, raw or escaped. Later ones are kept. | `"﻿a"` → `a`; `"﻿﻿a"` → U+FEFF `a`; `"a﻿"` kept |
| Escapes | The JSON escapes only. A lone or reversed surrogate is refused. `\u0000` is allowed. | `"\ud800"` → refused |
| Raw bytes in strings | Below U+0020 refused; DEL allowed; invalid UTF-8 refused. | |
| Number grammar | RFC 8259. Leading zeros, `1.`, `.5`, `+1`, `NaN`, `Infinity` refused. | |
| Exponent length | **An exponent written with more than four characters after `e` (sign included) is refused**, whatever its value. | `1e0001`, `1e+001` read; `1e+0001`, `1e-1000` refused |
| Integers | No fraction and no exponent: `Int64`, else (not negative) `UInt64`, both exact. | `9223372036854775808` → `UInt64` |
| Long numbers | Otherwise, **more than 17 digits** (the `0` of `0.` does not count; zeros after the point do) → `NSDecimalNumber`. | `0.12345678901234567` → double; `0.123456789012345678` → Decimal; `0.000000000000000001` → Decimal |
| Decimal | Truncates past 128 bits; exponent must stay in −128…127; its `doubleValue` is **not correctly rounded**. | `1.00000000000000011102230246251565404236316680908203125` → `1.0000000000000004` |
| Other numbers | The correctly rounded double. +∞ is refused, −∞ is kept. | `1e309` → refused; `-1e309` → −∞ |

Then `MGJSON(any:)` keeps `CFBoolean` as `.bool` and other numbers as `.number`, refuses a non-finite number and a
container at level 64 or deeper, and applies the 2^53 rule of `MGJSON.number(of:)`: an `Int64` or `UInt64` past ±2^53
whose conversion rounded toward zero moves one step away from zero, and a double or Decimal of exactly ±2^53 moves one
step away from zero.

### The `Decimal` rules

The decimal path follows `Decimal._decimal(from:)`, `compact()` and `doubleValue` of swift-foundation at
`swift-6.1-RELEASE` (Apache-2.0). Later swift-foundation (`main`) rounds the dropped digits half to even. macOS 27.2.1
truncates: `999999999999999999999999999999999999999` (39 nines) gives the significand 38 nines and exponent 1, not
10^38. The probe printed the `Decimal` fields, so this is observed, not inferred.

1. Digits go into a 128-bit significand. From the first digit that does not fit, the rest are dropped: a dropped
   integer digit adds one to the exponent, a dropped fraction digit changes nothing.
2. Each kept fraction digit subtracts one from the exponent. The exponent must stay in −128…127 at every step, the
   written exponent must be at most 254 in magnitude, and their sum must be in −128…127. Otherwise the parser refuses
   the text.
3. `compact()` removes trailing zeros and multiplies back while the exponent is above 127. A zero is +0, also when the
   text is negative (`-0.000000000000000000` → +0, while `-0.0` → −0).
4. `doubleValue` adds the 16-bit words of the significand in a `Double` (most significant first, `d = d·65536 + w`),
   then multiplies or divides by 10 once per exponent step.

## Behaviour contract

`MGJSONDecode.value(bytes, fragments:)` returns the `MGJSON` that `JSONSerialization.jsonObject(with: bytes, options:
fragments ? .fragmentsAllowed : [])` followed by `MGJSON(any:)` returns on macOS 27.2.1, for every input that is UTF-8
with no NUL byte and nests at most 64 levels: the same tree, numbers equal bit for bit, strings equal scalar for scalar,
and nil where that path gives nil. The one exception is [keys that are canonically equivalent](#recorded-differences).

- **Bool and number.** `true` and `false` are `.bool`; every number is `.number`. The tokens decide it, as
  `CFBoolean` did.
- **2^53.** As above. The XCTest checks `MGJSONNumber.exactLimit == MGSolidLimitDetail.exactLimit`.
- **Dropped values.** A repeated key's later values are never converted, so a later `-1e400` does not refuse the
  object (`{"a":1,"a":-1e400}` → `{"a":1}`), as before.
- **Fail closed alone.** The decoder refuses invalid UTF-8, a NUL byte and nesting deeper than 64 (`maxDepth` =
  `MGLimits.depth`) by itself. It never recurses deeper than 64 levels, so a 100,000-bracket input is refused without
  a deep stack.

## Checks before the decoder

The entry points keep their checks and their order. Only the last step of each changed.

| Order | Check | Reason (scene entry point) |
| --- | --- | --- |
| 1 | Raw-byte bound (`data.count`) | `json`, or the entry point's bytes reason |
| 2 | `MGJSON.dataRefusal`: UTF-8 only, no NUL byte (`utf8Nesting`) | `json` |
| 3 | `MGJSON.dataRefusal`: nesting pre-scan (`textNesting`), at most 64 or the entry point's limit | `scene.depth` |
| 4 | Scenes only: repeated-key scan (`MGParser.duplicateKeyRefusal`, `MGJSON.duplicateKeyPath`). Keys compare as the decoder reads them: escapes decoded, one leading U+FEFF dropped, canonically equivalent spellings equal ([repeated keys](#repeated-keys-swift-and-the-python-checker)) | `scene.key.duplicate.<path>` |
| 5 | **`MGJSON.decode`** (was `JSONSerialization` then `MGJSON(any:)`) | `json` |

The [scene parse fixtures](fixtures/scene-parse-parity/expectations.json) keep their outcomes: one leading BOM is
accepted, two leading BOMs are refused with `json`, a BOM between tokens is refused with `json`, and a U+FEFF inside a
title (`Before﻿after`) is refused with `title`. `testSceneCorpusMatchesFoundation` runs every `*.scene.json` and
`*.scene.json.utf8` file under `docs/fixtures`, the 61 text-class scenes and the decode fixture scenes through
`MGParser.scene(data:)` and through the old path, and requires the same reason.

## Consumers

### Switched to `MGJSONDecode`

Each call site changes one expression. Before, each was `try? JSONSerialization.jsonObject(with:)` and `MGJSON(any:)`
(or, in `MGParser`, `scene(object:)`, which calls `MGJSON(any:)`).

| Call site | Symbol | Options |
| --- | --- | --- |
| `MGParser.swift:144` | `MGParser.scene(data:programmaticVideo:)` | |
| `MGParser.swift:180` | `MGParser.scene(data:)` | |
| `MGParser.swift:198` | `MGParser.scene(data:extraTemplates:)` | |
| `MGPatch.swift:37` | `MGPatch.parse(data:)` | |
| `MGStream.swift:221` | `MGStreamParser.json(_:)`, the preview members | fragments |
| `MGLesson.swift:236` | `MGLesson.parse(data:)` | |
| `MGLessonSession.swift:421` | `MGLessonSession.handle(_:)`, one statement | |
| `Explainer/MGExplainer.swift:143` | `MGExplainer.topLevelKind(_:)` | |
| `Explainer/MGExplainer.swift:156` | `MGExplainer.parse(data:)` | |
| `Explainer/MGExplainerSession.swift:497` | `MGExplainerSession.handle(_:)`, one statement | |
| `Explainer/MGExplainerState.swift:539` | `MGExplainerSession.restore(data:pacing:clock:library:)` | |
| `Explainer/MGExplainerState.swift:569` | `restore`, each stored statement text | fragments |
| `Solid/MGSolidParser.swift:404` | `MGSolidParser.document(data:reusing:library:profile:)` | |
| `Solid/MGSolidParser.swift:500` | `MGSolidParser.patchJSON(_:)` | |
| `Solid/MGSolidComponents.swift:110` | `MGSolidLibrary.add(_:compile:)` | |
| `Solid/MGAnnotationLayout.swift:602`, `:621` | `annotationPlacements`, `stillPlacements(_:title:)`: `JSONEncoder` output read back | |
| `MGProgrammaticVideo.swift:82` | `MGProgrammaticVideo.parse(_:)`: the bundled `scene-2d-layer` schema | |

`MGParser.scene(data:programmaticVideo:)` read the `layer2d` key from the Foundation dictionary; it now reads it from
the decoded `MGJSON` object. Both read the same key of the same tree.

### Not switched

| Call site | Use | Why |
| --- | --- | --- |
| `MGModel.swift` `canonicalData`, `canonicalByteCount` | encode | Seam 2: now `MGJSONEncode` ([step 2 (canonical encode)](PORTABILITY-STEP2-ENCODE.md)). |
| `Solid/MGSolidReport.swift:56` | `JSONSerialization.data` (encode, pretty) | Report text, not decode. |
| `MartyGraphicsMLKit/MGMLKit.swift:155` | `JSONSerialization.jsonObject` | Another module; `MGJSONDecode` is internal. |
| `MGJSON(any:)`, `MGParser.scene(object:)` and the other `object: Any` entry points | Foundation values from a host | Public API, unchanged. |

`python3 -m unittest tools.tests.test_json_decode` fails if any file in `Sources/MartyGraphics` calls
`JSONSerialization.jsonObject` again, or if `MGJSONDecode.swift` or `MGJSONDecimal.swift` gets an `import`.

## Recorded differences

1. **Keys that are canonically equivalent but not the same scalars**, in one object: for example `"é"` written as
   U+00E9 and as `e` U+0301. `JSONSerialization` makes an `NSDictionary` with two keys; bridging it to
   `[String: Any]` keeps one, picked by the dictionary's hash order, not by document order (probe:
   `{"é":1,"é":2}` gives 1 in one key order and 2 in the other, for three different pairs). The decoder keeps the
   first key and value in document order, the same rule as an exact repeat (decision, 2026-12-02: keep this
   deterministic rule). The old choice cannot be reproduced without Foundation's hash function and table size.
   `testCanonicallyEquivalentKeysKeepTheFirst` pins the new rule and checks that the old path kept one of the two
   values. Lessons, patches, explainers, Solid documents and snapshots can reach it.

   **Scenes no longer reach it.** The repeated-key scan compares the keys after their escapes are decoded, as Swift
   strings, so `"é"` and `"e\u0301"` in one scene object are refused as `scene.key.duplicate.…` before any decoder
   runs. Until 2026-12-02 the scan kept a leading U+FEFF that the decoder drops (`MGJSONReader.string()`), so
   `{"\uFEFFé":1,"e\u0301":2}` passed the scan and the two keys became one only after decoding. The scan now drops
   that U+FEFF too ([repeated keys](#repeated-keys-swift-and-the-python-checker)):

   | Input | Old path (macOS 27.2.1) | Decoder |
   | --- | --- | --- |
   | value fixture `equivalent-keys-after-feff`: `{"\uFEFFé":1,"e\u0301":2}` | one key, `e` U+0301, value 2 | one key, U+00E9, value 1 |
   | scene fixture `equivalent-keys-after-feff`: a valid scene plus those two keys at the top level | `scene.key.duplicate.e_` (before 2026-12-02: `scene.unknown.?`) | the same |

   Three non-ASCII characters are canonically equivalent to ASCII ones (U+212A KELVIN SIGN to `K`, U+037E to `;`,
   U+1FEF to `` ` ``); no scene, lesson, patch or explainer key and no built-in template parameter contains `K`, `;`
   or `` ` ``, so a merged key in a scene, lesson, patch or explainer is never a known one.
2. **Inputs that no entry point passes to a decoder.** The decoder refuses them; `JSONSerialization` sometimes
   reads them: UTF-16 and UTF-32 text with a byte order mark (`FF FE`, `FE FF`); text that is not valid UTF-8, where
   it can put U+FFFD in a string (the mini sweep printed `"\xA9an"` → `"\u{FFFD}an"`); and a repeated key whose
   dropped value nests deeper than 64. Every `Data` entry point refuses all of these first (`dataRefusal`: UTF-8, NUL
   bytes, nesting), and the stream previews read text that is already a Swift `String`. The XCTest sweep skips these
   inputs; the standalone check counts them (on the mini: 82,619 of 1,000,000 inputs, 187 of their decodes differ)
   and does not fail on them.

## Found, not changed

- **Leading U+FEFF and the repeated-key scan.** Changed on 2026-12-02: see
  [repeated keys](#repeated-keys-swift-and-the-python-checker).
- **Swift and the Python checker.** `tools/scene_v1_check.py` uses Python's `json` module. These differences were
  already there and are pinned as `expectedDifference` scenes in the fixtures: a trailing comma (Swift accepts,
  Python `json`); a title that starts with U+FEFF, raw or escaped (Swift drops it and accepts, Python refuses
  `title`); a single key that starts with U+FEFF and repeats no other key (Swift drops the U+FEFF and reads the key,
  Python refuses `scene.unknown.?`); and a five-character exponent such as `4e+0000` (Swift `json`, Python accepts).
  Python also keeps integers past 2^53 exactly and rounds long numbers correctly, where Swift does not. A key that
  starts with U+FEFF and repeats another key was a fifth difference until 2026-12-02; both now refuse it.

## Tests and fixtures

| Test | Runs where | Checks |
| --- | --- | --- |
| `JSONDecodeTests.testSharedFixtures` | any Swift host | Every fixture through `MGJSONDecode.value` and `MGJSON.decode(Data)`. |
| `JSONDecodeTests.testSceneFixtures` | any Swift host | The fixture scenes through `MGParser.scene(data:)`: Swift's reason. |
| `JSONDecodeTests.testFailsClosedWithoutTheEntryChecks`, `testLimitsAgreeWithThePackage`, `testUInt128Edges` | any Swift host | Refusals without the entry checks; `maxDepth`, `exactLimit`; 128-bit edges. |
| `JSONDecodeTests.testFixturesMatchFoundation` | Apple only | Every fixture in the entry points' domain through `JSONSerialization` and `MGJSON(any:)`. |
| `JSONDecodeTests.testSeededSweepMatchesFoundation` | Apple only | `MG_JSON_SWEEP` seeded inputs (default 20,000), with and without fragments: same tree or both refuse. Every input that decodes to an object also goes through `MGParser.scene(data:)` and the old scene path: same reason. |
| `JSONDecodeTests.testSceneCorpusMatchesFoundation` | Apple only | The scene fixture corpus through both scene paths. |
| `JSONDecodeTests.testCanonicallyEquivalentKeysKeepTheFirst` | Apple only | Recorded difference 1. |
| `tools/json-decode/check/main.swift` | any Swift host | Compiles only the two decoder files. Fixtures; a seeded sweep (default 1,000,000 inputs); on Apple platforms each input against `JSONSerialization` and a copy of `MGJSON(any:)`. |
| `tools/tests/test_json_decode.py` | Python | Fixtures current and well formed; the Python model against every fixture; the fixture scenes through `tools/scene_v1_check.py`; the sweep generator is the same text in both Swift files; no `import` in the decoder; no `JSONSerialization.jsonObject` in the package. |

The fixtures are in [`fixtures/semantics/json-decode/cases.json`](fixtures/semantics/json-decode/cases.json), written by
`python3 tools/json_decode.py --write`. `tools/json_decode.py` is a third copy of the rules, in Python. Each case gives
the input (`utf8`, or `hex` for invalid UTF-8 and for any input that holds U+FEFF, because JSON readers drop U+FEFF
from string values), `fragments`, and the value as a dump: `N`, `T`, `F`, `D<bit pattern>`, `S<code points>`, `A[…]`,
`O{key:value,…}` with keys sorted by code points; `null` when refused. Where the old path's result differs (recorded
difference 1), `foundation` holds it; the Apple tests check the old path against it. The 273 cases cover the table
above:

- byte order marks (one, two, after a space, between tokens, after the value, alone, before a fragment);
- whitespace, top-level values with and without fragments, garbage after the value;
- trailing commas (allowed and refused forms), missing commas and colons, non-string keys, comments, literals;
- repeated keys (exact, escaped, after U+FEFF, with a dropped or kept −∞), keys that are canonically equivalent only
  after U+FEFF is dropped, case and NUL in keys;
- every escape, bad escapes, surrogate pairs and lone surrogates, raw controls, DEL, 2- to 4-byte UTF-8, invalid
  UTF-8, U+FEFF at the start, twice, escaped and elsewhere;
- nesting 64 and 65, arrays and objects;
- 95 number tokens, each in an array and as a fragment: zeros and negative zero, ±2^53 ± 1 as integers and doubles,
  `Int64` and `UInt64` bounds, the 17/18-digit switch, Decimal truncation, overflow, underflow and compaction,
  exponents of four and five characters, ±∞, subnormals and the invalid forms.

The sweep generator (SplitMix64, seed `0x4D474A534F4E4445`) is the same text in the XCTest and in the standalone check,
between `BEGIN SWEEP GENERATOR` and `END SWEEP GENERATOR`. It writes random documents (nested arrays and objects with
random whitespace, trailing and doubled commas, repeated and U+FEFF keys, escaped keys, kept and dropped ±∞ values),
random strings (escapes, surrogates, raw controls, U+FEFF), number tokens (anchors near 2^53, 2^63, 2^64 and 2^128;
integers up to 45 digits; fractions with up to 140 leading zeros; exponents of one to six characters; random doubles;
the 17/18-digit boundary; invalid forms), deep chains of 60 to 67 levels, leading byte order marks, and random byte
edits of all of these. Every input is decoded with and without fragments. The inputs are generated by the tests at
run time; none is committed.

## Python checker

`tools/scene_v1_check.py` changed once, for [repeated keys](#repeated-keys-swift-and-the-python-checker). See
[Found, not changed](#found-not-changed) for the pinned differences.

## Repeated keys: Swift and the Python checker

Added 2026-12-02. The two sides read a repeated key differently: Python's `json` keeps the **last** value of an exact
repeat and keeps canonically equivalent spellings (`é` as U+00E9 and as `e` U+0301) as two keys; the Swift decoder
keeps the **first** value, and Swift strings make canonically equivalent spellings one key. So neither side may pick
a value: both refuse a scene object that repeats a key, before any decoder runs (step 4 above,
`scene.key.duplicate.<path>`, the reason both sides already gave for an exact repeat).

**Change.** Both repeated-key scans (`MGKeyScanner` in `MGModel.swift`, `KeyScanner` in `tools/scene_v1_check.py`)
now drop one U+FEFF at the start of a decoded key before they compare it, as the decoder does. Before, a key that
repeated another only after the decoder dropped its U+FEFF passed both scans: Swift then merged the two keys (first
value kept, scene accepted) while Python kept two keys and refused the extra one as unknown. Now both refuse it with
`scene.key.duplicate.<path>`, and the path names the key without the U+FEFF. The check order is unchanged, and
duplicate paths use the stripped spelling: two identical `"﻿title"` keys were already a duplicate, but the
reported path changes from `_title` to `title`. The stream
parser feeds the same scanner, so its previews stop at such a key too. The browser prototype
(`tools/web-renderer`) is unchanged: it refuses a leading byte order mark with `json`, keeps a U+FEFF in a key, and
refuses the extra key as unknown, so it picks no value either.

**Fixtures** ([scene parse fixtures](fixtures/scene-parse-parity/expectations.json), run by
`SceneParseParityTests` and `test_shared_scene_parse_parity`; native = `MGParser.scene(data:)`):

| Fixture | Input (after a valid scene) | Native | Python |
| --- | --- | --- | --- |
| `duplicate-title` | `title` twice at the top level | `scene.key.duplicate.title` | the same |
| `duplicate-title-escaped` | `title` and `\u0074itle` | `scene.key.duplicate.title` | the same |
| `duplicate-nested-at` | `at` twice in `items[0]` | `scene.key.duplicate.items.0.at` | the same |
| `equivalent-keys` | `é` as U+00E9, then `e` U+0301 (raw) | `scene.key.duplicate.e_` | the same |
| `equivalent-keys-nested` | the same, escaped, in `items[0]` | `scene.key.duplicate.items.0.e_` | the same |
| `kelvin-key` | `K`, then `\u212a` | `scene.key.duplicate._` | the same |
| `kelvin-key-alone` | `\u212a` only | `scene.unknown.?` | the same |
| `greek-question-mark-key` | `;`, then `\u037e` | `scene.key.duplicate._` | the same |
| `varia-key` | `` ` ``, then `\u1fef` | `scene.key.duplicate._` | the same |
| `key-feff-duplicate-title` | `title`, then raw U+FEFF before `title` | `scene.key.duplicate.title` | the same |
| `key-feff-first-title` | `\ufefftitle`, then `title` | `scene.key.duplicate.title` | the same |
| `key-feff-nested-at` | `at`, then `\ufeffat`, in `items[0]` | `scene.key.duplicate.items.0.at` | the same |
| `key-feff-equivalent` | raw U+FEFF before `é`, then `e` U+0301 | `scene.key.duplicate.e_` | the same |
| `key-feff-twice` | `title`, then `\ufeff\ufefftitle` (one U+FEFF stays) | `scene.unknown.?` | the same |
| `key-feff-alone` | `\ufefftitle` instead of `title`, no repeat | accepted | `scene.unknown.?` (`expectedDifference`) |

The value and scene fixtures in `fixtures/semantics/json-decode/` follow: `key-leading-feff` is now
`scene.key.duplicate.title` and `equivalent-keys-after-feff` is `scene.key.duplicate.e_` on both sides, with no
`expectedDifference`.

**Known keys.** Only `K`, `;` and `` ` `` have non-ASCII canonical equivalents (U+212A, U+037E, U+1FEF). No scene,
lesson, patch or explainer key and no built-in template parameter contains one of them, so a canonically equivalent
spelling can never turn an unknown key into a known one there. The one known key in the package that contains `K` is
`topK`, in the separate `MartyGraphicsMLKit` module (ml-explainer `nextTokenProbabilities`), which still decodes with
`JSONSerialization`. There, `"top\u212A"` reads as `topK` in Swift (Swift `String` equality and `Set` membership are
canonical; checked with Swift 6.4.3 on Linux), while `docs/schemas/ml-explainer.schema.json` would refuse it. Found,
not changed: it is not a scene, lesson, patch or explainer key.

**Unicode versions.** Swift compares keys with its own normalization data and Python with `unicodedata` (NFC). For
assigned characters canonical equivalence is stable across Unicode versions, so the two agree on every fixture; a
character assigned in a later Unicode version than one side knows could still compare differently.

**Evidence.** Before the change, five of the fixtures disagreed between the two sides. The change resolved the four
U+FEFF repeats below; `key-feff-alone` remains a recorded expected difference:

| Fixture | Native before | Python before | Both after |
| --- | --- | --- | --- |
| `key-feff-duplicate-title` | accepted (first `title` kept) | `scene.unknown.?` | `scene.key.duplicate.title` |
| `key-feff-first-title` | accepted (first `title` kept) | `scene.unknown.?` | `scene.key.duplicate.title` |
| `key-feff-nested-at` | accepted (first `at` kept) | `item.body.unknown.?` | `scene.key.duplicate.items.0.at` |
| `key-feff-equivalent` | `scene.unknown.?` | `scene.unknown.?,?` | `scene.key.duplicate.e_` |

- Mac mini (macOS 27.2.1, Apple Swift 6.4.2), 2026-12-02, 12:11–12:14 ET, gated (`mini-mem.sh` GREEN before every
  step, heavy-job gate, never 08:30–09:15 ET), a fresh APFS clone at `ac77b13`: build 87.1 s, 0 errors, 0 type-check
  warnings at 200 ms; `JSONDecodeTests` 9 of 9 (with `testSceneCorpusMatchesFoundation`, which runs the new fixtures
  through the old `JSONSerialization` scene path too); `SceneParseParityTests`, `RepeatedKeyTests`,
  `ParserRegressionTests`, `StreamRegressionTests`, `DeepJSONGuardTests`, `EngineBoundsTests`, `TextClassTests`: 68
  tests, 0 failures. Then the same tree with `MGModel.swift` from before the change (incremental build):
  `SceneParseParityTests` failed on exactly the four fixtures above, with the native reasons in the table. Memory
  GREEN throughout (lowest free 51 %, pressure level 1, largest test tree 889 MiB during the build). Logs copied back
  (tarball sha256 `137c875c…f41e`); clone and bundle deleted, no process or gate lock left.
- Python: `tools/validate_local.py --base 90b97df --head ac77b13` in a clean WSL clone with no `GIT_*` variables,
  `GIT_EDITOR` and `HERMES_GIT_BASH_PATH` unset: 315 tool tests OK, DCO, `--check-files`, Gitleaks 8.24.2 (no leaks).
- Linux (StarkPC WSL2, Swift 6.4.3) at `ac77b13`: standalone check, 273 fixtures, 1,000,000 inputs (2,000,000
  decodes), OK. The scan is not part of that check (the package does not build on Linux).

## Linux

The package does not build on Linux. The standalone check needs only the two decoder files:

```sh
swiftc -O Sources/MartyGraphics/MGJSONDecode.swift Sources/MartyGraphics/MGJSONDecimal.swift \
    tools/json-decode/check/main.swift -o json-decode-check
./json-decode-check . 1000000
```

On Linux it checks the fixtures and that the decoder is total and deterministic on the sweep. It does not compare with
swift-corelibs-foundation, whose `JSONSerialization` follows other rules (a character count with `-` and `.` for the
Decimal switch, an exponent range check, and it drops U+FEFF from inside strings too).

StarkPC (WSL2, Ubuntu 22.04.5, Swift 6.4.3), 2026-12-02, at `44f979a`: 272 fixtures, 1,000,000 inputs (2,000,000
decodes, 959,427 accepted), 0 failures, 11 s; no type-check warning at 200 ms.

## Other Apple OS versions

Not measured. The old path's rules come from Foundation code that Apple ships with the OS (the `Decimal` parser
changed in swift-foundation after 6.1). On another macOS or iOS version `JSONSerialization` may differ; the decoder does
not, so results are now the same on every system. `testFixturesMatchFoundation` and `testSeededSweepMatchesFoundation`
fail on a system whose `JSONSerialization` differs; that difference must then be reviewed and recorded here, as for
seam 3.

## Rollback

Revert the step-2 commit. Nothing else depends on it:

- `MGJSONDecode`, `MGJSONDecimal` and `MGJSON.decode` are internal. No public API, wire format, limit or reason code
  changed.
- Each call site changes one expression. Going back to `JSONSerialization` and `MGJSON(any:)` changes them back.
- The fixtures, the Python model and test, and the standalone check can stay.

## Mac mini evidence

All runs were on the Mac mini (macOS 27.2.1, build 26B131, Apple Swift 6.4.2) on 2026-12-02, 09:19–10:47 ET. They
used a scratch APFS clone, a `mini-mem.sh` GREEN check before every heavy step, and the heavy-job gate. Nothing was
installed; no xcodebuild and no simulator. Tests ran with `--no-parallel`.

| Run | Source | Result |
| --- | --- | --- |
| Probes 1–5 | `JSONSerialization` and the `MGJSON(any:)` rule, `swiftc -O` | 3,435 inputs, with and without fragments: the rules [above](#what-the-system-parser-does-on-macos-2721). |
| r1 build | `41a9758`, `swift build --build-tests --jobs 1`, type-check warnings at 200 ms | Complete (88.0 s), 0 errors, 0 type-check warnings, no warning in a new file. |
| r1 check | `tools/json-decode/check`, `swiftc -O`, 1,000,000 inputs | 272 fixtures; 264 of them in the domain, each = `JSONSerialization`. 1,834,762 decodes in the domain: **0 differences** (29 s). |
| r1 `JSONDecodeTests`, `MG_JSON_SWEEP=1000000` | `41a9758` | **Stopped by the memory guard** at pressure level 2 (test process 1,083 MiB, 37 % free): the old path's autoreleased objects stayed alive for the whole test method. The run stopped there, fail closed. |
| r2 build | `998f60e` (an `autoreleasepool` per input), incremental | Complete (4.6 s), 0 errors, 0 type-check warnings. |
| r2 check | the same check | The same result: 0 differences in 1,834,762 decodes. |
| r2 targeted | `JSONDecodeTests` with `MG_JSON_SWEEP=1000000`, then 27 classes that reach the switched code (parser, parity and text fixtures, deep-JSON guards, protocol and round-trip fixtures, streams, lessons, programmatic video, explainers, Solid documents, components and annotations), 6 shards | 293 tests; 1 failure, `testSceneFixtures`: a fixture error (below). The sweep: **1,000,000 inputs, 1,834,762 decodes compared, 0 mismatches; 226,909 scene parses through both scene paths, 0 mismatches** (59 s, 167 MiB). |
| r2 full suite | 47 shards (145 classes), default sweep (20,000) | **1,366 run (= `--list-tests`), 1,361 passed, 1 failure (the same fixture), 4 skipped.** |
| r3 `JSONDecodeTests` | `44f979a` (the fixture fix; no Swift source changed, `--skip-build`) | 9 tests, 0 failures. |
| r4 build | the equivalent-keys fixtures (test and check changes; no `Sources` change), a fresh clone | Complete (88.2 s), 0 errors, 0 type-check warnings. |
| r4 check | the same check | 273 fixtures; 265 in the domain, each = `JSONSerialization` or its recorded `foundation` value; 1,834,762 decodes, **0 differences**. |
| r4 targeted | `JSONDecodeTests`; `SceneParseParityTests`, `TextClassTests`, `DeepJSONGuardTests`, `EngineBoundsTests`, `ParserRegressionTests`, `StreamRegressionTests` | 9 of 9; 52 tests, 0 failures. The old path gave the recorded `foundation` value for `equivalent-keys-after-feff`. |

The fixture error: the scene `exponent-five-characters` used `4e+000`, which has four characters after the `e`, so
Swift reads it, as Python does. Commit `44f979a` uses `4e+0000` (five characters: Swift `json`) and adds a Python test
that checks every fixture scene against the decoder model; that test fails on the old fixture.

The 4 skips are not related to this change: a host accessibility check (`BoardTransitionHostTests`) and three writers
that need an environment variable (`GraphKindTests.testRenderReviewStills`,
`NativeWebParityFrameTests.testWriteNativeParityFrames`, `ChipRasterDeterminismTests.testChipRasterHashes`).

Memory: GREEN at every sample after the r1 stop (lowest free 37 %, swap 1,103 MB, pressure level 1, largest process
tree 615.5 MiB). Logs: 139 files copied back and checked with `sha256sum -c` (tarball sha256 `ffb4afd6…6ebf`). Cleanup:
no coordinator, runner or test process and no gate ticket or lock left; the repository clone (1.0 GB), the bundles and
the binaries were deleted; 2.4 MB of logs stay in the scratch directory.

Not run: iOS (no simulator was used), older macOS versions, and the XCTest cases on Linux.

## STATUS

As of 2026-12-02, 10:47 ET: **done and verified.**

- **Done:** the decoder and the `Decimal` model; 18 call sites switched; fixtures (273 cases, 8 scenes) and the Python
  model; `JSONDecodeTests`; the standalone check; the Python test; this page; map, CHANGELOG and FILES.json.
- **Verified:** the decoder and the Python model agree with every result of the five mini probes (3,435 inputs, 6,870
  decodes) except the 30 recorded ones (20 canonically equivalent keys, 6 nesting over 64, 4 UTF-16 with BOM). On the
  mini: 0 differences from the old path in 1,834,762 seeded decodes (XCTest and standalone check) and 226,909 scene
  parses. The sequence on the mini: the full suite (r2, `998f60e`) ran 1,366 tests: 1,361 passed, 4 skipped, 1 failed,
  `JSONDecodeTests.testSceneFixtures`, on a fixture error; the fixture was corrected in `44f979a` (no Swift change);
  `JSONDecodeTests` then passed 9 of 9 (r3). The full suite was not run again after the correction. After the
  equivalent-keys fixtures were added, a gated targeted run (r4) built the tree, ran the standalone check (273
  fixtures, 265 against `JSONSerialization`; 1,834,762 seeded decodes, 0 differences), `JSONDecodeTests` (9 of 9) and
  six parser and stream classes (52 tests, 0 failures). Linux standalone check and Python tests pass.
- **Decided:** recorded difference 1 keeps the first key in document order (2026-12-02).
- **Open:** the items under [Found, not changed](#found-not-changed). Repeated keys with a leading U+FEFF were
  closed on 2026-12-02: both sides now refuse them ([repeated keys](#repeated-keys-swift-and-the-python-checker)).

# Portability step 2: text classification

[Proposal](PORTABILITY-PROPOSAL.md) · [Portability map](PORTABILITY-MAP.md#suggested-seams) · [Fixtures](fixtures/semantics/text/cases.json) · [Snapshot](fixtures/semantics/text/apple-character-sets.json) · [Generator](../tools/text_classes.py)

Status: **one seam, implemented and tested on macOS 27.2.1.** This is seam 3 of the [portability map](PORTABILITY-MAP.md#suggested-seams).
The scene parser and the Solid text rule no longer ask Foundation `CharacterSet` which class a Unicode scalar is
in. They use fixed, versioned code-point tables. No file moved, no public API changed, and no reason code or check
order changed. No Windows, Linux or browser support is claimed.

## What changes

`MGTextClass` (`Sources/MartyGraphics/MGTextClass.swift`) holds five tables. Each one mirrors one `CharacterSet`
class:

| Table | Mirrors | Scalars | Ranges |
| --- | --- | ---: | ---: |
| `MGTextClass.control` | `CharacterSet.controlCharacters` | 235 | 23 |
| `MGTextClass.whitespaceOrNewline` | `CharacterSet.whitespacesAndNewlines` | 26 | 10 |
| `MGTextClass.newline` | `CharacterSet.newlines` | 7 | 3 |
| `MGTextClass.letter` | `CharacterSet.letters` | 141,988 | 750 |
| `MGTextClass.alphanumeric` | `CharacterSet.alphanumerics` | 143,912 | 824 |

`newlines` is a fifth class. The parser trims `code` text with it, so the parser would still use `CharacterSet`
without it.

`MGTextClass.trimming(_:_:)` removes leading and trailing scalars of one table, as `trimmingCharacters(in:)` does.
Both files use the Swift standard library only (no `import`). The portability map therefore lists them as `other`, a
stricter group than Foundation-only.

Plain text still refuses U+2028 and U+2029 (`reject-line-separator`) as an explicit extra check next to
`MGTextClass.control`. `controlCharacters` does not hold them. The tables do not change this rule.

## Unicode data: the chosen version and its source

The tables are a **snapshot of Apple `CharacterSet` membership**. They are not taken from a Unicode Character
Database (UCD) release. The goal of this step is the same accept and refuse result as today, so the tables keep
Apple's choices.

- **Source.** `tools/text-classes/DumpAppleCharacterSets.swift` walks U+0000…U+10FFFF (it skips the surrogates) and
  writes each class as ranges. It ran on the Mac mini on 2026-12-02: macOS 27.2.1 (build 26B131), Apple Swift 6.4.2.
  `python3 tools/text_classes.py --import` turned its output (sha256 `23c397c6…c574`) into the committed
  snapshot. The snapshot names this version `apple-macos-27.2.1-26B131` (`MGTextClass.version`).
- **Unicode version.** The dump also compared each class with the general-category rule in Apple's documentation.
  It used the Swift standard library's Unicode 17.0 data:
  - `controlCharacters` is exactly Cc + Cf of Unicode 17.0. Its newest member is from Unicode 15.0.
  - `whitespacesAndNewlines` is Zs, Zl, Zp, U+0009…U+000D and U+0085, **plus U+200B** ZERO WIDTH SPACE. U+200B is Cf,
    so it is also in `controlCharacters`.
  - `newlines` is U+000A…U+000D, U+0085, U+2028 and U+2029.
  - `letters` (L, M) and `alphanumerics` (L, M, N) have members up to Unicode 17.0. They **do not hold 6,227 Lo
    scalars**: the Tangut ideographs and components (U+17000…U+187FF, U+18D00…U+18D1E; Unicode 9.0 to 17.0) and
    Todhri (U+105C0…U+105F3, Unicode 16.0).
- **Effect of the Apple choices.** The parser uses `letters` and `alphanumerics` only behind `isASCII`, so the
  missing Lo scalars cannot change a result. U+200B refuses a title either way: as blank after trimming, or as Cf.
  The two refusals give the same reason in `MGParser.text`. In the Solid text rule, a text that is only U+200B
  and whitespace is refused as blank, with a limit detail. That is the behaviour before this change too.

A later change can move the tables to a UCD release. It needs its own review and a list of the scalars that change
class.

## Consumers

### Switched to the tables

| Call site (after this change) | Symbol | Was |
| --- | --- | --- |
| `MGParser.swift:1040` | `MGParser.reasonKeys(_:)` | `CharacterSet.alphanumerics`, behind `isASCII` |
| `MGParser.swift:1051`–`1052` | `MGParser.identifier(_:_:)` | `CharacterSet.letters` (first scalar), `alphanumerics`, behind `isASCII` |
| `MGParser.swift:1086` | `MGParser.text(…)` | `trimmingCharacters(in: code ? .newlines : .whitespacesAndNewlines)` |
| `MGParser.swift:1094` | `MGParser.text(…)` | `CharacterSet.controlCharacters`, then U+2028 and U+2029 |
| `MGParser.swift:1142` | `MGParser.fill(…)`, explainer placeholder names | `CharacterSet.alphanumerics`, behind `isASCII` |
| `MGParser.swift:1146` | `MGParser.fill(…)`, scene placeholder names | `CharacterSet.alphanumerics`, behind `isASCII` |
| `Solid/MGSolidParser.swift:1709` | `MGSolidParser.text(…)` | `trimmingCharacters(in: .whitespacesAndNewlines)` |
| `Solid/MGSolidParser.swift:1722` | `MGSolidParser.isRefusedScalar(_:)` | `CharacterSet.controlCharacters` |

The Solid text rule is included because the semantic fixtures README states that `MGParser.text`, Solid text and
the Python checker refuse the same set. If only one of them used the tables, that statement could become false on a
host with different Unicode data.

### Code that reaches the switched functions

These callers get the table behaviour with no change of their own:

- `MGParser.text`: about 30 fields in `MGParser.swift` (title, alt, `step.say`, labels, axis labels, cells, `text.text`,
  `node.text`, bar and pointer labels, units), plus `MGLesson.swift:466`, `MGLessonSession.swift:461` and `:502`, and
  `MGLessonSnapshot.swift:134`.
- `MGParser.identifier`: every item, step and edit id in `MGParser.swift`, plus `MGExplainer.swift:303`,
  `MGExplainerState.swift:782`, `MGLesson.swift:456`, `MGLessonSnapshot.swift:83`, `MGReadout.swift:272`,
  `Solid/MGSolidAnnotations.swift:348`, `Solid/MGSolidComponents.swift` (188, 198, 224, 247, 268, 653, 668) and
  `Solid/MGSolidParser.swift:1234` and `:1259`.
- `MGParser.fill`: `MGLessonSession.swift:731` and `MGTemplates.swift:308` and `:310`.
- `MGParser.reasonKeys`: `MGPatch.swift:58`.
- `MGSolidParser.text`: five fields in `Solid/MGSolidParser.swift`, plus `Explainer/MGExplainer.swift:280` and `:309`,
  `Explainer/MGExplainerSession.swift:699`, `Explainer/MGExplainerState.swift:926`,
  `Solid/MGSolidAnnotations.swift:363`, `:387` and `:489`, and `Solid/MGSolidComponents.swift:189`, `:190`, `:214`
  and `:259`.

### Not switched in this step

These still use `CharacterSet` or `trimmingCharacters`. Each one is a later, separate change.

| Call site | Use | Why it waits |
| --- | --- | --- |
| `MGTemplates.swift:125`–`126`, `:197`–`198` | `lowercaseLetters`, `decimalDigits`, behind `isASCII` | Other classes; the map lists them under `MGTemplates`. |
| `MGLesson.swift:99`, `:108`, `:190` | `alphanumerics` behind `isASCII` (reason segments, check names) | Lesson engine, not the scene parser. |
| `MGLesson.swift:346`, `:347`, `:355` | `letters` and `decimalDigits` **without** an ASCII gate (unit-word check) | Here the Apple `letters` gaps matter; needs its own fixtures. |
| `Explainer/MGExplainerHonesty.swift:28` | `alphanumerics` behind `isASCII` | Explainer layer. |
| `Solid/MGSolidFacts.swift:159`, `Solid/MGSolidParser.swift:196`, `:1679` | `alphanumerics` behind `isASCII` (names, reason sanitising) | Solid names, not text. |
| `MGProgrammaticVideo.swift:153`–`154` | `controlCharacters` plus bidi marks; trimming | Seam 5 (programmatic video split). |
| `MartyGraphicsMLKit/MGMLKit.swift:319`, `:321` | `controlCharacters` plus `newlines`; trimming | ML kit. |
| `MGExplainer.swift:310`, `MGExplainerLayout.swift:35`, `MGExplainerSession.swift:702`, `MGModel.swift:99`, `MGBoardExport.swift:55`, `:177`, `MGScopeChipFit.swift:57`, `Solid/MGSolidAnnotations.swift:664`, `Solid/MGSolidPlate.swift:286` | trimming for display, layout or a limit detail | Rendering and layout, or a value already checked by a switched rule. |

`python3 -m unittest tools.tests.test_text_classes` fails if `MGParser.swift` or the Solid text rule uses
`CharacterSet` or `trimmingCharacters` again.

## Fail-closed behaviour

- **Reasons and order.** Every switched check keeps its reason code and its place in the order of checks. The
  shared scene fixtures pin the reasons.
- **Malformed table.** A table whose text does not parse (bad hex, a range out of order, overlapping or adjacent
  ranges, a value past U+10FFFF, a range that touches the surrogates U+D800…U+DFFF, or no ranges) is never used as written. A refusal class holds every scalar:
  `control`, `whitespaceOrNewline` and `newline`. Then all plain text is refused, as control or as blank. An allow
  class holds no scalar: `letter` and `alphanumeric`. Then every identifier and placeholder name is refused. Nothing
  fails open. `TextClassTests.testMalformedTablesFailClosed` checks both directions.
- **Host Unicode data.** The host's Unicode data no longer changes what the parser accepts. If a later Apple OS
  changes a `CharacterSet` class, the parser keeps the snapshot's behaviour and
  `TextClassTests.testTablesEqualAppleCharacterSet` fails on that OS unless the difference is reviewed and listed in
  `apple-os-differences.json` ([Other Apple OS versions](#other-apple-os-versions)).

## Tests and fixtures

| Test | Runs where | Checks |
| --- | --- | --- |
| `TextClassTests.testTablesEqualAppleCharacterSet` | Apple only (`#if canImport(Darwin)`) | Every scalar U+0000…U+10FFFF (1,112,064 scalars, no surrogates), all five classes: table = `CharacterSet` on macOS 27.2; elsewhere, only the differences listed for that system. |
| `TextClassTests.testTrimmingMatchesFoundation` | Apple only | `MGTextClass.trimming` = `trimmingCharacters(in:)` for edge strings and every class fixture scalar. |
| `tools/text-classes/snapshot-check/main.swift` | any Swift host, **ran on Linux** | Compiles only `MGTextClass.swift` and `MGTextClassTables.swift`: tables = snapshot, class fixtures, fail-closed tables, trimming. |
| `TextClassTests.testTablesMatchTheCommittedSnapshot` | any Swift host | Compiled tables = the snapshot's ranges and counts (the test parses the snapshot without `MGTextClass`). |
| `TextClassTests.testSharedClassFixtures`, `testSharedSceneFixtures`, `testMalformedTablesFailClosed`, `testTrimming` | any Swift host | Shared fixtures through the tables and `MGParser.scene(data:)`; fail-closed tables; trimming. |
| `tools/tests/test_text_classes.py` | Python | Generated Swift is current; snapshot shape; class fixtures against the snapshot; scene fixtures in `tools/scene_v1_check.py`; the Python rule against the tables for every scalar; no `CharacterSet` in the switched code. |

"Any Swift host" means the test uses no Apple API. The XCTest cases have run only on macOS, because the package
does not build on Linux today. The standalone snapshot check needs only the two table files. It ran on Linux
(Swift 6.4.3, Ubuntu on WSL2, 2026-12-02): 5 tables, 78 class fixtures, the 24,735 scalars of the macOS 26.7 allowlist,
0 failures.

The fixtures are in [`fixtures/semantics/text/cases.json`](fixtures/semantics/text/cases.json). They use the
manifest format of the [scene parse fixtures](fixtures/scene-parse-parity/expectations.json): `reason` is the
Python checker's result, and an `expectedDifference` would record a different Swift result with a reason.

- 78 class fixtures: the first and last scalar of each class run, the scalar just outside it, U+2028 and U+2029,
  U+200B, combining marks (Mn, Mc, Me), number classes (Nd, Nl, No), non-BMP letters and controls (U+10000,
  U+1D400, U+110BD, U+E0001…U+E007F), the Apple `letters` gaps (U+17000, U+105C0), U+10FFFF, and the macOS 26.7
  difference (VS17 U+E0100, VS18 U+E0101, VS144 U+E017F, unassigned U+E0201).
- 61 scene fixtures: control and format characters in a title, blank titles, trimming, combining marks, non-BMP
  text, an emoji ZWJ sequence (refused: U+200D is Cf), line feeds in narration and code, U+2028 and U+0085 in
  narration, all-whitespace code, identifiers, placeholder names and unknown-key reason names. Four scenes cover
  the macOS 26.7 difference: U+845B U+E0101 (an ideographic variation sequence), U+E0100 alone, U+E0080 and U+E0201.
  All four are accepted, by the tables and by the Python checker.

The [semantic fixture runner](../tools/semantic_fixtures.py) skips the `text/` folder, which has its own tests.

## Python checker

`tools/scene_v1_check.py` was not changed. It refuses Cc, Cf, Zl and Zp with `unicodedata` and treats a text as
blank with `str.strip()`. Its result depends on the Unicode data of the Python that runs it:

| Python (Unicode data) | Refusal set vs `control` + U+2028 + U+2029 | Blank test vs `whitespaceOrNewline` | 61 scene fixtures |
| --- | --- | --- | --- |
| 3.13.14 (15.1), Windows | 0 differences | 0 differences | all agree |
| 3.10.12 (13.0), Ubuntu on WSL2 | 9 differences | 0 differences | all agree |

The blank test compares only scalars that neither side refuses. The 9 differences on Unicode 13.0 are Cf scalars
that this older data does not assign: U+0890 and U+0891 (Cf from Unicode 14.0) and U+13439…U+1343F (Cf from Unicode
15.0). Python 3.10 accepts them in plain text; Swift refuses them. This is version drift in Python's `unicodedata`,
not a checker bug, so the checker is unchanged. Python 3.12 and later (Unicode 15.0 and later) has none of these
differences. `test_python_text_rules_agree_with_the_tables` lists each difference with the Unicode version that removes
it, and fails on any other difference. No scene fixture uses these scalars, because the expected Python reason would
then depend on the Python version. No fixture needs an `expectedDifference`.

## Other Apple OS versions

Apple's `CharacterSet` is **not** the same on every OS version. The tables pin the macOS 27.2.1 classes, so the
parser now gives the same result on every system. On a system whose `CharacterSet` differs, that is a behaviour
change for the scalars that differ.

`TextClassTests.testTablesEqualAppleCharacterSet` checks this:

- **The snapshot's system** (macOS with the same major and minor version as `MGTextClass.version`, now macOS 27.2):
  every class must equal `CharacterSet` exactly. The rule uses major.minor because Apple ships Unicode data changes
  in major and minor releases. A patch release that changed a class would still fail here and be reviewed.
- **Any other system:** every difference must be in that system's entry in
  [`apple-os-differences.json`](fixtures/semantics/text/apple-os-differences.json). An unknown system has no entry,
  so any difference fails. The test prints the full difference as ranges in the file's format.

### Observed: macOS 26.7.2

Hosted CI ran on macOS 26.7.2 (25G332): runner image `macos-26-arm64` 20261123.0526.1, Xcode 26.6, Swift 6.3.3 (run
46827012356). Four classes are equal. `controlCharacters` holds **24,735 more scalars** than the table, and the table
holds none that it lacks:

| Scalars | What they are | Count | Category |
| --- | --- | ---: | --- |
| U+E0101, U+E0120…U+E017F | Variation selectors VS18 and VS49…VS144 (Variation Selectors Supplement) | 97 | Mn |
| U+Ex01 and U+Ex20…U+Ex7F, for each block x = 02…FF of plane 14 | Unassigned | 24,638 | Cn |

The pattern repeats the tag page (U+E0001, U+E0020…U+E007F) in every later 256-code-point block of plane 14. None
of these scalars is Cc or Cf. It looks like a defect in that system's set, not a Unicode rule: on macOS 26.7.2,
VS17 (U+E0100) is not a control character but VS18 (U+E0101) is. macOS 27.2.1 does not hold any of them.

**Parse results change on macOS 26.7.2.** Before this change, plain text holding one of these scalars was refused
there (as a control character, with the field's reason). It is now accepted, as it already was on macOS 27.2.1:

- The 24,638 unassigned scalars do not occur in authored text.
- The 97 variation selectors can. They follow a CJK ideograph in an ideographic variation sequence, for example in
  Japanese personal and place names. A title such as U+845B U+E0101 was refused on macOS 26.7.2 and is accepted
  now. It was accepted on macOS 27.2.1 before and after.
- The variation selectors are invisible and can carry hidden data. Plain text already accepted U+FE00…U+FE0F and
  U+E0100 on every system, and all 240 supplement selectors on macOS 27.2.1, so this change does not add that
  risk. It does make it uniform.

**Decision (FD, 2026-12-02): allow.** The tables keep the macOS 27.2.1 result and accept these scalars on every
system. Reasons: the macOS 26.7 set is an Apple defect, not a Unicode rule (VS17 is not a control character but
VS18 is), variation selectors are Mn, and unassigned code points are Cn; Unicode classes none of them as a control.
The other choice, refusing them in the tables, would change results on macOS 27.2.1.

The allowlist entry `macOS 26.7` in
[`apple-os-differences.json`](fixtures/semantics/text/apple-os-differences.json) lists 510 ranges, all `appleOnly`
in `controlCharacters` (`tableOnly` is empty):

- U+E0101 and U+E0120…U+E017F (block E01: variation selectors);
- U+Ex01 and U+Ex20…U+Ex7F for each block x = E02 … EFF (unassigned).

Three checks pin it, so a regenerated table or a changed list cannot pass silently:

- `tools/tests/test_text_classes.py` checks that the entry is exactly this pattern (24,735 scalars: 97 Mn, the rest
  Cn), that no allowlisted scalar is Cc, Cf, Zl or Zp, and that the snapshot's `controlCharacters` holds none of them.
- The Linux snapshot check (`tools/text-classes/snapshot-check`) checks the same pattern against the compiled
  `MGTextClass.control`.
- `TextClassTests.testTablesEqualAppleCharacterSet` on macOS 26.7 fails on any difference outside the entry.

The four scene fixtures above are accepted by both the tables and the Python checker
(`tools/scene_v1_check.py`, unchanged) on Python 3.13 and on Python 3.10.

### Not measured

No iOS run and no macOS 14 or 15 run was made. Those systems can differ in other ways. Each needs its own entry
after a run.

## Rollback

Revert the step-2 commit. Nothing else depends on it:

- `MGTextClass` is internal. No public API, wire format, limit or reason code changed.
- The call sites change one expression each. Going back to `CharacterSet` changes them back.
- The snapshot, the fixtures and the Python test can stay. They do not depend on the Swift change.

## Regenerating the tables

```sh
# On the Apple platform to pin (a scratch directory; nothing is installed):
swiftc -O tools/text-classes/DumpAppleCharacterSets.swift -o dump && ./dump > dump.json
# Anywhere with Python 3:
python3 tools/text_classes.py --import dump.json   # writes the snapshot and MGTextClassTables.swift
python3 tools/text_classes.py --check              # exit 1 when either is stale
```

A new snapshot changes parser behaviour wherever a class changed. Review the dump's `probe` section and the scene
fixtures before you commit one.

## Mac mini evidence

All runs were on the Mac mini (macOS 27.2.1, build 26B131, Apple Swift 6.4.2) on 2026-12-02. They used a scratch APFS
clone and went through the mini memory check (`mini-mem.sh`) and the heavy-job gate. Nothing was installed. Memory
stayed GREEN at every sample (lowest free: 43 %, peak swap 1,103 MB, pressure level 1).

| Run | Source | Result |
| --- | --- | --- |
| Dump | `DumpAppleCharacterSets.swift`, `swiftc -O` | The snapshot in this commit (dump sha256 `23c397c6…c574`). |
| Build | `swift build --build-tests --jobs 1`, type-check warnings at 200 ms | Build complete (86.2 s), 0 errors, 0 type-check warnings. The only other warnings are 14 deprecation warnings that already existed. |
| Targeted tests | `TextClassTests` and 16 parser, validator, Solid text, stream and patch classes, 5 shards, `--no-parallel` | 114 tests, 0 failures. |
| Table equality | `TextClassTests.testTablesEqualAppleCharacterSet` | All 5 classes: 1,112,064 scalars each, **0 mismatches**. |
| Full suite | 44 shards (142 classes), `--no-parallel`, commit with the same Swift sources | **1,350 executed, 0 failures, 3 skipped.** `--list-tests` lists 1,350. |

The 3 skips are not related to this change: a host accessibility check (`BoardTransitionHostTests`), and two
still writers that need an environment variable (`GraphKindTests.testRenderReviewStills`,
`NativeWebParityFrameTests.testWriteNativeParityFrames`).

After the surrogate fix (ranges that touch U+D800…U+DFFF are refused) and the merge of `origin/main` at 8a167fc,
one more gated run built the merge commit: 86.6 s, 0 errors, 0 type-check warnings. The same 17 classes ran: 114
tests, 0 failures, 0 table mismatches. The full suite was not run again.

**Size.** A release object (`swiftc -O -wmo`) of the two table files plus a one-line public user is 32,954 bytes of
sections (14,508 code, 16,383 table text); a stub baseline is 162. The tables add about 32.8 KB to a release build.

Not run: iOS (no simulator was used), older macOS versions, and the XCTest cases on Linux.

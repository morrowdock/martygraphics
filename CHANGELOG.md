# Changelog

## [Unreleased]

### Changed
- Docs: the README and FAQ give 22 item kinds, and Concepts lists `func`, `field` and `curve`, the `alt` and `sliders`
  keys and who fills placeholders. The README adds a diagram of the document pipeline and cites a current hosted test
  run. The portability pages name the four step 2 seams that are in place. `tools/tests/test_doc_facts.py` compares the
  kind lists, required keys and scene keys with the source and the schema, and fails on a link to a heading that does
  not exist. The README also says that the `check --strict` checks are sampled and that streaming previews are
  provisional, and the web renderer page installs Chromium before it renders PNGs.
- Repeated scene keys: the repeated-key scans of `MGParser` (`MGKeyScanner`) and `tools/scene_v1_check.py` now drop
  one U+FEFF at the start of a key before they compare it, as the JSON decoder does. A key that repeats another only
  once its U+FEFF is dropped (for example `title` and U+FEFF `title`) was accepted by Swift, which kept the first
  value, and refused by Python as an unknown key; both now refuse it with `scene.key.duplicate.<path>`, so neither
  picks a value. No other input changes reason. 14 new scene parse fixtures pin exact, escaped, canonically
  equivalent (U+00E9 and `e` U+0301; U+212A, U+037E and U+1FEF against `K`, `;` and `` ` ``) and U+FEFF repeats on
  both sides. See `docs/PORTABILITY-STEP2-JSON.md`.
- Portability step 2 (canonical encode): `MGJSON.canonicalData` and `canonicalByteCount` come from `MGJSONEncode`,
  written with the Swift standard library only, instead of `JSONSerialization`.
  - **Guarantee (byte identity in the domain).** The bytes are the same as before, on macOS 27.2.1, for every value in
    which each object's keys are all ASCII, at most 64 UTF-16 units long, without a run of more than 19 digits, and no
    two keys of the same object first differ in the zero padding of a number (`x1` and `x01`; `wheel01` and `wheel02`
    are fine). The size (`canonicalByteCount`) is the same for every value, so no byte limit changes.
  - **Behaviour change (keys outside that domain).** Member order is now deterministic (a total order: ICU root
    primary weights with numbers by value, then case, then code points) and may differ from earlier releases: for
    example non-ASCII keys (Foundation sorted `é` with `e`; now after the ASCII letters), keys longer than 64 units,
    20-digit runs and zero-padding ties (`a1` and `a01`: now `a01` first). Foundation's comparator is not transitive
    there (`0A` < `00a` < `0a` DEL < `0A`), and its output order changed between processes. Hosts that store a digest
    of `canonicalData` see a new digest for such values (marty render manifests; marty keys them by its pinned engine
    revision, which changes with the re-pin).
  - Probes on macOS 27.2.1 showed what `JSONSerialization` writes, and `MGJSONEncode` copies it: numbers as C `%.17g`
    (`0.1` is `0.10000000000000001`), only `"`, `\` and controls escaped (`/`, DEL, U+2028 raw). New fixtures in
    `docs/fixtures/semantics/json-encode/` (108 values) are written by `tools/json_encode.py`; `JSONEncodeTests` and
    `tools/json-encode/check` compare the encoder with `JSONSerialization` on them and on a seeded sweep. See
    `docs/PORTABILITY-STEP2-ENCODE.md`.
- Portability step 2 (JSON decode): every JSON `Data` entry point (scenes, patches, stream previews, lessons and their
  statements, explainers, explainer snapshots, Solid documents, patches and components) decodes with `MGJSONDecode`,
  written with the Swift standard library only, instead of `JSONSerialization` followed by `MGJSON(any:)`. The checks
  before it (byte bound, UTF-8, nesting pre-scan, repeated-key scan) and every reason code stay as they were. Probes on
  macOS 27.2.1 showed rules the decoder now copies: one trailing comma is allowed, a repeated key keeps its first value,
  one U+FEFF at the start of a string or key is dropped, an exponent written with more than four characters is refused,
  and a number with more than 17 digits becomes a Foundation `Decimal` (swift-foundation 6.1: truncated past 128 bits,
  with a `doubleValue` that is not correctly rounded), then the 2^53 rule. Keys that are canonically equivalent but
  spelled differently now keep the first value in document order (before: Foundation's hash order). New fixtures in
  `docs/fixtures/semantics/json-decode/` (273 inputs, 8 scenes) are written by `tools/json_decode.py`; `JSONDecodeTests`
  and `tools/json-decode/check` compare the decoder with `JSONSerialization` on them and on a seeded sweep. On macOS
  27.2.1: 0 differences in 1,834,762 seeded decodes and 226,909 scene parses; the full suite ran 1,366 tests (1,361
  passed, 4 skipped, 1 fixture error, then corrected and its class passed). See
  `docs/PORTABILITY-STEP2-JSON.md`.
- Faster type-checking in the Solid engine; no behaviour change. The hosted guard had reported five functions at
  204–229 ms: the anchor suggestion search (`suggestion`), the overlay view's `body` (`MGSolidOverlayView`), the part
  shape check (`MGSolidParser.shape`) and the `repair` lines of anchor issues and small units. Each is now split into
  short typed steps that run the same checks in the same order, with the same arithmetic, reason codes and drawing.
- Portability step 2 (number formatting): `MGPhysics.format(_:unit:)` and the programmatic video axis ticks
  (`MGVideoDrawing.tick`) take their text from `MGNumberFormat`, a formatter written with the Swift standard library
  only, instead of Foundation `String(format:)`. The text does not change: on macOS 27.2.1 the 82 fixtures and 1,000,000
  seeded doubles give 0 differences from the old code, and the full suite passes. Apple `String(format:)` has two number
  paths and the formatter copies both: without a locale it is printf (the exact binary value, rounded half to even);
  with `en_US_POSIX`, as the ticks use, CoreFoundation formats with ICU (the shortest decimal rounded half to even, the
  exponent form only below 1e-4 or above 10^precision, a capital `E`, `NaN` and `INF`). Apple printf `%g` keeps trailing
  zeros after an exact integer tie (`%.6g` of 1589505 is `1.58950e+06`), unlike C and glibc, so the formatter has no
  printf `%g`; no switched caller uses it. New shared fixtures in `docs/fixtures/semantics/number-format/` (82 doubles;
  ties, negative zero, ≥ 1e21, subnormals, NaN and infinity) are written by `tools/number_format.py`.
  `NumberFormatTests` compares the formatter with Foundation on them and on a seeded sweep, and
  `tools/number-format/check` does the same with only the formatter compiled, also on Linux. See
  `docs/PORTABILITY-STEP2-NUMBERS.md`.
- Faster type-checking; no behaviour change. The board card's `body` (`MGSceneHost`) is split into typed steps (stack,
  frame, lifecycle, change hooks, loop task) that apply the same modifiers in the same order. The hosted guard had
  reported it at 207–284 ms, close to the 300 ms failure limit.
- Portability step 2 (text classification): the scene parser and the Solid text rule classify Unicode scalars with
  fixed tables (`MGTextClass`) instead of Foundation `CharacterSet`. The tables are a snapshot of Apple
  `CharacterSet` on macOS 27.2.1 (`docs/fixtures/semantics/text/apple-character-sets.json`, generated by
  `tools/text_classes.py`). Accept and refuse results, reason codes and the order of checks do not change on that
  system: `TextClassTests` compares all five tables with `CharacterSet` for every scalar. A malformed table fails
  closed. New shared fixtures in `docs/fixtures/semantics/text/` (78 class cases, 61 scenes) agree with the Python
  checker on Python 3.12 and later. **Behaviour change on macOS 26.7:** there `CharacterSet.controlCharacters` also
  held 97 variation selectors (U+E0101, U+E0120–U+E017F) and 24,638 unassigned plane-14 scalars, so plain text with
  them was refused; it is now accepted, as on macOS 27.2. The reviewed list is
  `docs/fixtures/semantics/text/apple-os-differences.json`. See `docs/PORTABILITY-STEP2-TEXT.md`.
- **Visible default change (web prototype, Studio and Paper only):** the board draws the design v2 marks and text of
  the Swift board. Text is Bricolage Grotesque or DM Mono at the source size × 2 u (`boardFont`), and item text and
  code are `ink`. Nodes take `objectFill`; bodies take their hue at 25 % with a 4 u blue outline; nothing glows. A
  highlight shows through its target's focus treatment (`resolvedFocus`). Plots have no panel; the first series is
  blue; grid lines sit on the half-pixel grid in `line`; DM Mono ticks sit 16 u below the frame. The classic theme is
  unchanged. On the native↔web frame-parity harness (`tools/parity`, native frames from `d518a27`) all 8 cases now
  pass; all 8 failed before. The harness's Queue → Store relabel control now expects `fail` (424 u²; it was a 31 u²
  blind spot), and `calibration.json` is regenerated: the 60 Swift pairs are unchanged.
  `tools/tests/test_design_v2_parity.py` also pins `line` and `objectFill`.
- The Python scene checker accepts one leading UTF-8 BOM. The JSON decoder rejects a second BOM or a BOM between tokens and passes quoted U+FEFF to scene validation.
- **Visible default change:** design v2 follow-up. The focus exit follows the renderer: a highlight's target counts as
  the focus before the step's `focus`, and the old ring and its wash fade out over 6 frames (`leavingFocus`). A focused
  plot's point ring goes through the same motion. A focused vector is `heavy` in `highlightRing` over its 3 u casing,
  so it is ink in Paper. With Reduce Motion the bounded board's step dissolve is one 6-frame linear crossfade
  (`MGStepTransition.dissolveSeconds`), the clock of the focus crossfade. The board scope chip takes the plate's
  metrics (16 u side padding, 1.85 × `caption` tall). The ML scope chip sets the kind in Bricolage 600 `ink` and the
  detail in DM Mono `ink2`. Both chips fit their band by one rule (`MGScopeChipFit`, SPI `Experimental`): 16 u side
  padding when it fits, then 8 u, then the detail shortened with "…" and then left out, then the icon left out. The
  kind is never shortened, and the chip never passes its band or disappears. The board chip's 2 u outline stays
  inside the safe area too (the fill sits 1 u in from its sides and top, on whole pixels), and ML Reject draws its arrow and ✕ in `negative` red (`MGGlyph.statusRole`). Status
  glyphs centre on the word's cap-height midline. The export caption bar shows the step badge and one tick per step
  (no diamond), and its caption stays 40 px in every format (`MGFrameGrid.exportCaption`). The web prototype draws
  the focused plot ring and the old wash with the same motion, gives focused vectors the ring colour on a casing, and
  ports `statusRole`.
- Web prototype (opt-in Studio and Paper themes): the v2 focus now matches the Swift board. Non-structural marks dim,
  the focus gets an 8 u ring 10 u out over a stage casing with its wash under the mark, and the ring follows
  `focusMotion` with no pulse. The Paper ring is ink. Emphasis draws as an ink outline. `tools/tests/test_design_v2_parity.py`
  checks that `theme.ts` uses the Swift Studio and Paper tokens.
- **Visible default change:** the v2 focus follows the design's step choreography on bounded Studio and Paper boards
  (`MGFocusMotion` and `MGBezierEasing`, SPI `Experimental`). From the step change the old ring fades out and the other
  marks dim over 6 frames. From frame 37 the new ring draws on and its `highlightWash` fades in under the mark over
  9 frames. With Reduce Motion one 6-frame crossfade reaches the same settled state. The Paper ring stays ink.
  Exports draw the settled focus, now with its wash, and keep their timing. The web prototype ports the sequence
  (`focusMotionAt`), checked against the frame table `tools/web-renderer/parity/focus-motion.json`.
- **Visible default change:** design v2 glyphs are drawn shapes from one set (`MGGlyph`, SPI `Experimental`) at one
  stroke weight, never font characters. The 2D board scope chip shows its icon (half-filled circle, or a check in a
  circle for Solved) with the kind in Bricolage Grotesque and the detail in DM Mono `ink2`. The ML scope chip shows the
  same icon and the same two faces, and the agent board's Approve and Reject draw their ✓ and ✕. The plate still's chip is unchanged. The web
  prototype ports the set (`glyphShape`, `drawGlyph`), checked against `tools/web-renderer/parity/glyphs.json`.
- Design v2: `MGFrameGrid` (SPI `Experimental`) is the one source for the safe area, type table, scope chip and
  result chip metrics. The 2D board, its export, the ML boards and the 3D plate stills read it, and the web prototype
  ports it (`frameSafeArea`, `frameType`). Both sides are checked against `tools/web-renderer/parity/frame-grid.json`.
  No frame changes.
- **Visible default change:** Studio and Paper use 36–40 px labels at full size and scale labels down for small frames.
  Focus dims non-structural marks. Modern exports reserve a title band, and bounded boards stage step reveals.
  Modern ML decisions show ✓ or ✕ beside the outcome. The opt-in web Studio and Paper themes omit the dot grid.
  Use `.environment(\.mgTheme, .classic)` for the Classic board, `.transitionStyle(.spring)` for the original step timing,
  `theme: .classic` for Swift exports, `theme: .mlClassic` for ML, or `theme: "classic"` for web frames.
- Reduced the checkout size by moving showcase media and development eval runs to the pinned
  `8d1ab5e` snapshot linked from [docs/ARTIFACTS.md](docs/ARTIFACTS.md). Added a CI job that
  builds and runs a consumer against the GitHub SwiftPM package.
- **Visible export default change:** X presets use 1080 × 1080 and lesson presets use 1920 × 1080. Shorts use
  1080 × 1920. The 2D board export accepts explicit destination dimensions and frame counts per step, burns
  captions into Shorts by default, and writes a WebVTT file and a text alternative alongside the movie.
  Use `burnCaptions: false` or `--no-captions` to reclaim the caption space. Set `preset.width` and
  `preset.height` or pass `--size` to keep 1920×1080 for X or 1920×1200 for lessons.
  Fitted 16:10 stories get side bars in the default 16:9 lesson export.
- Design v2 phase 3: `MGSolidPlateLayout` and `MGSolidPlateStill` (SPI `Experimental`) compose 3D hero stills on a
  Studio plate with a title, scope chip, hero readout and part labels whose anchors (on the part, away from edges
  and contacts), occlusion, leader crossings and spacing, and stage occupancy are checked; `draw` refuses a failing
  composition. `marty-solid render`, its manifests and the Classic look are unchanged. The design
  review workflow adds gearbox stills in Studio, Paper and Classic.
- Enabled the hosted Swift type-check guard with reporting at 200 ms and failure at 300 ms after splitting the canvas renderer and Solid gear-mesh compiler into smaller functions.
- **Visible default change:** ML boards now default to Studio with shared fonts, scope chips and safe areas.
  Select Paper for a light canvas. For the original look, use `theme: .mlClassic`, `MGMLTheme.classic`
  or `--theme classic`. The existing `.mlBoard` alias still selects the original look. Patch and attention boards show tile
  gaps, ranked links and readouts without changing the checked images, weights or timing.

- **Visible default change:** Existing 2D boards now use Studio and bounded transitions. For the previous look
  and motion, apply `.environment(\.mgTheme, .classic)` and `.transitionStyle(.spring)`. Paper is available as a
  light palette. Studio and Paper use bundled OFL fonts, add automatic scope chips for BST and supplied-point
  plots, and replace glowing emphasis rings with ink outlines for selection and emphasis. The legacy
  `.yellow` role draws as ink in v2 so amber serves only as the focus signal. The Solid3D CLI explainer
  export keeps Classic styling for its 2D board pane in Phase 1.
- Refined v2 focus treatments, blue series styling and safe-area spacing in the design review stills.
- Added a hosted macOS workflow that exports 16 design review stills across Studio and Paper.

- **Breaking:** `func.empty` now uses the rule of `curve.empty`: at t = 0 some piece of the graph must draw a
  segment of nonzero length inside `xr` and `yr`. A graph whose only part in the window is a one-point piece with no
  other visible segment, or a graph that only touches the window at a single point, draws nothing and is now refused
  (`func.empty`); before, one sample inside the range was enough. The repair hint says so. `tools/mg_expr.py` and `tools/scene_v1_check.py`
  apply the same rule.
- Docs: the scene v1 schema notes and the Swift parity evidence link Swift sources by file and name the symbol
  (for example `MGParser.step(_:_:)`) instead of linking line numbers, which had drifted 26 to 28 lines.
  `validate_local.py --check-files` now refuses a relative `#L<digits>` link in `docs/`.
- Hardening: tighter work and size bounds. A step or `over` edit of a `func` or `field` item now counts toward the
  six graph checks per scene (`items.expr`), because an edit checks the whole item again; one graph can take five
  edits. `tools/mg_expr.py` and `tools/scene_v1_check.py` count step edits the same way.
- Hardening: lessons take at most 2 `animate` commands per beat (and per host `apply` batch) and 24 per stream,
  set-up commands included (`lesson.animate.count`; on restore `snapshot.pending` and `snapshot.stream`). The count
  takes an `animate` before it runs, so a refused one counts too, and a `keep` stream starts from the `animate`
  commands still waiting. A beat that waits keeps its commands but no keyframe scenes; an `animate` builds its
  keyframes when its beat is presented. A snapshot of a stream with an `animate` stores the stream's count
  (`stream.animates`); `restore` holds all waiting beats to 24 together and restores at least their count.
- **Breaking:** at most 24 `animate` commands ever wait in a lesson session, across streams. A continuation (`keep`
  stream) now counts the `animate` commands still waiting from earlier streams, so an `animate` that fit the old
  per-stream limit can be refused (`lesson.animate.count`), and `restore` refuses a snapshot with more than 24
  waiting `animate` commands across streams (`snapshot.pending`). Both are deliberate. See docs/LESSONS.md.
- Hardening: `MartyGraphicsView` keeps the visible items of the shown step for each scene revision and step, so a
  drawn frame no longer applies the step edits again. The stream parser does not parse the preview again while a
  chunk completes nothing new, and runs its `steps` trial again only when the scene it checks changed. No public API
  changes.
- Hardening: the Blender render path's export check caps `frameCount` at 14,400 (the exporter's cap), the `.glb` at
  512 MiB and the manifest at 1 MiB before reading them. It keeps each accessor inside its bufferView and each
  bufferView inside buffer 0 as its `byteLength` declares it (at most the binary chunk, which may add only 0–3
  padding bytes), refuses an explicit `byteStride` that is not 4–252 and a multiple of 4, checks every index before using it (no negative index), bounds keys
  per sampler, allows one channel per node and path, and requires the hierarchy of every node, in any scene or none,
  to be a forest. Any other failure on a malformed export is a refused export with a reason (exit 1). See
  tools/render-blender/README.md.
- Docs: rewrite the README around a short description, one example image, a quick start that draws a first
  scene to a PNG, and a capability table with honest status and what is in `v0.1.0`. Add Concepts, Cookbook
  (ten scenes in `docs/cookbook`), Gallery, FAQ and For teachers pages. Correct stale release and "unreleased"
  statements in the tutorial, protocol, distribution, capabilities and quality pages.
- Docs: say that the quick start saves one frame, and state more exactly the patch revision rule, the standard and
  strict 3D checks, the outputs of `marty-solid render`, `export-gltf` and `transcript`, the section-cut caps, the
  linkage and cam limits, where the gallery images came from, and the required CI checks.
- The default grammar document lists the `func` and `field` kinds, the `alt` scene key and the closed
  expression vocabulary (`expression`); `MGTimeline.cycle` and `MGScene.animates` include moving graphs.
- The default grammar document also lists the `curve` kind and its variables (`expression.variables.curve`).
  `MGExpression.Variable` gains a last case `theta` and `MGExpression.Inputs` a `theta` value (default 0); a public
  switch over `Variable` or `MGKind` (new case `curve`) must handle the new case.
- **Breaking** for callers that match refusal reason codes: in a `func` or `field` expression `theta` is now refused
  as `<key>.var.theta` (for example `func.y.var.theta`) instead of `<key>.name` (`func.y.name`). The same scenes are
  refused as before; only the reason code changes.
- Docs: the protocol, tutorial and ML explainer pages state the drawing and step conventions and link the
  authoring guide; `MGMLKit.report` takes an optional `hints:` flag whose default keeps the output unchanged.
- Engine: the 2D board keeps its spring step and patch transitions by default (spring blends and camera moves,
  spring pops, leaving items vanish, Reduce Motion snaps with no frame loop).
- Engine: while motion plays, the 2D board draws its board, grid and static prefix (static items ranked below every
  moving item) in a base canvas outside the frame loop and redraws only the live layer each tick; both read the
  current step's items from the controller's cache, which keeps the last 4 steps read (least recently used out
  first), so boards sharing one controller on different steps each compute a step's items once. Items still drawing
  on or fading stay in the live layer, and each canvas draws for its own size. The board draws one canvas until its
  blends and camera moves have ended on its own clock (the lesson's presentation clock, when set), and splits once
  more when its last draw-on ends, so the items drawn in full move into the base. The live-board check of the split is
  pending Mac verification.
- Engine: the solid renderer builds its ground and contact shadow once per rest bounds instead of once per frame,
  and refits the key light's shadow frustum whenever the exploded extent or the light changes.
- Engine, intentional default output changes (pure fixes, on by default; comparison stills and the list in
  docs/ENGINE.md, "Default output changes"):
  - label placement: 2D board labels are placed by `MGLabelLayout` (72 positions, whole-point boxes, a leader line
    for a label pushed away from its anchor), so crowded boards place labels differently;
  - arrow shaft shortening: a board vector's head keeps its proportions on short and drawing-on arrows and its shaft
    ends under the head, a dashed shaft ends on a whole dash, and a 2D video arrow's shaft stops inside its head;
  - pixel alignment: grid dots, 1-point table, plot-grid and label-border lines and table cell edges sit on the
    pixel grid at 1x, 2x and 3x;
  - cleared pooled buffer: every movie writer, the engine's own H.264 writer included, clears each pooled pixel
    buffer before drawing a frame.
- Docs: clarify that a coding agent wrote the turbofan JSON directly in the documented
  format, consistently with the site, showcase and provenance receipt.
- Docs: describe the opt-in ML explainer kit and the Blender video tool (16:9, 1:1 and 9:16,
  turntable, transparent 9:16 frames) in the README; tighten wording in the portability
  proposal, capabilities table and public-sync notes.
- CI: a type-check guard in the hosted `macos-engine-rest` shard. It builds the root package and its tests with the
  compiler's long-type-check warnings at 200ms and reports each expression or function body that takes longer, with
  its file and line. It starts in report-only mode (`TYPECHECK_ENFORCE: "false"`): hits are warnings until hosted
  baselines set an enforcing threshold. A build where the type checker gave up fails in either mode. Build output is
  printed with workflow commands stopped. See CONTRIBUTING.md, "Slow type-checking".
- Faster type-checking; no behaviour change. The solid reason catalog is built from eleven smaller arrays in the
  same order instead of one long array literal. The triangulator's flattest-vertex pick, the video writer's
  unpremultiply loop and three test helpers are split into typed steps. `MGSolidParser.compile` is still over
  200ms as a whole body.
- CI: the hosted `macos-engine-rest` shard now also runs the `Examples/LessonDemo` tests on macOS.
- **Dry packing without blinded-key access (2026-11-13, A-19).** Use only the
  reviewed bicycle key with dedicated `DRY-BICYCLE` ID in dry mode, preserve
  the rubric hash gate, and record that registered question files were not read.
  Primary packing behavior remains unchanged. Synthetic CLI regression/golden
  tests cover the boundary; operational acceptance remains pending.
- **Registered G2 model correction (2026-11-13, A-18).** Select `gemini-4-argon`
  with exact-id HIGH throughout the Gemini adapter and grading runner. Keep the
  named preview fallback disabled without recorded owner approval. Restrict
  `model-access-check --model` and record the tested ID; explicit human quota
  confirmation and the one-attempt limit remain. Refresh stale readiness records.
  No model call was made; RUN-LOCK stays DRAFT.
- **`studio` is the default look, and live views draw its backdrop (pixels only).** `marty-solid render`,
  `MGSolidRenderer` and the explainer view now use `studio` unless told otherwise; pass `--look classic` (or
  `look: .classic`) for the renderer as it was. The explainer's live 3D pane draws the look's backdrop as the scene
  background (`MGSolidRenderer.liveBackdropSize`), so the app matches the exported stills and videos. The four
  render goldens change one line (`"look" : "studio"`). Check reports and `snapshot.json` are unchanged. The
  published images under `docs/assets` were rendered with `classic` and are regenerated separately.
- **The `studio` and `paper` looks draw modern type, plates and bands (pixels only).** No black title or caption
  bars: text sits on the look's own backdrop in the look's ink, with measured contrast of at least 4.5:1. Label
  plates are rounded with a hairline edge and a tier bar; leaders have a casing and a ringed anchor; every drawn
  metric is a multiple of the label font size. The model's cut at a band fades into the backdrop. Band sizes, the
  safe window, framing, font sizes, line breaks, label boxes and every JSON output are unchanged; `classic` draws as
  before. Turning marks on machined metals are a little fainter.
- **The `studio` and `paper` looks finish surfaces (pixels only).** Parts reflect a procedural product studio with
  soft-edged boxes, so metals show gradients; plastics get a glossy clear coat and a calibrated colour of the same
  hue; machined metals get fine per-fragment turning marks; ambient occlusion no longer draws faint rings on curved
  faces; the radial streaks on flat gear faces are gone in these looks. `classic` is unchanged, and so are the
  exported material parameters, the rig in `snapshot.json` and every check report.
  [docs/SOLID-3D.md](docs/SOLID-3D.md#looks-and-quality) has the before and after.
- **Faster CI that does not block merges.** The hosted macOS tests now run in four shards on four `macos-26`
  runners at the same time (about 13 minutes instead of about 43). Every split is a `--filter` shard plus a `--skip`
  shard with the same pattern, so no test is dropped; a filter shard that runs no test fails. No test changed, tests
  in one shard still run one at a time, and there are still no caches. `macos` (a short job that passes only when
  all shards pass) still runs on every pull request and push, but it is no longer a required merge check: the
  required checks are `hygiene` and `maintainer/local-validation`. A red `macos` after a merge is fixed or reverted
  at once.
- Note in the source why lesson and explainer reasons keep their own unknown-key rule.

### Added
- Scope-chip raster tolerance (`tools/parity/chip_tolerance.py`) and its repro (`ChipRasterDeterminismTests`, macOS,
  only with `MG_CHIP_DETERMINISM_OUT`). `ImageRenderer.cgImage` draws a stroke or text that the process drew before
  in another raster state than its first draw, so a chip still could change from run to run with no code change (3
  Studio review stills: up to 114 px, at most 46 apart). The cause is inside SwiftUI, and no `Canvas` or
  `ImageRenderer` setting we tried removes it; see "Chip raster determinism" in `tools/parity/README.md`. Two frames of one chip match when they differ by at most 1 except on the
  outline's bottom row (at most 50 apart), calibrated on every state measured on the Mac mini. No pixel changes.
- Web prototype: the design v2 frame chrome in Studio and Paper. The board draws its scope chip as the Swift board
  does: the `MGScopeChipFit` rule, inside the safe area. `--preset shorts|x|lesson` (`preset` in a render request)
  frames a step as a board export with the title, the scope chip and, with `--captions` (the default for Shorts), the
  step caption bar: the badge, one tick per step, the wordmark and the step's caption. `--theme` picks Studio or
  Paper. The page loads the Bricolage Grotesque and DM Mono files the Swift package ships (SIL OFL 1.1), with the
  documented fallbacks. `MGScopeChipFit.band` and `frame` and `MGFrameGrid.captionBar` (SPI `Experimental`) now hold
  the chip placement and the caption bar geometry; `drawScopeChip` and `drawCaption` call them with the same
  arithmetic as before. Swift (`FrameChromeTests`, `BoardExportTests`) and the web tests check one fixture,
  `tools/web-renderer/parity/chrome.json`. The web caption size is `MGFrameGrid.exportCaption`, and
  `frame-grid.json` pins it for both sides. The SwiftUI call sites and the macOS tests are pending Mac verification.
- Native↔web frame parity harness (`tools/parity`): 8 design v2 board cases (Studio and Paper; settled, ring
  draw-on at f41 and Reduce Motion at f3) rendered by `NativeWebParityFrameTests` (macOS, only with `MG_PARITY_OUT`)
  and by the web prototype, and judged by `compare.py` with a 2 px shift-tolerant residual, region error and SSIM.
  Only the board scope chip is masked, on the three cases that draw one, and masked pixels are never match
  candidates. Thresholds are calibrated on the full set of 60 Swift capture pairs in `docs/assets/native` and on web
  controls (`calibration.json`). The first native run fails all 8 cases on web parity gaps
  (`tools/parity/BASELINE-2026-12-01.md`). The harness is a manual tool and is not run in CI.
- Shared Swift and Python scene parser fixtures cover the UTF-8 BOM, duplicate keys and the depth-64 boundary.
- Tests only: `SolidGearRefusalTests` pins the gear-mesh refusals `constraint.gearMesh.gear`, `constraint.gearMesh.axis`,
  `constraint.gearMesh.motion`, `constraint.ratio` and `constraint.conflict.drive` (reason, part and catalog meaning, one
  small scene each), and adds
  an idler train and a compound reduction with scaled input, authored phase and non-trivial ratios that must compile
  and stay meshed. No engine change.
- Add a prototype TypeScript and Canvas renderer in `tools/web-renderer` for the original 19
  2D scene v1 kinds. It writes PNGs and explicitly refuses math text, sliders, expression functions
  (including readouts), vector fields and curves.
- **Captions and transcript export.** `marty-solid export-captions FILE.json --format vtt|srt|txt` and the library API
  `MGCaptionExport` print the story video's captions as WebVTT or SubRip, or a plain-text transcript (narration, and
  the board's `alt` text or engine description per beat), for assemblies and explainers, on standard output. `render`
  and the export share one story plan (`MGStoryShots`, `MGExplainerStory`; `--size`, `--story-fps`), and the
  transcript, the export and the story read the same settled beats (`MGExplainerSession.settledBeats`). A beat can
  have several cues: its first cue starts on the first frame of its hold and its last cue ends with the beat, in whole
  frames. At 10 and 30 fps each cue's millisecond interval contains the presentation timestamps of its own planned
  frame range (tested against the story plan; the real-render test is not yet verified on a Mac). At most 2 lines of
  42 characters per cue, 1 s minimum, more cues past 7 s; the narration's words are never rewritten. Text rules apply
  per format: cue line breaks become spaces; WebVTT escapes `&`, `<` and `>` per Unicode scalar; only SubRip refuses
  `<`, `>` and the control characters left after cue layout (`captions.text`; tabs are wrapped as whitespace); the
  transcript keeps the narration as written. UTF-8 without a byte order mark, deterministic. Generated golden
  snapshots for two shipped documents in `docs/fixtures/captions`; a test checks every story frame against the cues.
  `--size` for `render`, `export-captions` and `export-gltf` now takes exactly two whole numbers (`640xx400` is a
  usage error). Check, report and render outputs are otherwise unchanged.
- Add the `math` text style (roadmap item 8; the drawing is pending Mac verification): a `text` item's text is a
  small closed markup (`x^2 + 2 x`, `1/2`, `sqrt(x)`, `x_1`, `theta`, `±`, `·`, `×`, units in brackets such as
  `9.8 [m/s^2]`), parsed by the engine (`MGMathText`, never a host evaluator; no LaTeX, no HTML). The 2D canvas
  draws it as typeset runs: smaller raised and lowered scripts, stacked fractions over a bar, stroked root signs,
  upright units and italic variables, scaled down to fit a narrow canvas (never below 11 points; clipped at the
  right margin below that, `MGMathText.fit`). The engine also writes a deterministic spoken form ("x squared plus 2
  x", "one half", "the square root of x") in which grouping is heard: long-form fractions, and roots, powers and
  subscripts of more than one symbol, end with an end word and a pause ("…and denominator y, end fraction, plus z"),
  and a power of a function is read after a pause ("sine of x, squared" against "sine of x squared" for `sin x^2`).
  `MGDescribe` reads it ("the formula “…”"), so VoiceOver and any export
  built on `MGDescribe.board` hear it instead of the markup; `MGMathText.spoken(_:)` gives it to a host. New
  bounds for the style only (`MGLimits.mathLength` 80, `mathTokens` 48, `mathDepth` 4) and new reasons
  `text.math`, `text.math.syntax`, `.tokens`, `.depth`, `.name`, `.unit` and `3d.text.math` (math text is 2D
  only), each with a repair hint. A scene checks math text for 3D first, then for a brace or a line break anywhere
  in the raw text (`text.math`, before placeholders and trimming), then the plain-text rules, then the untrimmed
  markup. WebVTT, SubRip and plain-text story exports include the same spoken form. The grammar document
  gains a `math` inventory (new hash `562c1edca6aa489c`).
  `tools/mg_math.py` mirrors the parser and spoken form for `tools/scene_v1_check.py`; both implementations check
  the shared cases in `docs/fixtures/v1/math.cases.json` (86 spoken forms, 50 refusals, 9 fit cases). Scenes that parsed before
  parse to the same result.
- Add a draft JSON Schema and a dependency-free Python preflight for core v1 scenes. Swift remains the authority.
- Portability step 1, inventory and tests only (no file moves, no API change, no support claim
  for Windows, Linux or browsers): `docs/PORTABILITY-MAP.md` maps the imports of each source file,
  the public types that name platform types, and the package edges that block the candidate core
  files. It also suggests seams. `tools/portability_map.py` generates the tables and a tool test
  checks that they are current. `docs/fixtures/semantics/` adds 71 original synthetic fixtures with
  expected-result files. They cover parser acceptance and refusal, number formatting, template
  items and steps, a patch sequence with a rolled-back update, stream finalization and timeline
  samples. `tools/semantic_fixtures.py` checks what Python can reproduce. It uses the draft
  preflight `tools/scene_v1_check.py` and its schema.
  Every Swift-facing expectation stays `pending-mac`.
- Add the 2D `func` kind (pending Mac verification): the engine samples y = f(x) from a closed,
  bounded expression grammar (`MGExpression`; no `NSExpression` or other host evaluator), draws gaps
  and poles without joining them, shades an interval, marks a point with engine-computed coordinates,
  takes `a`, `b`, `c` parameters and moves seamlessly with `period` and `t`. Graphs that cannot be
  drawn faithfully are refused (`func.detail`, `func.breaks`, `func.empty`, `func.loop`). A gap at an
  interval midpoint between two finite samples splits the curve too, so no line or shade crosses it.
- Add the 2D `field` kind (pending Mac verification): engine-evaluated arrows on a grid of up to
  16 × 12 cells, with proportional, unit and slope (direction-field) styles and the largest magnitude
  written under the frame. At most six `func` and `field` items per scene (`items.expr`).
- Add text alternatives (pending Mac verification): `alt` on scenes and steps, read by VoiceOver after
  the narration in `MartyGraphicsView`; `MGDescribe` writes a structural description of the visible
  board, which `describesBoard()` reads when no `alt` is authored. Scenes without `alt` read as before.
- Add audio graphs for `plot`, `func` and `bars` (pending Mac verification; VoiceOver not run on a device):
  while such an item is visible, `MartyGraphicsView` gives the board an `AXChartDescriptor` built by
  `MGAudioGraph` from the engine's values (axis titles and ranges from the scene, the `func` samples the
  engine drew, one series per drawn piece, bar labels, values and unit) with an `MGDescribe` summary. It
  charts only what the board draws: `MGCanvasRenderer` and `MGAudioGraph` share the checks (`MGGraph`). At
  most 290 points per item (`MGAudioGraph.maxPoints`). The chart is the motion's first frame, which the board
  shows with Reduce Motion on. Boards without these items read exactly as before. No wire change.
- Add `graphs` and `wave` fixtures, golden expression and graph cases, and `tools/mg_expr.py`, an offline
  mirror of the new rules for preflight tools, tested in the `hygiene` job.
- Add learner sliders (pending Mac verification), an opt-in `sliders` scene key: up to 3 sliders, each
  setting `a`, `b` or `c` on every `func` that sets it, over a range within ±1,000 in at most 100 equal
  steps. The parser checks the default against each driven graph and both ends of the range through the
  item rules, with one reason per failure (`slider.step`, `slider.unbound`, `slider.b.max.func.detail`,
  …) and a one-line fix for each in `MGRepairHint`. `MGSliderState` re-parses the driven graphs for
  every position, so every sample and readout number comes from the engine; a refused position keeps the
  board and says why. `MartyGraphicsView` shows native sliders under the board with VoiceOver label,
  value, hint and an adjustable action, Dynamic Type text and engine readouts; the board's audio graph is
  built from the items at the slider values. A slider move ends any step, scene or keyframe transition in
  flight, so the board and its audio graph show the same items; while motion plays, a split board stays
  split, and during a step it splits as soon as the camera move ends. Values are written with the slider's own
  precision, or with
  significant digits where six places would not name the grid stop (a nonzero value never reads as `0`);
  a grid whose stops are too close to tell apart is refused (`slider.grid`). The engine gets exactly the
  shown value: at every stop, the ends and the default included, it is the number the label reads as; a grid
  whose end or stop label does not read back exactly is refused (`slider.grid`), and a default that is not
  exactly a stop's value is refused (`slider.default`).
  Lessons and explainer boards
  drop scene sliders, as they drop scene steps. Scenes without `sliders` are unchanged. The grammar
  document lists the key (`sceneKeys`) and the slider shape (`sliders`); the draft schema, the preflight
  and `tools/mg_expr.py` know the key, and `docs/fixtures/v1/sliders.cases.json` holds shared cases.
- Add `func` readouts (pending Mac verification): `"readouts": ["value", "slope", "area"]` asks the engine for
  f(m) and the derivative f′(m) at the marked point (both one-sided derivatives by forward-mode differentiation of
  the closed grammar, and refused unless they are the same finite number with every kink, pole and domain edge
  certified by interval arithmetic across a probe to each side: corners, cusps, poles and domain edges never get a
  number) and the signed area of the analytic curve over the shaded interval (interval arithmetic, rounded outward,
  first certifies the analytic curve continuous and inside the y range by bounded subdivision, at most 10 halvings
  and 256 enclosures; then composite Gauss–Legendre on 128 panels, refused unless its error estimate is below the
  last shown digit; the drawn band is a clipped, piecewise-linear picture).
  Any text of the scene names them as `{<id>.slope}`-style placeholders, written as every engine number is.
  Refusals: `func.readouts`, `func.readouts.period`, `.mark`, `.shade`, `.slope`, `.area`, `.view`, `.edit` and
  `<text>.placeholder.readout`. New bounds `MGLimits.readouts` and `MGLimits.readoutPanels`; the default grammar
  document lists the key and `expression.readouts`. Shared golden cases (docs/fixtures/v1/readouts.cases.json) run
  in XCTest and in `tools/mg_expr.py`; the draft schema and `tools/scene_v1_check.py` accept the key and the
  placeholders.
- `func` readouts count toward the graph checks of a scene (`items.expr`): a `func` item that computes readouts
  weighs two of the six, and so does each step or `over` edit of it that can change one (`MGLimits.readoutWeight`,
  `MGParser.exprWeight`, `MGParser.editWeight`), so a parse computes readouts at most three times. An edit that
  changes no readout input (colour, labels, position, size) weighs one, keeps the readouts without computing them,
  and a view computes a step's readouts once per fill of its controller's timeline cache: a revisit of one of the
  last 4 steps read of the same revision computes none. A board reads its step's items at most once each time it is
  evaluated and draws every frame from them (`MGSceneController.boardFrames`), and its description and audio graph
  come from the same read (`MGBoardFrames.chart`, `MGBoardFrames.accessibilityValue`), so neither a drawn frame nor an
  accessibility read reads the cache or computes a readout, also after other views pushed the step out of it. With
  a learner slider at a non-default value the board takes the slider's items (`MGSliderState.boardFrames`) and reads
  no cache, and the canvas (`MGBoardMotion.frame` takes the board's frames), VoiceOver and the audio graph show those
  same items. A blend into a new scene looks the step it leaves up with `MGTimelineCache.peek`, which never fills the
  cache. A slider may not drive a `func` that lists readouts (`slider.readouts`, with a repair hint): a readout fills
  its texts once, so they would keep the default's numbers when the slider moves the graph. A readout computation is
  bounded by its own operation counts (at most 258
  interval passes, 962 evaluations and 1 forward-mode pass, 3 per parse), not by the graph checks' evaluation bound.
  In interval arithmetic a whole exponent above 2⁵³ takes the bound of `pow` (`MGExpression.squaringLimit`), so an
  interval pass squares at most 54 times per power. `tools/mg_expr.py` and
  `tools/scene_v1_check.py` count the same way, and the `items.expr` repair hint states the weight.
- Add the 2D `curve` kind (pending Mac verification): parametric (`x`, `y`) and polar (`r`) curves in the new
  expression variable `theta`, sampled by the engine (257 values over `theta`, default 0 to 2π) from the same closed
  grammar, never from model-written points. Gaps and poles break the curve without a chord across the view; the frame
  is aspect-correct (the narrower range widens, so a circle is round); `a`, `b`, `c`, `period` and `mark` work as for
  `func`. Curves that cannot be drawn faithfully are refused (`curve.detail`, `curve.breaks`, `curve.empty`,
  `curve.loop`; also `curve.form`, `curve.theta`, `curve.mark`, `curve.period`). New bounds `MGLimits.curveIntervals`,
  `curveBreaks`, `curveWeight`, `curveEnd`, `curveSpan` and `curveTolerance`; a curve weighs two of the six graph
  checks of `items.expr`, and so does each step or `over` edit of it (`MGParser.exprWeight`, `MGParser.editWeight`;
  `tools/mg_expr.py` and `tools/scene_v1_check.py` count the same way). `MGDescribe` names the form, whether it is
  closed, the ranges and the marked point. Adds the `curves` fixture and `curves_limacon` patch,
  `docs/fixtures/v1/curves.scene.json` and golden curve cases shared by XCTest and `tools/mg_expr.py`; the draft
  schema and `tools/scene_v1_check.py` accept `curve`.
- Curves on the 2D board's newer features (pending Mac verification): a moving curve is live on the layered board,
  like a moving `func` (`MGCanvasLayers.live`), so the base never caches it. A curve is never in an audio graph (it
  is not a function of x): a board with curves alone has none, and a chart beside curves says how many it leaves
  out ("One curve on the board is not in this audio graph."). Sliders drive `func` items only: a curve that sets a
  slider's parameter is refused (`slider.curve`), and so is a step edit of it on a curve (`slider.edit`). Readouts
  are `func` numbers: a curve that lists `readouts`, or an edit that gives it them, is refused (`curve.readouts`);
  a curve's texts can name a `func`'s readouts. Both new reasons have repair hints and shared fixture cases, and
  `tools/mg_expr.py` and `tools/scene_v1_check.py` give the same reasons.
- Docs: a researched, ranked vNext roadmap (docs/proposals/ROADMAP-VNEXT.md).
- The draft scene v1 schema and `tools/scene_v1_check.py` accept `func`, `field` and the scene and step `alt`
  keys. For literal scenes, the preflight runs the `tools/mg_expr.py` rules on each graph and field item.
- Add an authoring guide for the 2D renderer (`docs/AUTHORING.md`): the drawing conventions the keys alone do
  not show (vector angles, incline geometry, plot, bars, array and table anchors, step timing and `show`), an
  optional review checklist, worked examples and a common-mistakes table.
- Add a one-line fix hint for every scene and ML refusal reason: `MGRepairHint.text(for:)`, `MGMLReason.hint` and
  `marty-scene-validate --hints` (also with `--ml-kit --strict`). Reasons and the default output are unchanged.
  The Swift changes are pending Mac verification.
- Add `tools/scene_lint.py`, an authoring lint for 2D scenes: warnings for displayed numbers that round away,
  clipped plot points, items outside the world (rotated boxes and every shown step included), focus on a
  highlight and negative bars; review cues for step 0 edits, ground hatching and `move`. It reports what it does
  not check (template and 3D scenes, text width, vectors anchored with `on`).
- Add a dev authoring eval (`evals/dev-authoring`): 40 original requests with machine-checkable specs, a grader,
  Python mirrors of the validators, baseline and improved runs by one author that also designed the specs, and
  checked-in inventories for the author-independent counts. It does not measure an accuracy change; an
  independent author run is pending.
- Seamless loops for turntable and mechanism exports: `MGSolidLoop` finds the exact period of an assembly's
  motion from exact joint rates and the rotational symmetry measured on its meshes, checks it on every moving part
  and plans a loop with no jump at the wrap (the robot-joint gearbox: 49/6 input turns instead of one).
  `marty-solid export-gltf --seamless` writes that loop with a closing frame and a manifest `loop` object, and the
  Blender render path renders it with a forward shutter and a closing turntable or camera sway.
- Opt-in bounded transitions for the 2D board: `MartyGraphicsView.transitionStyle(.bounded)` (`MGTransitionStyle`)
  eases step and patch changes over 0.6 s with no value past either step (`MGStepTransition`), fades leaving items
  out, lands body and node pops on their size and, with Reduce Motion, dissolves instead of snapping.
- Export presets for YouTube Shorts (1080×1920), X (1920×1080) and lessons (1920×1200) with BT.709, sRGB or
  Display P3 colour tags (tags requested; decoded check pending) and ProRes 4444 straight-alpha masters:
  `MGExportPreset`, `MGMovieWriter(url:preset:)` and `MGVideoExportOptions(preset:)`. Preset writers tag each source
  pixel buffer with the space it was drawn in and how its alpha is stored, and a 2D video exported with an alpha
  preset is clear where nothing is drawn (decoded check pending). If the decoded check finds sRGB samples under BT.709
  tags, `rec709` frames will be drawn in BT.709 (`CGColorSpace.itur_709`).
- Leader lines for 2D board labels: `MGLabelLayout` places labels deterministically and connects a label that had
  to move away from its anchor back to it.
- Add checked ML explainer boards for PCA and illustrative meaning maps, real PNG patch values,
  seeded or greedy token generation, temperature sweeps, and simplified patch attention.
  Add a camera-right landscape composition and optional sequential highlights for the vision pipeline.
- Add five strict-checked Solid3D examples with paired CLI goldens: a compound
  spur reduction, direct and idler drive comparison, ring-driven planetary,
  reciprocating plunger, and direct-drive quadcopter arm.
- Render checked Blender exports as landscape, square, and portrait video with an
  optional 360° camera orbit and a transparent PNG or ProRes 4444 compositing master.
  The variant wrapper uses `--no-burn-in`. Provenance stays in the MP4 metadata,
  `PROVENANCE.txt`, and `render-report.json`.
- Add a driven parallelogram four-bar schematic, an eccentric cam and follower,
  and a drone motor with propeller. Authored rotation ratios give exact motion
  for this parallelogram. The engine has no four-bar solver and does not check
  loop closure.
- Add the opt-in `MartyGraphicsMLKit` library with checked vision-to-language, next-token probability
  and agent-loop items. Export silent MP4 or transparent PNG frames in landscape, square and portrait.
  The probability board keeps stage labels steady as bars animate and identifies filtered-out candidates.
- Experimental, opt-in `layer2d` programmatic video: checked native 2D keyframes,
  shared library H.264 MP4 and bounded GIF export, captions and SRT sidecars.
  Legacy scene parsing remains unchanged unless `programmaticVideo: true` is supplied.

### Fixed
- Finite numbers that no range or `Int` can hold are refused and no longer stop the process: a lesson slider narrower
  than its smallest step of 1e-6 (`control.range`), a `MGTween.keyframes` step so small that the change needs more than
  72 frames (`animate.to`; 1e-12 gave 100 frames), `MGSolidLoop` options with a huge `targetTurns` (`period`) or
  `frameMultiple` (`frames`), and an `MGExportPreset` whose key-frame interval overflows (`keyframes`).
- Gear meshes are swept for tooth overlap at the pair's real centre distance. A pair inside the 0.02-module distance
  tolerance but closer than standard could overlap by more than 0.01 module and pass; it is now
  `constraint.gearMesh.interference`. A pair near the limit has every overlap peak refined, because an even sweep
  can step over a short one. `MGSolidChecks.pairInterference` takes a `centreDistance`.
- The angle of a `crankRod` joint is continuous over the whole turn (it was a full turn off in the second half), so a
  part that follows the rod at another ratio no longer flips at bottom dead centre. The rod itself is drawn as before.
- `MGScene.animates` and `MGTimeline.cycle` count motion that a step edit adds or changes (`move`, `period`). A board
  whose only motion came from a step edit stayed still in the live view.
- A patch built in code is measured with its `rev`, as on the wire, so `applying` and `parse` agree at the 4 KiB bound.
- Streaming previews appear for a scene that starts with a byte order mark or escapes a top-level key (`"\u0076"`), as
  the final parse already accepted.
- The glTF exporter refuses a part or camera transform that a 32-bit float key cannot hold (`gltf.transform`), and
  a camera whose field of view is not between 0 and 180 degrees (`gltf.cameras`). It wrote infinite animation keys and
  a `yfov` of 0.
- Path tracer: `render` without `transforms` uses the scene's own transforms again after a render that gave some, and a
  resize that fails part way no longer leaves an incomplete buffer set that a later render indexes. `marty-pathtrace
  --frames` refuses two `--times` in the same millisecond before it writes anything; the second overwrote the first.
- `tools/semantic_fixtures.py`: the Python patch model follows `MGPatch.parse` where it had drifted. It decodes with
  the shared model of `MGJSONDecode` (`tools/json_decode.py`): a repeated key keeps its first value, a leading U+FEFF is
  dropped, a trailing comma is allowed, and `1e999` is `patch.json` also in a value that is dropped. The 4 KiB bound
  counts numbers as `MGJSONEncode` spells them, and unknown operation and key names in a reason are limited to four and
  sanitised as `MGParser.reasonKeys` does. A patch object with a number past the range of a double (`patch.number`) or
  more than 64 levels (`patch.depth`), and patch text with an integer of any length, are refusals and not a traceback.
- `tools/scene_lint.py` names a file that is not a valid scene and goes on with the next one, also when a number is too
  large for a double, the JSON is nested too deep to decode or an id holds a lone surrogate. It stopped with a
  traceback, so the files after it were not checked. The exit status is then 3, as for an unreadable file.
- The dev authoring eval's tests run in a plain clone again. The frozen `baseline` and `improved` runs left the checkout
  with the showcase media, and the documented test command then stopped with four errors. `evals/dev-authoring/tools/frozen_runs.py`
  reads them from the public snapshot commit in git history, never from a local folder of the same name. A shallow
  clone skips the tests whose commit it does not have and says how to fetch it; any other git failure is an error. `grade.py` now grades a run in
  which some requests have no attempt (they count as failed) and refuses a run folder that does not exist, instead of
  stopping with a traceback in both cases. It never rewrites the frozen `baseline` and `improved` results from a run
  with missing attempts, or from a run named with another spelling of them, such as `./baseline`.
- `tools/render-blender`: an export with a NaN or infinite accessor value, node transform or world matrix is refused, and
  so is a rotation of length zero. NaN loses every comparison, so a NaN rotation key passed the motion check with an
  error of 0. The check also refuses a matrix or bounds from Blender that are not finite.
- `tools/parity/compare.py` refuses a manifest that lists a frame twice, which used the last entry, and a web PNG that
  does not match the SHA-256 in its manifest. It measures the same bytes that it hashed.
- Web prototype: the v2 focus ring now starts its draw-on where the Swift board does. SwiftUI's
  `Path(roundedRect:)` and `Path(ellipseIn:)` start at (maxX, midY) and run clockwise; the canvas `roundRect`
  started at the top-left corner, so mid-draw-on frames differed. The port traces the ring from (maxX, midY) and
  trims it by length, as `trimmedPath(from: 0, to:)` does. `tools/web-renderer/parity/focus-motion.json` (`drawOn`)
  pins the start and the drawn end of frames 38 to 45. The web tests and `FocusMotionTests` read it; the Swift test
  is pending Mac verification.
- A scene whose JSON repeats an object key is refused with `scene.key.duplicate.<path>` (for example
  `scene.key.duplicate.items.1.at`). The strict parser kept one value and the stream preview the other, so the same
  text could preview one way and parse another. Every scene `Data` entry point and `MGStreamParser.finish()` now give
  this reason after the UTF-8 and depth checks. The stream reads each chunk once with the same scan and shows no
  preview from the chunk that closes the repeated key, even before its value arrives. `tools/scene_v1_check.py`
  gives the same reason in the same order (it said `json`). `MGRepairHint` has a hint for it. Pending Mac
  verification.
- Solid 3D text refuses U+2028 and U+2029 (line and paragraph separators), as 2D board text already did, with the
  field's own reason (`assembly.title`, `part.name`, `step.say`, …). Pending Mac verification.
- Test expressions (the seamless-loop vertex transform and the audio-graph worst-case sampler's gap set) are split into typed steps. On the hosted macOS runners (Xcode 26.6), the compiler timed out type-checking them, so the hosted macOS jobs had failed since #105.
- For items built in code, the renderer keeps its rounding and truncation and skips only a conversion whose result cannot be represented as an `Int`. For a vector angle this affects the fan-out grouping only. Spring coils are drawn only in the parser's 3–24 range, and a plot is labelled only when it has an origin point.
- Item blends and the transition spring treat a negative elapsed time as the start of the transition, so a blend never extrapolates past its starting frame.
- Bound patch diagnostics, validate video text and full video and ML identifiers, and check template text and motion before preview. Template travel, visual duration and period are limited to 0.3–10 seconds, with holds up to 10 seconds.
- Keep scene diagnostics short and reserve line feeds for text items and narration.
- Bound stream buffers and preview validation work, guarantee forward progress, and restore the
  committed scene when restarting a stream. Require a minimum plot range span.
- The movie writer clears each pooled pixel buffer before it draws a frame, so a frame with transparent pixels no
  longer shows the frame before it (a default output change, listed above).
- The shaft of a 2D video arrow no longer shows past the arrowhead's tip (a default output change, listed above).
- Use map distance for hand-placed ML points and draw vector links only for positive cosine matches.
  Remove the chosen-token caption from temperature sweeps and refuse color metadata in pixel-value PNGs.
- Reduce programmatic MP4 export stalls under encoder buffer pressure with an
  eight-buffer pool and shorter, monotonic readiness and allocation timeouts.
- Format programmatic-video zero tick labels with a floating-point argument,
  avoiding format-type warnings and normalizing negative zero to `0`.
- Include measured code text and line highlights in shared preview/preflight bounds,
  so accepted layouts cannot draw code into the reserved caption band.
- Hide mutable movie encoder internals behind append/finish/cancel operations;
  the shared low-level writer requires an explicit experimental SPI import.
- `tools/portability_map.py` skips files under hidden folders, so the generated Swift that SwiftPM leaves in a built
  package's `.build` no longer makes `--check` fail on a Mac. A validate_local test fixture no longer uses two
  folders that differ only by case, which a case-insensitive file system merges.
- `tools/write_native_receipt.py` replaces `NEW_EXPORT_DIR` with the new showcase export folder only where it is the
  argument right after `--export` in `Examples/Showcase`, and refuses to run any command when the token appears in
  another argument or another package. The receipt format is unchanged: `commands` still records the token.
- A stale wait no longer closes the 2D board's transition window (pending Mac verification). The task that waits
  for the window keeps the token of the change it was started for. A task that wakes after a later step or patch,
  before SwiftUI cancels it, no longer closes the window that change opened, which ended its frame loop early.

### Earlier entries (not sorted by type)

- **Dry packing without blinded-key access (2026-11-13, A-19).** Use only the
  reviewed bicycle key with dedicated `DRY-BICYCLE` ID in dry mode, preserve
  the rubric hash gate, and record that registered question files were not read.
  Primary packing behavior remains unchanged. Synthetic CLI regression/golden
  tests cover the boundary; operational acceptance remains pending.

- **Registered G2 model correction (2026-11-13, A-18).** Select `gemini-4-argon`
  with exact-id HIGH throughout the Gemini adapter and grading runner. Keep the
  named preview fallback disabled without recorded owner approval. Restrict
  `model-access-check --model` and record the tested ID; explicit human quota
  confirmation and the one-attempt limit remain. Refresh stale readiness records.
  No model call was made; RUN-LOCK stays DRAFT.

- **Proposed G2 Gemini CLI adapter.** Record the owner-approved change from agy
  to Gemini CLI 0.68.0. Add isolated OAuth transport, durable exact-session
  recovery, synthetic failure tests and quota-free native library checks.
  Argon is unlisted; account access unverified. The Pro preview fallback remains
  proposed and requires owner approval. Real settings-loader checks, explicit
  empty remap contexts, model-specific HIGH overrides and a final tool-registry
  dispatch guard correct the initial isolation claims. A separate human-run
  model-access check records one minimal request; auth-check stays quota-free.
  No model call was made; RUN-LOCK stays DRAFT.
- **Proposed live benchmark adapters.** Add isolated Codex CLI transport,
  durable receipts, exact-session fix-up, fake CLI tests and a quota-free dry
  self-test command. Antigravity remains UNVERIFIED and fails closed; the full
  live runner is not ready. Replace test reads of registered keys with
  synthetic metadata. No model call or registered benchmark run was made.
- **Benchmark harness: scoring and analysis (draft for review).** `benchmark/mechanisms-v1/harness/` adds the
  primary scoring and grade-merge code that the protocol requires before run 1, and the whole analysis plan:
  - the per-check merge of the two graders;
  - the mechanism score (N/A when no check is judged), coverage, errors, clarity and defects;
  - failed-run scores with E_fail(q) (undefined without a graded output);
  - ungraded outputs, listed and left out;
  - M(q, a) and the exact sign test with the 15-of-20 boundary, all in exact fractions;
  - every exploratory analysis and the agreement statistics, with their bootstrap intervals.

  One validator (`rubric_form.py`) defines a valid grader reply for both the grading runner and the scorer. That
  covers the evidence rules, conventional-configuration N/A, reply identity from the published mapping, and the
  section 6 attempts. A dated `RECORD.json` of every grading attempt and the run timing decides whether a result may
  carry the registered verdict. `agreement.py` is tested against published values.

  NumPy is required at the version RUN-LOCK.json pins (2.5.4); everything else is the standard library. The tests
  use synthetic data only. `RUN-LOCK.json` is a draft with the harness hashes. `AMENDMENTS.md` records the decided
  open points with honest labels, and `harness/OPEN-QUESTIONS.md` records the options that were considered. No
  question, key fact, check, prompt, rubric or protocol text changed, and nothing outside `benchmark/` changed
  except this file and `FILES.json`.
- **glTF export for offline renders (the one exception to the engine feature freeze).** `marty-solid export-gltf
  FILE.json NEW_DIR --engine-commit SHA` and `marty-turbofan --export-gltf NEW_DIR --engine-commit SHA` write the
  scene and its loop motion as glTF 2.0 binary (`.glb`): one node per part in the part hierarchy, meshes in metres
  (+Y up), simple PBR materials, the loop camera and still cameras, the studio's directional lights, and one
  translation and rotation key per frame for every moving node (default 30 fps). The sidecar manifest has the format
  of the Blender render path, `martygraphics.render-export/1`. The exporter runs only after the strict check passes,
  lives outside the engine library (library `MartySolidGLTF` in `Examples/Solid3D`) and changes no engine output. A
  test re-reads the gearbox export and matches every node to the engine's transform within 1e-5 m and 1e-5 rad; two
  exports are byte-identical. See [docs/GLTF-EXPORT.md](docs/GLTF-EXPORT.md).
- **Blender render path (`tools/render-blender/`).** Owner decision 2026-11-11: verify in MartyGraphics, render in
  Blender. `setup.sh` installs the official Blender 5.2.4 LTS Linux build in user space and checks its published
  SHA-256; `render.py` renders a `martygraphics.render-export/1` export (`.glb` + manifest) in Cycles with HDRI
  lighting, a studio or shadow-catcher backdrop, material presets, an export or auto-orbit camera, depth of field,
  motion blur, AgX, adaptive sampling and denoising, to a PNG sequence, a fast-start H.264 MP4 and a poster. It refuses
  an export whose `.glb` SHA-256, fps or frame count differs from the manifest, proves that imported and look-dev
  motion equal the glTF evaluation at every frame, labels every output with its provenance, and has an optional,
  read-only busy guard (lock file, process pattern or command; off unless configured) that keeps it from starting or
  continuing while the host is busy. `selftest.sh` checks the whole path on a 2:1 gear pair without an export.
- **v0.2 plan (docs only).** [docs/V0.2-PLAN.md](docs/V0.2-PLAN.md) ranks the engine changes that real authoring
  runs recorded as gaps (drone and aviation explainers, Part 107 Nights 1 and 2): a label size key, a transcript
  export, a feet display unit, declared phrase names, a pin closure check and three smaller items. Each item is its
  own pull request after the owner's go.
- **Looks and quality levels for the built-in renderer (pixels only).** `marty-solid render --look
  classic|studio|paper` and `MGSolidRenderer(document:look:)` choose how a solid is presented: `studio` is a graphite
  studio sweep with a pool of light under the subject, `paper` a near-white one; both make shadows land on a floor,
  keep the outline of dark parts and the form of white parts, and use a dithered backdrop that does not band.
  `classic` (the default when introduced) is the renderer as it was. `MGSolidQuality` (`interactive`, `balanced`,
  `still`) sets the cost of a frame through `MGStudioOptions(quality:)`; `still` equals `MGStudioOptions()`. The explainer view takes
  both (`MGExplainerController.solidLook`, `solidQuality`, default `balanced`: 16 shadow samples instead of 24). No
  check report or snapshot changes for any look (tested). The render `manifest.json` gains one member, `look` (the
  look the images were drawn with), so the four render goldens gain the line `"look" : "classic"` and nothing else. Design:
  [docs/VISUAL-STYLE.md](docs/VISUAL-STYLE.md); details: [docs/SOLID-3D.md](docs/SOLID-3D.md#looks-and-quality).
- **Transcript export (v0.2 G2).** `marty-solid transcript FILE.json [--strict]` and `MGTranscript` print every
  caption, every shown label, arrow and dimension text, and every board table, per beat, as plain reflowable text for
  screen readers, large text and a static equivalent ([docs/EXPLAINER.md](docs/EXPLAINER.md#transcript)). The format is
  the one the Part 107 course transcripts were written in by hand (`morrowdock-explainer-transcript` v1), so the
  engine now makes them. The document is checked first; a refused document prints its check report. Read-only: no
  check, report or render output changes. Golden transcripts for the five drone explainers, the jet-suit lesson and a
  board-only explainer. Closes the transcript workaround of a recorded course gap (no label size key).
- **Drone and aviation explainers (docs only, no engine change).** `docs/assets/drone-aviation` adds five hand-built
  explainers made with the engine as it is: quadcopter steering, payload position and centre of gravity, a brushless
  outrunner motor, a three-axis camera gimbal and a landing gear over-centre lock. Each folder holds the document, the exact brief, every attempt
  (39 in all: 14 refused, 2 of them deliberate negative controls), the strict check output, a story video and stills.
  `FACTS.md` lists every claim with a source and what the engine checked. Two independent fact checks (Sol and
  Gemini) found no wrong claim; all 16 fixes are applied to the captions, labels and `FACTS.md` (words only), with a
  new render of the story videos and of the stills whose words changed.
  `GAPS.md` lists what the frozen engine could not show (the helicopter swashplate topic was dropped), with exact
  refusal texts. `docs/SHOWCASE.md` has a new section. Golden check files for the eleven new JSON files.

### Fixed
- Native receipt reuse in `tools/validate_local.py` takes the covered packages from the repository (`.` and every
  other folder with a `Package.swift`, plus `tools/render-blender`) and the inputs their tests read from outside
  them (such as `Examples/Explainers`, `docs/fixtures` and `docs/assets`). The old fixed list named a nonexistent
  `Examples/UnitCircle` and missed Solid3D, Turbofan, Explainers, LessonDemo, KeySwitch3D, PathTrace and
  render-blender. A reused native receipt (`--native-receipt`) must name each present package with exit 0, and any
  changed, added or removed native file fails reuse. See [docs/LOCAL-VALIDATION.md](docs/LOCAL-VALIDATION.md).
- Native receipt reuse covers what it missed: every file of a folder that a Swift literal names, Markdown too; any
  top-level path a literal names, so `CHANGELOG.md` (a root test reads it) is now an input and editing it needs a new
  native receipt; custom target paths, resources and local dependencies that a package manifest names outside the
  package; and the tracked targets of covered symlinks. Swift sources, manifests and links are read from the two
  pinned commits, not the working tree, and renames (case-only ones too) count. A covered symlink or a manifest
  dependency that leaves the repository or names nothing refuses reuse. A receipt must name exactly the present
  packages, each with exit 0; `missing`, `unexpected` and `failed` entries are reported separately, and the refusal
  says how to make a new receipt. `.build` folders and the `vendor` and `third_party` roots are not packages. The new
  `tools/write_native_receipt.py` runs the Mac package commands with the same package discovery and writes the
  receipt outside a clean checkout.
- Native receipt reuse also reads `Package@swift-*.swift` manifests and the target of a `.swift` symlink, and refuses
  reuse when a submodule sits in a covered path or package. `tools/render-blender/selftest.sh` checks that
  `blender --version` is the pinned 5.2.4, even with `BLENDER` or `BLENDER_VERSION` set, and exits 127 without a
  Blender executable and 3 for another version.
- A symlinked package manifest is read in the link's package folder, and its target file is a native input. The
  native commands of every package, now including the showcase `--verify` and `--export` runs, are one table in
  `tools/validate_local.py` that the receipt writer runs and docs/VERIFY-ON-MAC.md quotes, checked by a test. The
  Blender self-test accepts only a "Blender 5.2.4" or "Blender 5.2.4 LTS" release line and exits 3 when
  `blender --version` fails.
- Native receipts are version 2: each package records the argv lists it ran next to its exit code, with a
  `commands_sha256` over them, and reuse is refused (as `commands`) when they differ from the current
  `PACKAGE_COMMANDS`, so an old build-only Showcase receipt no longer passes. Version 1 receipts are refused with a
  prompt to re-run the writer. Commands are argv lists throughout, so a package path with a space stays one argument.
- Changelog: there is one `[Unreleased]` section. The entries of a second, unbracketed `Unreleased` section moved
  into it under standard categories, with their text unchanged.
- Changelog correction: the "Looks and quality levels" entry under Added says `classic` (the default). Since "`studio`
  is the default look", the default is `studio`; pass `--look classic` (or `look: .classic`) for the classic look.
- Changelog correction: the v0.1.0 notes say hosted CI (`hygiene`, `macos`) gates every merge. That held at the
  release. Since "Faster CI that does not block merges", only the `hygiene` check and the
  `maintainer/local-validation` status are required; `macos` runs on every pull request but does not block a merge.
- Bound patch diagnostics, validate video text and full video and ML identifiers, and check template text and motion before preview. Template travel, visual duration and period are limited to 0.3–10 seconds, with holds up to 10 seconds.
- Keep scene diagnostics short and reserve line feeds for text items and narration.
- Bound stream buffers and preview validation work, guarantee forward progress, and restore the
  committed scene when restarting a stream. Require a minimum plot range span.
- Use map distance for hand-placed ML points and draw vector links only for positive cosine matches.
  Remove the chosen-token caption from temperature sweeps and refuse color metadata in pixel-value PNGs.
- Reduce programmatic MP4 export stalls under encoder buffer pressure with an
  eight-buffer pool and shorter, monotonic readiness and allocation timeouts.
- Format programmatic-video zero tick labels with a floating-point argument,
  avoiding format-type warnings and normalizing negative zero to `0`.
- Include measured code text and line highlights in shared preview/preflight bounds,
  so accepted layouts cannot draw code into the reserved caption band.
- Hide mutable movie encoder internals behind append/finish/cancel operations;
  the shared low-level writer requires an explicit experimental SPI import.
- **Story and loop videos carry colour tags.** The MP4 files are tagged sRGB with BT.709 primaries and matrix (they
  were untagged). A player that assumed a BT.709 transfer function and converted for the display showed the middle
  tones several levels off the stills; on the `studio` backdrop that was visible. The frames written are the same.
- **A part's own light still glows in `studio` and `paper`.** Their bloom starts above what a lit surface reaches
  (`MGSolidLook.bloomThreshold`), so emitters keep their coloured glow and white parts get no halo.

## v0.1.0 — 2026-11-11

The first tagged release. **Early preview:** the API and the JSON formats can still change. Swift 6, macOS 14+ and
iOS 17+, no external packages. Every change in full: [docs/HISTORY.md](docs/HISTORY.md).

### What it does

- **Kinematically checked 3D mechanism explainers.** A Foundation-only solid kernel (extrude, revolve, tube, involute
  spur and ring gears, blades and blade rows, capped partial revolves) and assemblies with revolute and prismatic
  joints and gear meshes, solved from one input. A closed-key JSON format (assembly v1 and v2) refuses a wrong
  document with one stable reason and the part, for example `constraint.gearMesh.phase` on `ring1`
  ([reason catalog](docs/REASONS.md)). v2 adds section cuts, see-through parts, labels, arrows and measured
  dimensions, reusable components and a facts table: a caption takes its numbers from the solved values.
- **Explainer documents.** One document drives a 2D board, a 3D solid or both on one beat timeline, with one legend
  that counts only what the learner was shown ([docs/EXPLAINER.md](docs/EXPLAINER.md)).
- **A strict check made for AI authors.** `--strict` refuses labels and arrows that a step does not show, gravity and
  dimension claims that motion can break (with proven bounds), and text numbers that the engine did not compute.
  Reports give exact, validated repairs.
- **`marty-solid`** (`Examples/Solid3D`): `check` prints the JSON report; `render` writes stills, a loop, a story
  video and a manifest with digests.
- **2D scenes and lessons.** Validated v1 scenes for SwiftUI diagrams, plots, arrays and trees, with templates,
  patches and streaming; beat-by-beat lessons with saved state ([docs/LESSONS.md](docs/LESSONS.md)).
- **Also:** `MartyGraphicsPathTracer` (Metal path tracing), 3D inspection hooks, `marty-scene-validate` and the
  `Examples/`. At release, both `hygiene` and `macos` were required.

### Shown with real output

- A schematic two-spool turbofan cutaway from 38 lines of example JSON, written directly in the format, not from a
  prompt ([docs/assets/turbofan](docs/assets/turbofan)).
- A robot-joint gearbox from a prompt: Claude Haiku 5.5 wrote it, the engine refused try 1
  (`constraint.gearMesh.phase`: 20 + 56 does not divide by 3) and accepted try 2
  ([docs/assets/from-a-prompt/robot-joint](docs/assets/from-a-prompt/robot-joint)).
- An AI-written jet-suit lesson (Claude Opus 5.5 through Marty), shown unedited beside an independent fact check that
  found 1 wrong sentence and 12 corrections ([docs/SHOWCASE.md](docs/SHOWCASE.md)).

### Next: a blind benchmark

[benchmark/mechanisms-v1](benchmark/mechanisms-v1/README.md) pre-registers a comparison of MartyGraphics through Marty
against the same model writing three.js directly, on 20 mechanism questions. It is design only and not run; there is
no result yet.

### Limits

- Not checked: the meaning of words, strength, load, wear, friction, air or gas flow, forces other than the gravity
  direction, and collisions. Gear contact is checked in 2D at sampled angles. The only linkage is the slider-crank;
  there are no helical or bevel gears, belts or cams ([docs/SOLID-3D.md](docs/SOLID-3D.md#limits-1)).
- "Solved" in a legend means a ratio computed from the model's own joints and drives, not a fact about the real object.
- Reliability is not good enough yet. In a 50-question development test, Claude Haiku 5.5 got all 40 in-scope
  questions accepted within three repairs, but only 29 of 40 were fully correct in mechanics.
- The renderers need Apple frameworks. Windows, Linux and browser builds are not supported.
- Parses, reports, cameras, layout and snapshots are byte-identical across processes; 3D pixels are not (at most
  5.02 % of the pixels in a still differed, measured 2026-11-10).
- The remote Swift Package Manager install is checked after tagging ([docs/DISTRIBUTION.md](docs/DISTRIBUTION.md)).

### How it was made

AI agents (mainly Claude Opus 5.5) wrote the code and the docs under the direction of Collin Craig. After the first
import commits, changes went through pull requests with recorded local checks and independent reviews by other AI
models. The fact checks are AI model checks with web access, not an engineer's review. The
showcase runs were picked after grading from the runs that passed, and the 50-question set was used to
tune the engine, so its results are not held-out evidence.

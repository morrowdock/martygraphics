# MartyGraphics web renderer (prototype)

**Status: prototype, not supported.** This package explores step 4 of the
[portability proposal](../../docs/PORTABILITY-PROPOSAL.md): a browser renderer that
consumes the same versioned 2D scene protocol (v1) and fixture corpus as Swift. It
claims no browser, Windows or Linux support for MartyGraphics. Swift's
`MGParser.scene(data:)` remains the authority for acceptance, and
`MGCanvasRenderer` remains the reference drawing.

It is a TypeScript port of the 2D scene path:

| Swift source (baseline `5e4952e`) | Port | Scope |
| --- | --- | --- |
| [MGParser.swift](../../Sources/MartyGraphics/MGParser.swift), [MGModel.swift](../../Sources/MartyGraphics/MGModel.swift) | `src/parser.ts`, `src/primitives.ts`, `src/json.ts`, `src/model.ts` | Closed keys, limits, ranges, text rules, placeholders, references, cumulative step edits, wire form, reason codes for the historical corpus |
| [MGTemplates.swift](../../Sources/MartyGraphics/MGTemplates.swift), [MGGraphPack.swift](../../Sources/MartyGraphics/MGGraphPack.swift) | `src/templates*.ts`, `src/pack-graphs.ts` | Parameter validation; `bst` and `two_pointers` (core); `shortest_path` (opt-in `graphs` pack) |
| [MGPatch.swift](../../Sources/MartyGraphics/MGPatch.swift) | `src/patch.ts` | Patch parsing, revisions, whole-scene revalidation |
| [MGTimeline.swift](../../Sources/MartyGraphics/MGTimeline.swift) | `src/timeline.ts`, `src/frame.ts` | Step visibility and edits, `move` motion, settled frame of a step |
| [MGLayout.swift](../../Sources/MartyGraphics/MGLayout.swift), [MGTheme.swift](../../Sources/MartyGraphics/MGTheme.swift), [MGPhysics.swift](../../Sources/MartyGraphics/MGPhysics.swift) | `src/layout.ts`, `src/theme.ts`, `src/format.ts` | Viewport, footprints, label placement, board theme, number format |
| [MGCanvasRenderer.swift](../../Sources/MartyGraphics/MGCanvasRenderer.swift) | `src/renderer.ts`, `src/gfx.ts`, `src/focus-ring.ts` | The original 19 2D kinds, focus ring, labels; emphasis rings, markers and table emphasis as API inputs; the design v2 focus, its ring draw-on and the board scope chip |
| [MGFrameGrid.swift](../../Sources/MartyGraphics/MGFrameGrid.swift), [MGScopeChipFit.swift](../../Sources/MartyGraphics/MGScopeChipFit.swift), [MGBoardExport.swift](../../Sources/MartyGraphics/MGBoardExport.swift) | `src/frame-grid.ts`, `src/chrome.ts`, `src/export.ts` | Design v2 safe area and type table; the scope chip fit; a board export's title, scope chip and step caption bar (`--preset`) |
| [SceneValidator.swift](../SceneValidator/Sources/SceneValidatorCore/SceneValidator.swift) | `src/validator.ts` | The 16 KiB raw bound (`input.too-large`) before the parser |

No runtime dependencies. TypeScript and Playwright are dev dependencies; PNG output
uses Playwright's headless Chromium with audio muted.

## Quick start

```sh
cd tools/web-renderer
npm ci
npx playwright install chromium   # needed to render PNGs, not for --check
npm run build
node render.mjs ../../Examples/Showcase/Sources/MartyShowcase/Scenes/handoff.json --step last --out handoff.png
node render.mjs ../../docs/fixtures/v1/shortest-path.scene.json --pack graphs --all-steps --size 1080x1920 --scale 2 --out frames/route.png
node render.mjs ../../docs/fixtures/v1/highlight-cycle.scene.json --check   # {"status":"invalid","reason":"highlight.cycle"}, exit 1
node render.mjs ../../Examples/Showcase/Sources/MartyShowcase/Scenes/tree.json --step 2 --theme paper --preset shorts --out tree-shorts.png
```

`node render.mjs SCENE.json [options]` checks the scene against the prototype grammar in Node first. A refused scene prints `{"status":"invalid","reason":…}`, exits 1 and
writes nothing. Options:

| Option | Meaning |
| --- | --- |
| `--step N` / `--step last` | Step to show, 0-based. Default: the start step (0 unless a patch jumped). |
| `--all-steps` | One PNG per step: `OUT-step<N>.png`. |
| `--time T` | Seconds of motion and pulse time (default 0). The Swift stills use 1. |
| `--size WxH` | Output pixels (default `1920x1080`; `1080x1920` for portrait). |
| `--scale S` | Device pixels per point (default 1). The board is laid out at W/S × H/S points, as SwiftUI lays out a view of that size. Use 2 or 3 for video frames, so labels keep their point size. |
| `--pack graphs` | Enable the opt-in graph pack, as Showcase does. |
| `--patch FILE` | Apply a v1 patch first (repeatable, in order). |
| `--theme NAME` | `classic` (default), or the design v2 `studio` or `paper`. |
| `--preset NAME` | Frame the step as a board export (`MGBoardExport`): `shorts` (1080×1920), `x` (1080×1080) or `lesson` (1920×1080), with the title, the scope chip and, with captions, the step caption bar. Sets the size at one pixel per point; not with `--size` or `--scale`. The theme defaults to `studio`, as Swift's export does. |
| `--captions` / `--no-captions` | Burn the step caption into the export, or leave it out. Default: on for `shorts` only, as Swift. |
| `--check` | Validate only and print the outcome. |

A frame is the settled state of a step, as `MartyGraphicsView` shows it once its
transitions end: step edits and visibility from `MGTimeline.items`, motion at
`--time` from `MGTimeline.frame`, the step camera (else the scene camera), the step
focus ring, and no draw-on in progress.

## Design v2 chrome (Studio and Paper)

The opt-in `studio` and `paper` themes draw the design v2 frame parts that Swift draws:

- **Board scope chip** (`MGCanvasRenderer.drawScopeChip`): when the scene simplifies or samples
  (a `bst` template: "Simplified · binary search tree"; a plot: "Sampled · supplied points"),
  a pill in the board's safe area, at its left in 9:16 and at its right otherwise. The icon,
  then the kind in Bricolage Grotesque 600 and " · detail" in DM Mono, fitted to the band by
  the `MGScopeChipFit` rule: 16 u side padding, then 8 u, then the detail shortened with "…",
  then the detail and the icon left out, and the kind clipped only as a last resort. The 2 u
  outline stays inside the safe area. Labels keep 25 u clear of it. A render input's `scope`
  overrides the text; an empty string hides the chip.
- **Board export** (`--preset`, `MGBoardExport.layout` and `frame`): the title (Bricolage 700
  at the `title` size, up to 2 lines in 9:16 and 1 line otherwise), the scope chip under the
  title in 9:16 and right of it otherwise, the board fitted between the title and the caption
  bar, and the caption bar at the bottom of the safe area: the step badge (`3/4`), one tick
  per step (done and current in `ink`, the rest in `rule`), the "MartyGraphics" wordmark and
  the step's `say` text in Bricolage 500 at 40 u. Shorts also keep clear of the platform's
  action rail. Nothing is drawn outside the safe area.

Every length comes from the shared grid (`MGFrameGrid`, `src/frame-grid.ts`). The chip fit,
the chip's place in its band, the caption bar's parts and the export layout are pure functions,
checked on both sides against one fixture, [parity/chrome.json](parity/chrome.json):
`FrameChromeTests.swift` (Foundation only, so it runs on Linux too) and `BoardExportTests.swift`
read it, and so do `test/chrome.unit.test.mjs` and `test/chrome.render.test.mjs`.

**Fonts.** Bricolage Grotesque and DM Mono are SIL OFL 1.1 fonts, which allows bundling them.
`web/render.html` loads the files the Swift package already ships
(`Sources/MartyGraphics/Resources`, 408 KB and 50 KB, with their licence texts), so this
package adds no copy. Text is placed with their hhea metrics (Bricolage 930 / −270, DM Mono
992 / −310 per 1000). A host page that uses `dist/browser.js` declares the two families itself.
Where a face does not load, the documented fallbacks draw instead: SF Pro, then the system UI
font; SF Mono, then the system monospace. The classic theme keeps the system font stack.

Limits: lines break after spaces and at line feeds (CoreText also breaks after hyphens); the
pills and the bar have circular corners where SwiftUI's default style is continuous; the alpha
presets (`shorts-alpha`, `lesson-alpha`) are not ported. Swift still renders the reference
frames: compare a web export with a Swift export of the same scene before you rely on it.

## Design v2 marks and text (Studio and Paper)

In the `studio` and `paper` themes the board draws its marks and text as the Swift board's v2
branches do (`MGCanvasRenderer`). The classic theme keeps its look; the snapshot tests check it.

- **Text** (`boardFont`): Bricolage Grotesque, or DM Mono for code, at the source size × 2 u,
  rounded: 28 px item text and 36 px node names at u = 1. Labels use the label size (38 px in
  16:9 at 1080 px), and plot range ticks DM Mono at max(label floor, 14 × the label scale). Item
  text and code are `ink`, not the item's hue. Labels keep 12 u clear of text and plots.
- **Marks:** no glow anywhere. Nodes are `objectFill` with their hue as the outline. Bodies are
  their hue at 25 % with a 4 u blue outline. Inclines and pulleys have a flat 22 % fill, and
  bars a flat fill. A highlight draws nothing of its own: its target takes the focus treatment
  (`resolvedFocus`: the last highlight's target, else the step's focus).
- **Plots:** no panel fill, border or glow; grid lines on the half-pixel grid in `line`; the
  first plot in draw order is the blue series, 2.8 u wide; the x ticks sit 16 u below the frame
  and the y origin tick 8 u further left, or is left out when both ranges start at 0; the axis
  names sit 44 u below.

The native↔web frame-parity harness ([tools/parity](../parity/README.md))
compares these frames with native frames from the Mac mini. All 8 cases pass with this port;
the first baseline, before it, failed all 8.

## Item kinds

The original 19 kinds are drawn in 2D, plus the 3D-only checks (`dir` vectors, 3D kinds) in the
validator. The Swift captures in [docs/assets/native](../../docs/assets/native/provenance.json)
show only some kinds. The geometry of the others is ported line by line from
`MGCanvasRenderer.swift` but has no pixel evidence:

| Kind | Drawn | Checked against a Swift capture |
| --- | --- | --- |
| `node`, `edge` (plain, directed, labelled), `highlight` | yes | yes: tree, handoff, shortest-path, overview |
| `array` (cells, marked, pointers, label) | yes | yes: shortest-path; two-pointers outside tolerance |
| `text` label and callout | yes | yes: motion; two-pointers callout outside tolerance |
| `plot` | yes | yes: function |
| `bars` | yes | yes: counts |
| `path` (dashed), `body` (ball, `move` motion) | yes | yes: motion and all 32 motion GIF frames |
| `text` title and code, `body` box with angle | yes | no |
| `incline`, `line` (solid, dashed, ground hatch), `vector` (fan-out, shaft start at body edge) | yes | no |
| `axes`, `spring`, `pulley`, `rope`, `orbit` | yes | no |
| `table` (header, marked, caption, empty-table skip), `region` | yes | no |

Not ported: drawing 3D scenes (`dim: 3d` validates, then the CLI refuses with
`render.3d.unsupported`), the opt-in programmatic `layer2d` video, transitions
between steps (`MGTimeline.blend`, camera interpolation; draw-on progress exists as
the `appear` input), lessons, statement streams and explainers (separate protocols),
the opt-in geometry pack (`rotate2d`) and host-registered packs.

## Scope on main at `f614641`

| Feature | Prototype behavior |
| --- | --- |
| `text` with `style: "math"` | Refuses with `web.unsupported.text.math`, including when a step or patch changes the style. |
| Learner sliders | Refuses the `sliders` scene key with `web.unsupported.sliders`. |
| Expression graphs and readouts | Refuses `func` with `web.unsupported.func`, including its readouts and the `func.empty` nonzero visible segment rule. The existing sampled `plot` remains supported. |
| Vector fields and parametric or polar curves | Refuses `field` and `curve` with `web.unsupported.field` and `web.unsupported.curve`. |
| Audio graph playback and caption export | Outside the settled, muted PNG renderer. |
| Accessibility text (`alt`) | Refused at the scene and step level. |
| Text validation and repeated object keys | Main's line-feed and separator rules, post-fill length limit, and `scene.key.duplicate.<path>` are enforced. Graph readout placeholders remain unsupported. |
| Drawing | Draws as engine `5e4952e`, with the design v2 marks and text of main in Studio and Paper. Label leaders and their placement rule, new arrowheads and dash phase, whole-point label sizes, and the new draw-on pop are not ported, so frames differ from main. |

The historical tests require a Git checkout containing `5e4952e` to read the matching Swift
fixture sources. Parser agreement is scoped to the cases below. Main also sanitizes unknown-key
reason segments. The prototype retains its baseline reason formatting for those keys.

## Parity

### Accept, reject and reason codes

The corpus (`test/corpus.mjs`) has 249 inputs. None of the comparisons below ran Swift
for this change: the Swift side is either a recorded result or an expectation read from
the Swift sources.

| Comparison | Inputs | Result |
| --- | --- | --- |
| Recorded Swift results: the 40-input `marty-scene-validate` run transcribed from `SWIFT-PARITY.md` and `swift-cases.json` on `feat/scene-v1-json-schema` (`8882d38`), not re-run here | 40 | 40 identical |
| Expectations from Swift test sources (the title line-feed expectation was updated from main): reasons asserted by `ParserRegressionTests` (160) and `TemplateExtensionTests` (24), and the `MGFixtures` (6) and `RegressionFixtures` (9) scenes the Swift tests parse | 199 | 199 identical |
| Swift source reading only (no recorded result, no test): four text-rule cases, non-finite literal, five unknown keys, and refusal of a plot span under 1e-6 | 7 | port follows the source for these cases |
| Main's Python preflight (`tools/scene_v1_check.py`, `f614641`), verdicts captured in `test/expected/python-checker.json` | 249 | 229 identical, 20 differ |
| The 20 differences: Python defers 7 templates the port expands and refuses, and 13 cases agree on refusal but use different codes | 20 | zero Python refusals are accepted by the port in this corpus |
| Historical fixture, Showcase, schema-branch and byte-boundary subset | 43 | 43 identical to Python |
| Computed values pinned by Swift tests or printed in the Swift captures: Dijkstra narration, what-if patches and revisions, step playback, the caption and step count of all seven Showcase cards | `test/engine.unit.test.mjs` | all identical; final distances also match a Bellman-Ford oracle on 60 seeded random graphs |

Python uses coarser reasons in some cases (`steps` where Swift says
`step.unknown.wait`) and defers template expansion. The comparison cases and their expected
differences are in `test/parser-python.unit.test.mjs`. Main and the prototype both refuse
duplicate scene keys with `scene.key.duplicate.<path>`. The prototype reports a UTF-8
byte-order mark as `json`.

### Pixels and layout against the Swift captures

The November 6 native captures were produced at engine commit
`9b4ba89780af54d7de7f7e4fd209625a2db24f33` ([provenance](../../docs/assets/native/provenance.json)).
The measured frames are the seven Showcase stills (760×440 boards, last step, t = 1 s), every
frame of the three Showcase GIFs (two-pointers and shortest-path: one per step; motion:
32 frames at t = n/8 s) and the seven 500×270 boards of `overview.png`. Each board is
located from the background colour alone and compared with this renderer's frame of the
same scene, step, time and size.

One function measures a frame and one rule judges it: `measureFrame` and `verdict` in
`web/pixels.js`. The parity report (`scripts/parity-native.mjs`), the contact sheet
(`scripts/contact-sheet.mjs`) and `test/parity-metric.render.test.mjs` all call them.

Tolerance (`TOLERANCE` in `web/pixels.js`): mean absolute RGB error ≤ 6 of 255; drawn
content within 2 px both ways (recall and precision ≥ 0.95); ≥ 90% of judged edge tiles
(32×32, matched over ±6 px) aligned within 2 px; and every judged tile's best match
scores at least 0.85. The match score is the share of the Swift tile's edge pixels that
have an edge pixel in the web tile within 1 px, at the best shift. A tile counts as
aligned only if its shift is ≤ 2 px and its score is ≥ 0.85. Tiles on the dashed focus
ring are reported apart and not judged (see the dash note below). A frame with no judged
tiles, or with no drawn content on either side, fails. A first per-colour centroid
criterion was dropped after the first run: colours shared by text, dashes and shapes
moved by font and dash differences, not geometry.

| Reference | Frames | Within tolerance | Worst MAE | Worst recall / precision (2 px) | Worst share of tiles within 2 px | Lowest tile score |
| --- | ---: | ---: | ---: | --- | ---: | ---: |
| `tree.png`, `handoff.png`, `function.png`, `counts.png`, `motion.png`, `shortest-path.png` | 6 | 6 | 1.35 | 0.9999 / 0.9993 | 1.00 | 0.95 |
| `two-pointers.png` | 1 | 0 | 1.11 | 0.997 / 0.9999 | 0.89 | 0.89 |
| `two-pointers.gif` | 4 | 0 | 1.69 | 0.997 / 0.9999 | 0.89 | 0.89 |
| `shortest-path.gif` | 8 | 8 | 1.95 | 1.00 / 1.00 | 1.00 | 0.89 |
| `motion.gif` | 32 | 32 | 1.12 | 1.00 / 0.9993 | 1.00 | 1.00 |
| `overview.png` (500×270) | 7 | 7 | 2.04 | 0.9935 / 0.9984 | 1.00 | 0.89 |
| **All** | **58** | **53** | | | | |

The five misses are one item: the two-pointers callout. Its width follows the measured
text, and "target 14" is 65 pt wide in SF Pro Semibold but 60 pt in Segoe UI Semibold,
so the box edges sit 2.5 pt inside the Swift ones. Label placement matches even on the
crowded 500×270 boards. Node, cell, bar and curve positions agree to within a pixel.
This is tolerance-level agreement on these references, not pixel parity.

Negative controls (`scripts/parity-cases.mjs`) are valid scenes rendered wrong on
purpose and compared with the unchanged Swift capture. Both must fail, and do:

| Control | MAE | Recall / precision | Tiles within 2 px | Lowest tile score | Verdict |
| --- | ---: | --- | ---: | ---: | --- |
| `motion.png` without the small "B" text item | 0.53 | 0.975 / 1.00 | 0.91 | 0.00 | fail |
| `handoff.png` with the label "Queue" changed to "Store" | 1.10 | 1.00 / 1.00 | 0.97 | 0.81 | fail |

Both controls pass every other check: only the tile score catches them. The margins are
thin. The lowest tile score on a frame that passes is 0.89 (SF Pro against Segoe UI
text), and the changed label scores 0.81, either side of the 0.85 floor.

What the metric can detect, on these references:

- An item moved by more than 2 px, where its tile has edge structure.
- A missing item or glyph that holds more than 15% of the edge pixels of a judged tile
  (a 32×32 tile with at least 24 strong edge pixels in the Swift capture): the "B"
  control.
- Different text of similar size and position, when the glyph shapes differ enough
  (the "Queue"/"Store" control, by a small margin).
- Large added, missing or recoloured areas, through recall, precision and mean error.

What it cannot detect:

- Small content added to the web frame only. Tiles are cut from the Swift capture, so
  extra content shows up only through precision and mean error.
- Changes inside flat fills or smooth gradients (tiles with too few edges are skipped),
  colour or opacity changes below the mean-error tolerance, and anything on the
  excluded focus-ring band.
- A one-character change between similar glyphs: font differences already lower text
  tiles to about 0.89, so the floor cannot be raised much further.
- Kinds, scales, cameras and steps with no Swift capture (see "Item kinds").

Evidence: [native-parity.json](parity/native-parity.json) (every metric per frame, the
negative controls and the verdict reasons),
[contact-sheet-parity.png](https://raw.githubusercontent.com/morrowdock/martygraphics/8d1ab5e7982e059f1f675514968a5c732a1f7e6c/tools/web-renderer/parity/contact-sheet-parity.png) (Swift | web | difference ×4
for 30 reference frames: every still and overview board, every two-pointers and
shortest-path GIF frame, and four motion GIF frames, each with the report's verdict and
both the judged and the excluded focus-ring tile scores),
[contact-sheet-gallery.png](https://raw.githubusercontent.com/morrowdock/martygraphics/8d1ab5e7982e059f1f675514968a5c732a1f7e6c/tools/web-renderer/parity/contact-sheet-gallery.png) (every other fixture
frame, all steps, and the refused inputs with reasons) and
[shadow-calibration.json](parity/shadow-calibration.json) (the blur sweep over the 14
PNG boards, keyed by frame). Regenerate with `npm run parity`,
`node scripts/parity-native.mjs --calibrate` and `npm run contact-sheet` (full-size
frames go to `out/`). The evidence images and snapshots come from Windows with
Playwright's Chromium only.

## Known gaps and uncertain geometry

- **Two-pointers callout.** Its narrower browser text puts the still and four GIF frames outside the measured tolerance.
- **Fonts.** Swift draws SF Pro, SF Pro Rounded and SF Mono. The browser uses its font
  stack: Segoe UI and Consolas on Windows; macOS Chromium should pick the SF faces
  (not verified). Widths come from the browser font, so labels and callouts can be a
  few points narrower and placement can shift. Line boxes use SF Pro's vertical metrics
  (1.193 em) rounded up to the pixel grid, as the captures show: a 13 pt label box is
  24 pt tall.
- **Dashed rounded rectangles.** SwiftUI's `Path(roundedRect:)` starts at (maxX, midY), runs
  clockwise and has continuous corners by default (Apple's `init(roundedRect:cornerRadius:style:)`
  documentation; the dash phase of the native captures' focus ring fits that start within 0.25 px).
  The classic dashed focus ring here still uses the canvas `roundRect`, which starts at the
  top-left corner and has circular corners, so its dash phase differs from Swift by 1–3 px along
  some sides (as few as 32% of ring tiles align within 2 px on the overview function board).
  The v2 focus ring traces SwiftUI's start and direction (`src/focus-ring.ts`), so its draw-on
  matches Swift's `trimmedPath`. It keeps circular corners, which moves a draw-on tip on a straight
  side by under 0.3 u.
- **Glow.** SwiftUI shadow filters become canvas shadows with blur = 2 × radius
  (sigma = radius). The sweep of 0–2.5 against the 14 PNG boards (seven stills, seven
  overview boards) put the lowest mean error at 2. A `shadowBlurPerRadius` override in
  a render request applies to that render only.
  The exact Core Graphics kernel is not ported.
- **Gradients and anti-aliasing** differ slightly in intensity (bar and ball fills).
  Tiles inside smooth fills carry no position information and are not judged.
- **Not verified against Swift pixels:** the kinds marked "no" above, `--scale` other
  than 1, cameras and zoom, emphasis rings, markers and table emphasis.
- **Validation details.** Main and the prototype check literal `<` and `>` even when
  a combining mark follows. Code text permits comparisons and rejects tag-like markup.
  Canonical sizes spell numbers as Python does. Grapheme counts come from ICU
  (`Intl.Segmenter`), so they can differ from Swift.
- **Ordering.** Items of one layer keep scene order, which assumes Swift's sort is
  stable (true of its current implementation, not promised by the API). Rectangles
  that only touch do not count as overlapping during label placement.

## How Studio could use it

- **Previews and stills without a Mac:** validate supported scenes with the prototype, then render every step to PNG (`--all-steps`) for storyboards,
  thumbnails or review sheets. Use `--size 1080x1920 --scale 2` (or
  `1920x1080 --scale 2`) for video-sized frames.
- **Motion:** `move` animations are pure functions of time. Render `--time` samples
  (for example 30 per second) and assemble them with an encoder Studio already runs.
- **Framed stills:** `--theme studio --preset shorts` (or `lesson`, `x`) renders a step
  as a board export with its title, scope chip and caption bar, for storyboards and review
  sheets.
- **In a page:** `dist/browser.js` exports `render(canvas, request)`, which validates
  and draws one frame (with `preset`, an export frame). Parsing alone (`parseSceneBytes`,
  `checkSceneBytes`, `applyPatch`) runs in Node without a browser.
- **Limits:** treat the output as a preview. Anything published as MartyGraphics output
  should still be rendered and checked natively ([VERIFY-ON-MAC](../../docs/VERIFY-ON-MAC.md)).
  Snapshot PNGs are specific to the platform's fonts: run `npm run update-snapshots`
  once on a new platform and review the images.

## Tests

`npm test` builds and runs all 670 tests:

| File | Tests | What |
| --- | ---: | --- |
| `test/parser-swift.unit.test.mjs` | 248 | Every corpus input with a Swift expectation: 40 recorded results, 199 from the Swift test sources, 7 from reading the source |
| `test/parser-python.unit.test.mjs` | 252 | Python preflight verdicts captured in `test/expected/python-checker.json`; each of the 20 documented differences must give the Swift expectation |
| `test/engine.unit.test.mjs` | 20 | Number format, JSON front door, step playback, template narration, patches, wire round trip, Dijkstra oracle, a refused render keeps the shadow calibration, explicit refusals for current scene features |
| `test/render-snapshot.render.test.mjs` | 88 | 86 frames against `test/snapshots` thumbnails (4× reduced; ≤ 0.5% of pixels may change by more than 16) |
| `test/cli.render.test.mjs` | 7 | Sizes, scale, all steps, packs, patches, themes and export presets, fail-closed refusals, usage errors |
| `test/parity-metric.render.test.mjs` | 7 | The shared parity metric: unchanged scenes pass, both negative controls fail, missing evidence fails, a shadow override lasts one render |
| `test/design-v2.unit.test.mjs` | 8 | The shared frame grid, glyph set and focus frame table; the ring draw-on's start and tips (`parity/focus-motion.json`); focus dimming and colours; v2 text sizes and faces; the line and object fill tokens |
| `test/design-v2.render.test.mjs` | 7 | The v2 focus in a real canvas: ring colours, the draw-on from mid-right up to its tip, the plot ring, the old ring's fade, a focused vector |
| `test/chrome.unit.test.mjs` | 7 | The chip fit, the chip's frame, the caption bar and the export layout against `parity/chrome.json`; presets, scope text, line wrapping |
| `test/chrome.render.test.mjs` | 16 | The fonts load; Studio and Paper exports (title, chip, bar, one tick per step, nothing outside the safe area); the board chip's place; a long scope in a 170 × 278 pane; refused export requests |
| `test/v2-marks.render.test.mjs` | 10 | The v2 marks in Studio and Paper: node fill, body fill and outline, ink text, a plot with no panel and a blue series, a highlight shown through the focus ring |

`npm run test:unit` skips the browser. After a renderer change, `npm run update-snapshots`
rewrites the thumbnails for review. `npm run python-results` recaptures the Python
verdicts against the repository checker, recording the main commit when the checker inputs
match `origin/main`. To compare a different checkout, set `MG_SCENE_CHECKER` to its
`tools/scene_v1_check.py`. The schema-branch inputs copied into the corpus are
listed in [test/corpus/schema-branch/PROVENANCE.md](test/corpus/schema-branch/PROVENANCE.md).

Evidence in this directory was produced on Windows 11 with Node 24, Playwright 1.65.1
(Chromium 159.0.8154.6 headless shell) and Python 3.13.14.

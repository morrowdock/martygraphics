# Native↔web frame parity

This harness compares the pixels of native frames from `MGCanvasRenderer` (Swift) with frames from the web
prototype (`tools/web-renderer`) for the same scene, step, time, theme and focus motion. The design v2 checks that
existed before it compare tokens and frame tables only (`tools/tests/test_design_v2_parity.py`,
`tools/web-renderer/parity/focus-motion.json`). This harness compares drawn frames.

It does not claim pixel parity. A pass means that the frames agree within the tolerance below. The tolerance was
calibrated on real Swift captures.

## What it compares

[cases.json](cases.json) has 8 cases at 1920 × 1080 px, scale 1 (u = 1). Both halves read it.

| Case | Scene | Step | Theme | Focus motion |
| --- | --- | ---: | --- | --- |
| `handoff-studio-settled` | Showcase `handoff` (node, edge, highlight) | 1 | Studio | settled |
| `handoff-paper-settled` | `handoff` | 1 | Paper | settled |
| `handoff-studio-drawon-f41` | `handoff` | 1 | Studio | f41: the ring is half drawn on |
| `tree-paper-drawon-f41` | Showcase `tree` (`bst` template) | 2 | Paper | f41 |
| `function-studio-reduce-f3` | Showcase `function` (plot ring) | 0 | Studio | Reduce Motion f3: the 6-frame crossfade at 50% |
| `function-paper-settled` | `function` | 0 | Paper | settled |
| `motion-paper-reduce-f3` | Showcase `motion` (ball, path, text), t = 1 s | 0 | Paper | Reduce Motion f3 |
| `motion-studio-settled` | `motion`, t = 1 s | 0 | Studio | settled |

Each frame is the board as `MartyGraphicsView` draws it. It uses `MGTimeline.items` of the step at `time` and the
step camera (else the scene camera), fitted to the whole canvas. The focus motion is
`MGFocusMotion.at(frame / 30, reduceMotion:)`, or `focusMotionAt` on the web. Both sides compute the motion from the
same frame number.

**Masks.** The native board draws a scope chip for `bst` and plot scenes, and so does the web prototype since
`feat/web-v2-chrome`. The chip stays masked for now. Its kind word is a few pixels narrower on the web, so the tree
case fails with the chip compared (see "After web v2" in [BASELINE-2026-12-01.md](BASELINE-2026-12-01.md)). Only that
chip is masked, and only on the three cases that have one. The native board path draws no title and no caption bar, so
nothing else is masked.

| Mask | Rectangle (x, y, w, h) | Cases | Share of frame |
| --- | --- | --- | ---: |
| `chip` | 1041, 64, 783, 60 | `tree-paper-drawon-f41`, `function-studio-reduce-f3`, `function-paper-settled` | 2.3% |

At u = 1 the chip is 56 px tall (1.85 × the 30 px caption). It sits at y 65, right-aligned 1 px inside the safe
area, and has a 2 u outline. Its width follows its text: on the tree frame the native chip is about 4 px wider than
the web chip. A chip wider than the band shows as a failure left of the band.

**What a pass does not establish.** A pass says nothing about pixels inside the band:

- It does not establish that the chip matches.
- In `tree-paper-drawon-f41` the band covers the top of the root node "12" and its outline (2761 drawn px in the web
  frame, x 1238–1360, y 82–123). A missing or recoloured upper part of that node is not detected. The rest of the
  node, its edges and its label are compared.
- The function frames draw nothing else in the band.
- Label placement that the chip pushes is compared, because the labels lie outside the band.

The report repeats this statement and gives `hidden_px` for each case: the drawn pixels under a mask in either frame.
The residual search only takes unmasked pixels as match candidates, in both directions. A pixel beside the band
therefore cannot match a colour inside it. Remove the mask and recalibrate once the chip's text width matches.

## Run it

### Web half (StarkPC or any machine with Node 20+)

```sh
cd tools/web-renderer && npm ci && npm run build && cd ../..
node tools/parity/render_web.mjs                                  # tools/parity/out/web/<id>.png, controls/, manifest.json
python3 tools/parity/compare.py --controls --web tools/parity/out/web
```

`render_web.mjs` uses the web renderer's headless Chromium session (`scripts/browser.mjs`: `--mute-audio`, sRGB,
no LCD text, no network). It uses `tools/web-renderer` in read-only mode. The manifest records the commit, the
platform, Node, the Chromium version and the SHA-256 of each PNG. Two runs on the same machine give byte-identical
PNGs.

### Native half (macOS, on the Mac mini)

From a clean checkout of the same commit:

```sh
MG_PARITY_OUT="$PWD/tools/parity/out/native" MG_PARITY_COMMIT="$(git rev-parse HEAD)" \
  swift test --filter NativeWebParityFrameTests
```

[NativeWebParityFrameTests.swift](../../Tests/MartyGraphicsTests/NativeWebParityFrameTests.swift) writes
`<id>.png` (8-bit sRGB) and `manifest.json` to `MG_PARITY_OUT`. If `MG_PARITY_OUT` is not set, the test skips and
writes nothing, so CI and a plain `swift test` are not affected. Copy `tools/parity/out/native/` to the machine that
has the web frames.

### Compare

```sh
python3 -m pip install numpy pillow    # the comparison needs both; the case-file tests do not
python3 tools/parity/compare.py --native tools/parity/out/native --web tools/parity/out/web
```

This command writes `tools/parity/out/report/report.md`, `result.json` and one `<id>-diff.png` per case. Each diff
PNG shows native, web and the residual × 2 side by side. Masks are hatched grey, tiles over the changed-area limit are
outlined red, and the worst region is outlined orange. The command exits 1 if a case fails, if a frame is missing,
or if the frame sizes do not match `cases.json`. It warns if the native and web commits differ.

### Recalibrate

```sh
node tools/web-renderer/scripts/parity-native.mjs --out tools/parity/out/swift-pairs
python3 tools/parity/compare.py --calibrate tools/parity/out/swift-pairs --web tools/parity/out/web --out tools/parity/out/calibration
```

The command checks that all 60 expected pairs are present before it grades any: the 58 frames of `parityCases()`
and both negative controls of `negativeControls()` (`tools/web-renderer/scripts/parity-cases.mjs`). It stops with an
error if a pair is missing or unexpected. It exits 1 if a control or a Swift pair gets the wrong verdict. Its result
is in
[calibration.json](calibration.json).

## The metric

`compare.py` does not test byte equality. It calculates four numbers over the unmasked pixels:

- **`mae`**: the mean absolute RGB difference, 0–255, with no shift.
- **`residual`**: for each pixel, the worst-channel difference to the best-matching pixel within 2 px in the other
  frame, taken both ways. A mark that moved by 2 px or less, or that has different anti-aliasing, scores near 0. A
  missing, extra or recoloured mark keeps its full contrast.
- **`region_residual`**: the largest mean residual over an 8 × 4 grid of regions. Regions that are more than 75%
  masked are skipped.
- **`changed_area`**: the largest area of residual > 64, in u², in any 64 u tile. This number finds small missing or
  moved marks, such as a ring arc or a node.
- **`ssim`**: a mean SSIM on Rec. 709 luma at half resolution (2 × 2 box), 7 × 7 uniform window, standard constants.

## Thresholds

| Metric | Limit | Real Swift↔web pairs that must pass (52) | Negative controls |
| --- | ---: | --- | --- |
| `mae` | ≤ 4.0 | worst 2.05 (overview shortest-path) | wrong theme 222 |
| `region_residual` | ≤ 8.0 | worst 3.46 (overview shortest-path) | wrong step 19.9; wrong theme 234 |
| `ssim` | ≥ 0.90 | worst 0.924 (overview function) | wrong theme 0.09 |
| `changed_area` | ≤ 96 u² | worst 40 (overview motion) | Swift: label Queue→Store 156, "B" removed 232; web: draw-on 537, Reduce Motion 497, wrong step 701, node moved 6 px 1058 |

The real pairs are the November Swift captures in `docs/assets/native` (provenance there), cropped and paired with
web renders by `tools/web-renderer/scripts/parity-native.mjs`. The set is the 7 stills, every GIF frame and the 7
overview boards: 60 pairs with that script's 2 negative controls. These captures use the classic theme with SF Pro
against Segoe UI. They are the only native pixels in the repository. They include real font and anti-aliasing
differences, and the thresholds must allow for these.

Why each limit is set where it is:

- **`changed_area` ≤ 96 u²** is the main gate. It is 2.4 × the worst real pass (40) and below the smallest real
  failure (156, one changed label). Every design v2 state control fails at 5 × the limit or more.
- **`mae` ≤ 4.0** and **`region_residual` ≤ 8.0** are about 2 × the worst real pass. They catch broad changes with
  low contrast that stay under the changed level of 64: a wrong fill, a wrong dim level or a colour shift.
  `test_frame_parity.py` has a synthetic example of each.
- **`ssim` ≥ 0.90** is a backstop for structural changes. The worst real pass is 0.924, and small boards with thin
  text score lowest.

Results that fail and are known:

- All 6 two-pointers frames fail with `changed_area` 196–200. Their callout is 2.5 pt narrower on the web (SF Pro
  against Segoe UI). The web renderer README lists this gap. The verdict for these frames is reported and not
  asserted.

Results with no detection (`limit` in `cases.json`, reported and not asserted): none now.

- `ctl-relabel` (Queue → Store) was one. With the classic web text the change covered 31 u², under the limit. The web
  now sets node names as Swift does (36 px Bricolage), and the change covers 424 u². The control expects `fail`, so
  a label change the metric misses fails the control run (`compare.py --controls` exits 1).
- Smaller text changes can still stay under the limit. The web renderer's edge-tile metric also has thin margins on
  text (see its README).

## Limits

- The thresholds come from classic-theme captures at 760 × 440 and 500 × 270. Check the report before you change a
  limit. Do not loosen a limit to make a case pass. Record the reason first.
- Both sides set v2 text in Bricolage Grotesque and DM Mono. CoreText and Chromium still rasterize and space it a
  little differently, so text tiles show some residual.
- Web frames depend on the platform's fonts. The evidence below comes from Windows only.
- The harness covers 2D board frames only: no export chrome, no step transitions, no 3D.
- Native frames come from `ImageRenderer.cgImage`, so their bytes can depend on what the test process drew before
  them (see "Chip raster determinism"). The measured change is at most 49 per channel, below the 64 at which
  `compare.py` counts a pixel as changed.

## Chip raster determinism (2026-12-01)

**Problem.** On the Mac mini, one binary drew 3 Studio scope-chip review stills with different bytes from run to run:
up to 114 px, with a worst channel delta of 46. The changes were on the edges of the chip text and on the bottom row of
the outline.

**What is observed: `cgImage` output depends on the process, not only on the input.** The same `Canvas` content
through `ImageRenderer.cgImage` gives different bytes depending on what the process drew before it, and a fresh
process does not always start in the same state. In the runs below, the bytes changed once after one or two draws of
the same content and then stayed. The mechanism inside SwiftUI (a cache or anything else) is not known, and these
runs do not show whether text has a warm-up of its own. Every hash below is of the frame after `srgb8`, the 8-bit sRGB
redraw in `NativeWebParityFrameTests`. Evidence (macOS 27.2.1, Apple M1, `588ea96`):

- [ChipRasterDeterminismTests.swift](../../Tests/MartyGraphicsTests/ChipRasterDeterminismTests.swift) draws the 8
  chip stills 6 times in one process. The 3 Studio stills give first-draw bytes, then repeat bytes in rounds 2–6.
  In two runs of 3 processes each, all 3 processes gave the same hashes in the same order. In a third run, the first
  process after the build gave another first-draw state for one still (Studio, 320 px phone, short scope) than the
  next 2 processes. So the same draw order in a new process does not fix the bytes either.
- The stored stills are these two states. The 11-29 round-4 stills and the 12-01 recheck are first draws. The 12-01
  run 1 drew chips in `BoardExportTests` first, so its chips are repeat draws.
- Paper chips and some whole boards change too: a Paper chip at its second draw, and the showcase `function` board
  (960 × 540, step 0) at its third. The Paper stills looked stable only because every run drew them after the Studio
  ones. Twelve other boards (4 showcase scenes × 3 themes, last step) did not change by their third draw.
- One probe per process: a pill outline stroke, a plain rectangle stroke and the chip text each change at their third
  draw. The rectangle probe draws no chip and no text, so the change needs neither the chip layout nor a font. The pill fill does not change in 3 draws, and neither did one whole chip drawn over an extra board fill, so
  the number of draws before the change is not fixed.
- Only three settings were tried: `Canvas(rendersAsynchronously: true)`, `Canvas(opaque: true)` and
  `.drawingGroup()`. Each gives the same bytes as the default in every round.

The suspects named for this issue (font registration and warm-up, the variable-font instance, scale and colour space,
the sub-pixel origin of the text and the outline) are not needed for the change: a plain rectangle stroke shows it,
and one input in one process gives different bytes at its first and later draws. Whether any of them adds to it for
text is not resolved.

**Not used: a raster path that does not change between draws.** `ImageRenderer.render(rasterizationScale:renderer:)` into an 8-bit
sRGB `CGContext` gives the same bytes for the 8 chip stills at every draw and in every process (3 processes, 6
rounds, drawn before and after `cgImage`). But it rasterizes differently, so it would change every native frame. The 1 px chip outline covers two rows
at about half strength, where `cgImage` covers one. The plot grid's out-of-range `grid.opacity(1.5)` is clamped. On
a 960 × 540 classic-theme board, gradients and glows change on about 400 000 px, by up to 122. That is a renderer
change for design review, not a fix for 3 stills.

**Tolerance.** [chip_tolerance.py](chip_tolerance.py) compares two frames of one chip:

```sh
python3 -m pip install pillow    # only to read the PNGs
python3 tools/parity/chip_tolerance.py OLD.png NEW.png [--box X,Y,W,H]
```

The box is the chip with its outline, in pixels. Without `--box`, the box is the bounding box of the pixels of OLD,
the reference, that differ from its top-left pixel: a chip alone on an empty board, as in the review stills. Only OLD
sets the box, so a change that only NEW has falls outside it and fails. When OLD is one flat colour, the frames must be
identical. The frames match when:

- no pixel outside the box differs;
- a pixel differs by more than 1 (worst channel) only in the bottom 2 rows of the box, the outline's bottom edge, by
  at most 50, and no more pixels than the box is wide;
- at most 3 % of the box's pixels differ by exactly 1.

The command exits 0 on a match and 1 when not. Calibration: every pair of measured states of the 8 chip stills (9
pairs, from the stored stills, the repro runs and the setting runs). The final repro run's 5 pairs also pass. The worst pair has 85 pixels 1 apart (2.2 % of its box) and
88 pixels on the bottom row, up to 49 apart (Paper, 320 px phone). All 9 pairs pass with either frame as the reference. These fail: the `CGContext`
raster above (all 8 stills), the chip moved by 1 px across or down, the chip ink 3 levels more red, and another scope.
[chip-states](chip-states) holds two measured first-draw and repeat-draw pairs (cropped to the top 200 rows), and
`tools/tests/test_chip_tolerance.py` checks the rule on them and on synthetic frames.

**Repro.** On the Mac mini, from a clean checkout:

```sh
MG_CHIP_DETERMINISM_OUT="$PWD/out/chip" swift test --filter ChipRasterDeterminismTests
```

Each run writes `run-<pid>/` with `hashes.json`, `frames.txt` (each still's hash in each round) and one PNG per
distinct frame. `MG_CHIP_DETERMINISM_ROUNDS` sets the rounds (default 6). Run it in 2–3 processes. Compare each
still's distinct frames with `chip_tolerance.py`. Without `MG_CHIP_DETERMINISM_OUT` the test skips and writes
nothing.

**Limits.** The calibration covers board chips at u = 0.5 (28 px tall, 1 px outline) on one macOS version and one
GPU. Export chips (u = 1, 2 px outline) were not measured. A change of 1 level on a few pixels still passes. Run the
repro again after a macOS update, and recalibrate if it shows a new state.

## Web results (2026-12-01, StarkPC)

At commit `26f0662`, Windows 11, Node 24.14.1, Playwright 1.65.1, Chromium 159.0.8154.6 headless shell, Python 3.13
with numpy 2.5 and Pillow 12.2:

- `render_web.mjs` rendered all 8 cases and 6 rendered controls. A second run gave byte-identical PNGs.
- `compare.py --calibrate` gave the expected verdict for all 7 gated web controls and all 60 Swift pairs: 52 pass, 2
  negative controls fail and 6 two-pointers frames fail as known. Exit 0.
- Native frames: see "Baseline status" below.
- Re-baseline after the mask change (chip mask only, no masked match candidates): the web frames stayed
  byte-identical, and all 60 Swift pairs gave the same numbers and verdicts (they are unmasked). The web controls
  kept every verdict and every `changed_area`. Only `mae` and `ssim` moved slightly, because they now average over
  more unmasked area: for example, the wrong theme `mae` went from 221.0 to 222.4. No threshold changed.
- Recalibrated after the web v2 port. The web frames are from the web renderer of `1bcb772`. Its frames are
  byte-identical in later commits on that branch, including the merge with main.
  - All 60 Swift pairs gave the same numbers and verdicts. They are classic-theme frames, which the port does not
    change.
  - All 8 gated web controls gave their expected verdict, and `ctl-relabel` now fails at 424 u².
  - The control metrics in `calibration.json` moved with the v2 marks. No threshold changed. Exit 0.

## Baseline status (first native run, 2026-12-01)

The first native run used the mini at `d518a27`. It was compared with the web frames above, and **all 8 cases
fail**. Full numbers, provenance and frame hashes are in [BASELINE-2026-12-01.md](BASELINE-2026-12-01.md).

| Case | Verdict | Main margin |
| --- | --- | --- |
| `handoff-studio-settled` | fail | `changed_area` 3799 u² (39.6 × the limit) |
| `handoff-paper-settled` | fail | `changed_area` 3822 u² (39.8 ×); `region_residual` 10.8 (1.35 ×) |
| `handoff-studio-drawon-f41` | fail | `changed_area` 3229 u² (33.6 ×) |
| `tree-paper-drawon-f41` | fail | `changed_area` 3291 u² (34.3 ×); `region_residual` 11.8 (1.47 ×) |
| `function-studio-reduce-f3` | fail | `changed_area` 447 u² (4.7 ×); `region_residual` 14.1; `mae` 5.14; `ssim` 0.898 |
| `function-paper-settled` | fail | `changed_area` 408 u² (4.3 ×); `region_residual` 8.46 (1.06 ×) |
| `motion-paper-reduce-f3` | fail | `changed_area` 3075 u² (32.0 ×) |
| `motion-studio-settled` | fail | `changed_area` 3166 u² (33.0 ×) |

Suspected causes. These are observations from the code and a few pixel checks, not conclusions:

- The web keeps the classic node and body look in Studio and Paper. Native v2 uses `objectFill` for nodes and a 25%
  fill for bodies.
- The web has no v2 text scaling or fonts, and draws plain text in the item hue, not in `ink`.
- The web plot keeps its panel, glow and item colour. Native v2 draws the first plot in blue, with no panel, and sets
  its ticks lower and larger.

The baseline file has file:line references for each cause. The fixes landed in the web renderer on
`feat/web-v2-chrome`. With them, **all 8 cases pass**, with the same thresholds and masks. The largest values are
`mae` 0.204, `region_residual` 0.521 and `changed_area` 25 u², and the lowest `ssim` is 0.976. See "After web v2" in
the baseline file. `compare.py` stays a manual tool and is not run in CI.

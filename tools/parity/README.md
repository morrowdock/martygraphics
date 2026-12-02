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

**Masks.** The web prototype does not draw the design v2 chrome yet. A separate branch (`feat/web-v2-chrome`) ports
it. Three bands are excluded from every comparison (21.3% of the frame):

| Mask | Rectangle (x, y, w, h) | Why |
| --- | --- | --- |
| `title` | 96, 64, 934, 96 | The export title band: top left of the 16:9 safe area, 54% of its width, 96 u tall |
| `chip` | 1041, 64, 783, 97 | The scope chip band. The native board draws its chip here, right-aligned at the safe top, for `tree` and `function` |
| `caption` | 96, 856, 1728, 160 | The export caption bar: at least 128 u, and 156 u with two 40 px lines |

The native board path draws no title and no caption bar. The masks exclude these bands so that the cases do not
change when the web chrome lands. The `tree` root node is partly under the `chip` mask. When the chrome is ported,
remove the masks and recalibrate.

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

The command exits 1 if a control or a Swift pair gets the wrong verdict. Its result is in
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
| `mae` | ≤ 4.0 | worst 2.05 (overview shortest-path) | wrong theme 221 |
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

Results with no detection (expected `limit` in `cases.json`):

- A label change on the v2 board (`ctl-relabel`, Queue → Store) changes 31 u². This is below the limit, so the metric
  does not detect it. Small text changes are not detected. The web renderer's edge-tile metric also has thin margins
  on text (see its README).

## Limits

- The thresholds come from classic-theme captures at 760 × 440 and 500 × 270. No design v2 native frame has been
  compared yet. After the first native run, check the report before you change a limit. Do not loosen a limit to
  make a case pass. Record the reason first.
- The native frames use Bricolage Grotesque and DM Mono for v2 labels. The web prototype uses the system font stack.
  Expect text tiles to show residual.
- Web frames depend on the platform's fonts. The evidence below comes from Windows only.
- The harness covers 2D board frames only: no export chrome (masked), no step transitions, no 3D.

## Web results (2026-12-01, StarkPC)

At commit `26f0662`, Windows 11, Node 24.14.1, Playwright 1.65.1, Chromium 159.0.8154.6 headless shell, Python 3.13
with numpy 2.5 and Pillow 12.2:

- `render_web.mjs` rendered all 8 cases and 6 rendered controls. A second run gave byte-identical PNGs.
- `compare.py --calibrate` gave the expected verdict for all 7 gated web controls and all 60 Swift pairs: 52 pass, 2
  negative controls fail and 6 two-pointers frames fail as known. Exit 0.
- Native frames: none yet. The native half needs the mini command above.

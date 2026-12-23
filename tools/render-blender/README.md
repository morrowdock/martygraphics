# Blender render path for MartyGraphics explainers

Decision (owner, 2026-11-11): **verify in MartyGraphics, render in Blender.**
MartyGraphics proves the mechanism and exports the verified scene with baked
per-frame motion as glTF 2.0 (`.glb`) plus a manifest. This tool renders that
export in Blender Cycles for film-quality output. The render is cosmetic.

## Rules

1. **The render is cosmetic.** The pipeline never changes the exported motion,
   timing or geometry positions. It proves this on every run (see
   [What the checks prove](#what-the-checks-prove)) and stops when a check fails.
2. **The manifest gates the render.** Before any render, `render.py` checks the
   `.glb` SHA-256, the fps and the frame count against the manifest and refuses
   a mismatch (exit code 1).
3. **Provenance label on every output.** The text is
   `Rendered in Blender Cycles from a verified MartyGraphics export (engine <commit>, scene <id>)`.
   - PNG master frames: PNG text metadata `Note` (no burn-in; the frames stay clean).
     The stamp writes no date, host name or file path.
   - MP4 and poster: burned-in caption at the bottom of the image (turn off with `--no-burn-in`
     only for a separate edit that adds the label itself).
   - `PROVENANCE.txt` in the output directory and in `frames/`, and `render-report.json`.
4. **Optional busy guard.** A render host may run other work that must keep the
   GPU first (for example a simulator). The guard is **off** unless you configure
   at least one check; the host is busy while any configured check says so:

   | Environment variable | `render.py` option | Busy while | Platform |
   | --- | --- | --- | --- |
   | `BUSY_LOCK_PATH` (paths separated by `:`; `;` on Windows) | `--busy-lock PATH` (repeatable) | some process holds a lock on the file (read from `/proc/locks`) | Linux |
   | `BUSY_PROCESS_PATTERN` | `--busy-process REGEX` | a process command line matches the regular expression (read from `/proc`) | Linux |
   | `BUSY_COMMAND` | `--wait-for-command CMD` | the shell command `CMD` exits with status 0 (its first output line is the reason) | any |

   Options add to the environment settings. When the host is busy, the render
   does not start (exit code 3) unless you give `--busy-wait SEC`. If the host
   becomes busy during a render, the render pauses between frames (up to one
   hour, then exit 3; continue later with `--resume`). A lock or process check
   on a system without `/proc` is refused (exit 2), never ignored. The guard only
   reads: it never signals, locks or changes another process. Renders run with
   `nice -n 10` (the script also raises its own niceness to 10) and on the GPU.
   Check by hand with `python3 -m mgrender.busyguard` in this directory.

## Setup (user space, no sudo)

```sh
tools/render-blender/setup.sh
```

The script installs the official Blender **5.2.4 LTS** Linux build into
`~/opt/blender-5.2.4`, verifies the SHA-256 against the published checksum file
(at least two official sources must agree), fetches the pinned CC0 HDRI (see
[ASSETS.md](ASSETS.md)) and prints the Cycles device. It writes
`~/opt/blender-5.2.4/INSTALL-RECORD.json` (version, URL, SHA-256, checksum sources).
Override with `BLENDER_VERSION`, `OPT_DIR` or `MG_RENDER_ASSETS`.

Device order: OptiX, then CUDA. CPU only with `--allow-cpu`.

## Render an export

```sh
BLENDER=~/opt/blender-5.2.4/blender
cd tools/render-blender
python3 -m mgrender.manifest /path/to/export/scene.manifest.json      # optional dry check
nice -n 10 "$BLENDER" -b --factory-startup -P render.py -- \
    /path/to/export/scene.manifest.json /path/to/out --preset preview
nice -n 10 "$BLENDER" -b --factory-startup -P render.py -- \
    /path/to/export/scene.manifest.json /path/to/out-hero --preset hero      # add --resolution 4k for UHD
```

Use `--factory-startup` so that no user add-on or preference changes the result.

| Preset | Resolution | Max samples | Adaptive threshold | Look | Master PNG |
| --- | --- | --- | --- | --- | --- |
| `preview` | 1280x720 | 48 | 0.05 | AgX - Base Contrast | 8-bit |
| `hero` | 1920x1080 (`--resolution 4k` for 3840x2160) | 512 | 0.01 | AgX - Medium High Contrast | 16-bit |

Both presets: Cycles path tracing on the GPU, adaptive sampling, denoising
(OptiX denoiser on OptiX, else OpenImageDenoise) with albedo and normal passes,
AgX view transform, motion blur (shutter 0.5, centred on the frame), depth of
field focused on the subject centre, persistent data between frames.

Options:

| Option | Effect |
| --- | --- |
| `--camera auto` | Hero orbit: 40 degrees around the subject over the shot, 22 degrees up. The distance is solved so that the motion bounds of all frames stay inside 86 % of the frame at every orbit angle. |
| `--camera export` / `--camera NAME` | Use the first manifest camera, or the named export camera (with its animation). Default: `export` when the manifest lists a camera, else `auto`. |
| `--backdrop studio` | Default. A round studio bowl (flat floor that curves up into a wall all around), sized from the camera positions of all frames, so a swinging or orbiting camera always sees the wall. The bowl shows only to camera and transmission rays: it receives contact shadows but blocks no light, and reflections see the soft studio HDRI. |
| `--backdrop shadow` | Shadow catcher over a plain background. Master frames are RGBA; the MP4 and poster put them over a light grey. |
| `--resolution 720p\|1080p\|1440p\|4k\|WxH`, `--samples N` | Override the preset. |
| `--frames A-B` | Render only frames A..B (the full export is still checked). |
| `--no-motion-blur` | Frame-exact stills. |
| `--poster-frame N` | Poster frame (default: manifest `posterFrame`, else the middle frame); must be inside `--frames`. |
| `--resume` | Keep frames that exist in `<out>/frames`. |
| `--busy-lock PATH`, `--busy-process REGEX`, `--wait-for-command CMD` | Optional busy guard (see rule 4). |
| `--busy-wait SEC` | Wait up to SEC seconds for a busy host to become clear before the start. |

Exit codes: 0 done, 1 export refused, 2 usage, 3 host busy (busy guard),
4 motion check failed, 5 render or encode failure.

### Materials

Look-dev replaces material slots with procedural presets: `polished_metal`,
`brushed_metal` (radial anisotropy), `painted_metal` (clear coat),
`anodised_aluminium`, `rubber`, `carbon_fibre` (coated weave), `glass`
(covers), `plastic`. Choice order:

1. the manifest preset `parts[].material.preset`;
2. the exporter's material name `parts[].gltfMaterial` (else the glTF material name) with the
   material-name rules (`anodized.*` -> anodised, `polishedSteel` -> polished, `darkSteel`,
   `titanium`, `brass`, `aluminum` -> brushed, `composite` -> carbon fibre, `ceramic`,
   `plastic.*` -> plastic). The exporter states the intended finish there, so this step
   comes before the names;
3. the name rules on the readable `parts[].label` (for example "Sun gear 1");
4. the same rules on the glTF node name (often a part id such as `sun1`);
5. the glTF material values (metallic, roughness, alpha).

The rules are in [mgrender/presets.py](mgrender/presets.py) (for example
`cover|window|canopy` -> glass, `shaft|bearing|bolt` -> polished, `gear|blade|rotor`
-> brushed). Every preset except glass, carbon fibre and rubber keeps the exported
base colour (the explainer's colour coding, for example the blue N1 and orange N2
spools) unless the manifest gives `baseColor`. Textured imported materials stay unchanged unless the manifest
names a preset. `render-report.json` lists each part's preset and the reason.

## Outputs

```
<out>/frames/frame_0000.png ...   master frames (export frame numbers, provenance metadata)
<out>/frames/PROVENANCE.txt
<out>/<scene>-<preset>.mp4        H.264, yuv420p, fast start (moov before mdat), burned-in label
<out>/<scene>-<preset>-poster.png poster frame (manifest posterFrame, default the middle frame)
<out>/render-report.json          checks, settings, device, time per frame, output SHA-256
<out>/PROVENANCE.txt
```

Blender's MP4 writer puts the `moov` box last; `mgrender/faststart.py` moves it
before `mdat` and fixes the chunk offsets (pure Python, no system FFmpeg).
The encode pass uses the Standard view transform, so AgX is applied once.

## Export manifest (format `martygraphics.render-export/1`)

The MartyGraphics exporter writes this JSON next to the `.glb`:

```json
{
  "format": "martygraphics.render-export/1",
  "engine": {"name": "MartyGraphics", "commit": "<40-hex engine commit>"},
  "scene": {"id": "robot-joint-gearbox", "title": "optional"},
  "glb": {"file": "robot-joint-gearbox.glb", "sha256": "<64 hex>"},
  "fps": 30,
  "frameCount": 240,
  "posterFrame": 120,
  "parts": [{"name": "sun1", "label": "Sun gear 1", "gltfMaterial": "steel",
             "material": {"preset": "brushed_metal", "baseColor": [0.7, 0.7, 0.72]}}],
  "cameras": [{"name": "hero"}]
}
```

Requirements that the check enforces:

- `engine.commit` is hex; `scene.id` is a short identifier; `fps` is an integer 1..240.
- `glb.file` is a relative path inside the export directory; its SHA-256 equals `glb.sha256`.
- The `.glb` holds exactly one animation (or the manifest names it in `animation`,
  and it is the first), with node translation/rotation/scale channels only.
- Every key time is on the frame grid `t = k / fps` (within 0.001 frame), the first key is at `t = 0`,
  and the last key is at `(frameCount - 1) / fps`. Bake one key per frame.
- Node names are unique and at most 63 bytes (Blender's limit); every `parts[].name`
  is a node; every `cameras[].name` is a camera node. Animated nodes use TRS, not `matrix`.
- `parts[].label` and `parts[].gltfMaterial` are strings when present. `parts[].material` is empty
  (`null`, `{}` or `""`: no override) or an object whose `preset` is one of the presets below and
  whose `baseColor` is 3 numbers in 0..1.
- `posterFrame` (optional) is in `0..frameCount-1`.

Size and count limits, each checked before the data it bounds is read:

| Limit | Value | Refusal message starts with |
| --- | --- | --- |
| `frameCount` | 1..14400 (the exporter's cap: 60 s at 240 fps) | `manifest frameCount must be an integer 1..14400` |
| Manifest file | 1 MiB | `manifest is larger than` |
| `.glb` file | 512 MiB, before it is hashed or read | `GLB is larger than` |
| Accessor elements | at least 1, every element inside the accessor's bufferView, and the bufferView inside buffer 0 as its `byteLength` declares it (never in the chunk's padding) | `accessor N: count must be a positive integer`, `accessor N: elements lie outside bufferView V`, `accessor N: bufferView V lies outside buffer 0` |
| Buffer 0 | the GLB binary chunk (`buffer` 0, no `uri`); `byteLength` a positive integer, at most the chunk length, and the chunk adds only its 0–3 padding bytes | `accessor N: data must be in the GLB binary chunk (buffer 0)`, `accessor N: buffer 0 byteLength ... does not match the GLB binary chunk` |
| `byteStride` | absent (packed elements), or an integer 4..252 and a multiple of 4; an explicit `0`, `false`, `null` or negative value is refused, not defaulted | `accessor N: bufferView V byteStride ... must be an integer 4..252` |
| Indices (accessor, bufferView, sampler, node, child, scene) | an integer in 0..count-1, checked before it is used (a negative index is refused, not read from the end of a list) | `<accessor, sampler, ...> N does not exist`, after the accessor or animation it belongs to |
| Keys per animation sampler | 14400 (3 x 14400 values for `CUBICSPLINE`) | `accessor N: count must be a positive integer (at most ...)` |
| Animation channels | one per node and path (so at most 3 per node); key times `SCALAR`, values `VEC3` or `VEC4` by path | `more than 3 channels per node`, `node N has two ... channels`, `wrong accessor types` |
| Accessor values and node transforms | finite numbers, also in the evaluated world matrices; every rotation has a length above zero | `accessor N: element I is not finite`, `GLB node N: ... is not finite`, `node N has a rotation key of length zero` |
| Node hierarchy | a forest over every node, in any scene or in none: one parent at most, no cycle, and each scene lists root nodes, each once | `GLB node hierarchy is not a tree` |

Any other failure on a malformed export (a wrong type, a missing key, an index out of range) is also a refused
export, exit code 1, with `malformed export (<error type>: ...)`; never a traceback. Each accessor is decoded once,
however many channels name it.

`parts`, `cameras`, `posterFrame` and `animation` are optional. Unknown keys are ignored.

## What the checks prove

1. **Export check** (`mgrender/manifest.py`, no Blender): SHA-256, fps, frame count,
   frame grid, names (above).
2. **Import check**: Blender's glTF importer maps time `t` to frame `t * fps`
   (frame 0 is `t = 0`). After import, the script evaluates the glTF node
   hierarchy and animation in pure Python at every frame, converts it to Blender
   axes (`(x, y, z) -> (x, -z, y)`) and compares it with every imported object's
   world matrix at every frame. Tolerance: `1e-5 x scene extent + 1e-6` (metres).
   Mesh local bounds must match the glTF `POSITION` min/max. A NaN or infinite number on
   either side fails the check.
3. **Look-dev check**: after all look-dev, the world matrices at every frame must be
   bit-identical to step 2, and the SHA-256 of all vertex positions must be unchanged.

Motion blur integrates around each frame time (shutter 0.5 centred on the frame).
Use `--no-motion-blur` when a frame must show one exact instant.

## Self-test (needs no export)

```sh
tools/render-blender/selftest.sh [work-dir]
```

It builds two spur gears (24 and 12 teeth, module 4 mm, 2:1) in Blender, exports
them as `.glb` + manifest (48 frames at 24 fps), checks the 2:1 ratio from the
`.glb` alone, checks that a changed `.glb`, a wrong fps and a wrong frame count
are refused, and then renders the full preview pipeline. The fixture uses the
engine commit `0000000`: it is a pipeline test, not a MartyGraphics-verified mechanism.

Result on a test host (2026-11-11, RTX 3060 Laptop GPU 6 GB, OptiX, Blender 5.2.4):
preview 1280x720 48 frames, first frame 1.7 s, then 1.1 s per frame, 57 s in total
with encode; motion check max error 3e-7 m (tolerance 4e-6 m), look-dev drift 0.
A 3-frame hero smoke test (1920x1080, 512 samples): about 30 s per frame.

Unit tests for the Blender-free parts run in CI: `python3 -m unittest discover -s tools/tests`.

## Limits

- Skins, morph targets, `KHR_animation_pointer` and sparse accessors are refused or not checked.
- The auto orbit frames the axis-aligned motion bounds; very long, thin subjects get extra margin.
- The importer applies a fixed axis correction to cameras and lights, so the motion check
  compares their positions only.

## Social video and compositing

Render three full-size MP4s from the GLB named by a verified manifest:

```sh
python3 tools/render-blender/render_variants.py scene.manifest.json out \
  --blender "$BLENDER" --turntable --alpha
```

The wrapper renders 1920×1080, 1080×1080 and 1080×1920 to `16x9/`, `1x1/` and
`9x16/` using Cycles on the GPU and silent H.264 via NVENC. Supply an ffmpeg build
with `h264_nvenc` on PATH or pass `--ffmpeg PATH`. The wrapper uses a fitted camera
and clean video, with provenance and the render report beside each variant. It
honors the existing busy-guard environment variables and stops on the first failure.
Use `--resume` to continue with matching inputs and pixel settings.

For a single aspect, pass `--resolution 9:16` or `--resolution 1:1` to `render.py`.
Portrait selects an automatic fitted camera by default. An explicit export camera
retains its authored framing. `--turntable` uses the automatic camera to make one
constant-speed revolution around the full motion bounds over the export timeline.
The orbit is sampled without duplicating the first view at the end. A frame-range
render retains the corresponding portion of that same orbit.

Pass `--alpha` to render RGBA PNGs with transparent Cycles film and no backdrop.
The wrapper adds this as a portrait variant under `alpha/`. For Remotion, use the
numbered PNGs under `frames/` at the fps in `render-report.json`. When ffmpeg exposes
`prores_ks`, the renderer also delivers a ProRes 4444 MOV with alpha. The RGBA
poster and sequence retain clean pixels, with provenance in the sidecar files.

### Seamless loops

An export from `marty-solid export-gltf --seamless` loops without a seam: its manifest carries a `loop` object
(`"seamless": true`, `frames`, `closingFrame`) and its glTF holds one key more than the loop, the closing frame (frame
`frames`: the same scene as frame 0, with the motion continued). `render.py` then (`mgrender/loop.py`):

- renders frames 0 to `frames - 1` unless `--frames` says otherwise (rendering the closing frame would show frame 0
  twice at the wrap);
- opens the motion-blur shutter at the frame (`START` instead of `CENTER`), so the last loop frame blurs toward the
  closing key exactly as frame 0 blurs toward frame 1;
- completes a `--turntable` turn at frame `frames`, and sways the automatic camera out and back over the loop instead
  of sweeping one way.

The manifest check refuses a `loop` object that does not fit the frames (for example a closing frame without
`frameCount = frames + 1`). An export without a `loop` object renders as before. `render-report.json` records the
`loop` and the `motion_blur_position`.

### Example mechanisms

The Solid3D models include a parallelogram four-bar with equal input and output
cranks, an eccentric disk cam with a guided roller, and a small outrunner motor
with a two-blade propeller. The four-bar is a driven schematic. Authored rotation
ratios keep the coupler parallel to ground and give exact motion for this
parallelogram. The engine has no four-bar solver and does not check loop closure.
The eccentric cam uses the in-line
crank-slider equation with the sum of the disk and roller radii as the effective
rod length. The motor model demonstrates which parts rotate together.

A bevel pair requires tapered teeth and intersecting axes. The existing gear
primitives extrude a constant tooth profile and the mesh check uses a common
axis, so these examples omit the bevel pair.

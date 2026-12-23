#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Native↔web frame parity: judge native PNGs against web PNGs with a tolerant perceptual metric (README.md here).

  python3 tools/parity/compare.py --native DIR --web DIR [--out DIR]    native vs web, writes report.md and diff PNGs
  python3 tools/parity/compare.py --controls --web DIR [--out DIR]      web controls only: each must get its verdict
  python3 tools/parity/compare.py --calibrate PAIRS --web DIR --out DIR  also measures *-native.png / *-ours.png pairs

Exit 1 when a case fails, a frame is missing, or a control gets the wrong verdict. A manifest that lists a frame twice
or a PNG that differs from its recorded SHA-256 is an error. Needs numpy and Pillow.
"""
import argparse
import hashlib
import io
import json
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
CASES = HERE / "cases.json"

# Calibrated in README.md ("Thresholds") against real Swift captures and the controls in cases.json.
THRESHOLDS = {"mae": 4.0, "region_residual": 8.0, "ssim": 0.90, "changed_area": 96.0}
GRID = (8, 4)  # coarse regions for region_residual: columns x rows
RADIUS = 2  # px: a pixel matches when the other frame has the same colour within this distance
CHANGED = 64  # residual (0-255, worst channel) above which a pixel counts as changed
TILE_U = 64  # tile side for changed_area, in u (u = short side / 1080, at least 0.5)
MIN_VALID = 0.25  # a region is judged when at least this share of it is unmasked
METRICS = ("mae", "region_residual", "ssim", "changed_area")


def load_spec(path=CASES):
    spec = json.loads(Path(path).read_text(encoding="utf-8"))
    ids = [c["id"] for c in spec["cases"]] + [k["id"] for k in spec["controls"]]
    if len(ids) != len(set(ids)):
        raise ValueError("cases.json: duplicate id")
    if len({m["name"] for m in spec["masks"]}) != len(spec["masks"]):
        raise ValueError("cases.json: duplicate mask name")
    return spec


def case_masks(spec, case):
    """The masks a case names (`"masks": [...]`); none by default."""
    by_name = {m["name"]: m for m in spec["masks"]}
    return [by_name[name] for name in case.get("masks", [])]


def valid_mask(width, height, masks):
    import numpy as np
    valid = np.ones((height, width), dtype=bool)
    for m in masks:
        x, y, w, h = m["rect"]
        valid[max(0, y):max(0, y + h), max(0, x):max(0, x + w)] = False
    return valid


def load_rgb(path, data=None):
    """The RGB pixels of a PNG file, decoded from `data` when its bytes are already read."""
    import numpy as np
    from PIL import Image
    with Image.open(path if data is None else io.BytesIO(data)) as im:
        rgba = np.asarray(im.convert("RGBA"), dtype=np.float64)
    if (rgba[..., 3] < 255).any():
        raise ValueError(f"{path}: frame is not opaque")
    return rgba[..., :3]


def box(a, k):
    """Mean over a k x k window centred on each pixel (reflected edges)."""
    import numpy as np
    r = k // 2
    p = np.pad(a, r, mode="reflect")
    c = np.pad(p.cumsum(0).cumsum(1), ((1, 0), (1, 0)))
    return (c[k:, k:] - c[:-k, k:] - c[k:, :-k] + c[:-k, :-k]) / (k * k)


def ssim_map(x, y, k=7):
    c1, c2 = (0.01 * 255) ** 2, (0.03 * 255) ** 2
    mx, my = box(x, k), box(y, k)
    vx, vy, cxy = box(x * x, k) - mx * mx, box(y * y, k) - my * my, box(x * y, k) - mx * my
    return ((2 * mx * my + c1) * (2 * cxy + c2)) / ((mx * mx + my * my + c1) * (vx + vy + c2))


def half(a):
    h, w = a.shape[0] // 2 * 2, a.shape[1] // 2 * 2
    a = a[:h, :w]
    return (a[0::2, 0::2] + a[1::2, 0::2] + a[0::2, 1::2] + a[1::2, 1::2]) / 4


def shifted(a, dy, dx):
    import numpy as np
    r = max(abs(dy), abs(dx))
    p = np.pad(a, r, mode="edge")
    return p[r + dy:r + dy + a.shape[0], r + dx:r + dx + a.shape[1]]


def cells(height, width, rows, cols):
    """(y0, y1, x0, x1) of a rows x cols grid."""
    return [(height * r // rows, height * (r + 1) // rows, width * c // cols, width * (c + 1) // cols)
            for r in range(rows) for c in range(cols)]


def residual(a, b, valid, radius=RADIUS):
    """Per pixel, the worst-channel difference to the best match within `radius` px, taken both ways (max of a->b and
    b->a), so a mark displaced by up to `radius` px or drawn with other anti-aliasing scores near 0, while a missing,
    extra or recoloured mark keeps its full contrast. Only unmasked pixels are match candidates, so a pixel next to a
    mask cannot match a colour inside it. Masked pixels themselves get 0."""
    import numpy as np
    r = radius
    pv = np.pad(valid, r, mode="edge")
    blocked = np.int16(32767)

    def one_way(x, y):
        p = np.pad(y, ((r, r), (r, r), (0, 0)), mode="edge")
        best = None
        for dy in range(-r, r + 1):
            for dx in range(-r, r + 1):
                rows, cols = slice(r + dy, r + dy + x.shape[0]), slice(r + dx, r + dx + x.shape[1])
                d = np.where(pv[rows, cols], np.abs(x - p[rows, cols]).max(axis=2), blocked)
                best = d if best is None else np.minimum(best, d)
        return best

    a16, b16 = a.astype(np.int16), b.astype(np.int16)
    out = np.maximum(one_way(a16, b16), one_way(b16, a16))
    out[~valid] = 0
    return out


def measure(native, web, valid):
    """The four parity numbers of one pair, plus where the worst region and tiles are."""
    import numpy as np
    if native.shape != web.shape:
        raise ValueError(f"size differs: native {native.shape[1]}x{native.shape[0]}, web {web.shape[1]}x{web.shape[0]}")
    height, width = valid.shape
    unit = max(0.5, min(width, height) / 1080)
    mae = float(np.abs(native - web).mean(axis=2)[valid].mean())
    res = residual(native, web, valid).astype(np.float64)
    regions = []
    for y0, y1, x0, x1 in cells(height, width, GRID[1], GRID[0]):
        v = valid[y0:y1, x0:x1]
        if v.mean() >= MIN_VALID:
            regions.append((float(res[y0:y1, x0:x1][v].mean()), (x0, y0, x1 - x0, y1 - y0)))
    side = max(8, round(TILE_U * unit))
    tiles = []
    for y0 in range(0, height, side):
        for x0 in range(0, width, side):
            t = res[y0:y0 + side, x0:x0 + side]
            tiles.append((float((t > CHANGED).sum()) / (unit * unit), (x0, y0, t.shape[1], t.shape[0])))
    # Luma at half resolution; masked pixels are equal on both sides, so windows at a mask edge see no difference there.
    weights = np.array([0.2126, 0.7152, 0.0722])
    a, b = native @ weights, web @ weights
    a[~valid] = 0
    b[~valid] = 0
    ssim = float(ssim_map(half(a), half(b))[half(valid.astype(np.float64)) == 1].mean())
    worst_region, worst_tile = max(regions), max(tiles)
    return {"mae": round(mae, 3), "region_residual": round(worst_region[0], 3), "ssim": round(ssim, 4),
            "changed_area": round(worst_tile[0], 1), "worst_region": worst_region[1], "worst_tile": worst_tile[1],
            "failing_tiles": [t[1] for t in tiles if t[0] > THRESHOLDS["changed_area"]],
            "residual": res, "masked_share": round(1 - float(valid.mean()), 4), "hidden_px": hidden(native, web, valid)}


def hidden(native, web, valid, level=16):
    """Masked pixels that differ from the stage colour (the top-left pixel) in either frame: drawn content that a pass
    says nothing about."""
    import numpy as np
    drawn = [np.abs(f - f[0, 0]).max(axis=2) > level for f in (native, web)]
    return int(((drawn[0] | drawn[1]) & ~valid).sum())


def verdict(m, t=THRESHOLDS):
    reasons = []
    if m["mae"] > t["mae"]:
        reasons.append(f"mean abs error {m['mae']} > {t['mae']}")
    if m["region_residual"] > t["region_residual"]:
        reasons.append(f"worst region residual {m['region_residual']} > {t['region_residual']} at {m['worst_region']}")
    if m["ssim"] < t["ssim"]:
        reasons.append(f"SSIM {m['ssim']} < {t['ssim']}")
    if m["changed_area"] > t["changed_area"]:
        reasons.append(f"changed area {m['changed_area']} u2 > {t['changed_area']} in tile {m['worst_tile']}")
    return not reasons, reasons


def diff_png(native, web, valid, m, out, scale=0.4):
    """native | web | residual x2, masks hatched grey, tiles over changed_area red, the worst region orange."""
    import numpy as np
    from PIL import Image, ImageDraw
    diff = np.clip(m["residual"] * 2, 0, 255)
    heat = np.stack([diff, diff * 0.55, diff * 0.1], axis=2)
    panels = []
    for name, arr in (("native", native), ("web", web), ("residual x2", heat)):
        arr = arr.copy()
        stripe = (np.add.outer(np.arange(arr.shape[0]), np.arange(arr.shape[1])) // 8) % 2 == 0
        arr[~valid & stripe] = 128
        im = Image.fromarray(arr.astype(np.uint8))
        d = ImageDraw.Draw(im)
        for x, y, w, h in m["failing_tiles"]:
            d.rectangle([x, y, x + w - 1, y + h - 1], outline=(255, 40, 40), width=3)
        x, y, w, h = m["worst_region"]
        d.rectangle([x, y, x + w - 1, y + h - 1], outline=(255, 150, 0), width=3)
        small = im.resize((round(im.width * scale), round(im.height * scale)), Image.LANCZOS)
        ImageDraw.Draw(small).text((6, 4), name, fill=(255, 40, 160))
        panels.append(small)
    sheet = Image.new("RGB", (sum(p.width for p in panels) + 16, panels[0].height), (40, 40, 40))
    x = 0
    for p in panels:
        sheet.paste(p, (x, 0))
        x += p.width + 8
    sheet.save(out, optimize=True)


def read_manifest(directory, spec, want):
    path = Path(directory) / "manifest.json"
    manifest = json.loads(path.read_text(encoding="utf-8"))
    frames = {}
    for f in manifest["frames"]:
        if f["id"] in frames:
            raise ValueError(f"{path}: duplicate frame id {f['id']}")
        frames[f["id"]] = f
    missing = [i for i in want if i not in frames]
    for f in frames.values():
        if (f["width"], f["height"]) != (spec["width"], spec["height"]):
            raise ValueError(f"{path}: {f['id']} is {f['width']}x{f['height']}, cases.json says {spec['width']}x{spec['height']}")
    return manifest, frames, missing


def read_frame(path, frame, need_hash):
    """The bytes of a frame's PNG and their SHA-256, checked against the hash its manifest entry records. The caller
    decodes these bytes, so the pixels it measures are the pixels checked here. render_web.mjs records a hash for every
    frame, so a web frame without one is refused. NativeWebParityFrameTests records none, so a native frame may lack
    it."""
    data = Path(path).read_bytes()
    digest = hashlib.sha256(data).hexdigest()
    if need_hash and "sha256" not in frame:
        raise ValueError(f"{path}: the manifest records no sha256")
    if frame.get("sha256", digest) != digest:
        raise ValueError(f"{path}: SHA-256 {digest} differs from the manifest ({frame['sha256']})")
    return data, digest


def transform(web, how):
    import numpy as np
    from PIL import Image, ImageFilter
    if how == "shift1":
        return np.stack([shifted(web[..., c], -1, -1) for c in range(3)], axis=2)
    if how.startswith("blur"):
        im = Image.fromarray(web.astype(np.uint8)).filter(ImageFilter.GaussianBlur(float(how[4:])))
        return np.asarray(im, dtype=np.float64)
    raise ValueError(f"unknown transform {how}")


def run_controls(spec, web_dir, frames, out):
    """Web-vs-web controls: rendered variants and image transforms of a case frame, each with an expected verdict.
    A control uses the masks of its base case."""
    def load(frame_id, path):
        if frame_id not in frames:
            raise ValueError(f"{path}: the web manifest does not list {frame_id}")
        return load_rgb(path, read_frame(path, frames[frame_id], need_hash=True)[0])

    rows, wrong = [], 0
    cases = {c["id"]: c for c in spec["cases"]}
    for k in spec["controls"]:
        valid = valid_mask(spec["width"], spec["height"], case_masks(spec, cases[k["base"]]))
        base = load(k["base"], Path(web_dir) / f"{k['base']}.png")
        other = (transform(base, k["transform"]) if "transform" in k
                 else load(k["id"], Path(web_dir) / "controls" / f"{k['id']}.png"))
        m = measure(base, other, valid)
        ok, reasons = verdict(m)
        got = "pass" if ok else "fail"
        wrong += k["expect"] in ("pass", "fail") and got != k["expect"]  # "limit": a documented blind spot
        diff_png(base, other, valid, m, out / f"{k['id']}-diff.png")
        rows.append({"id": k["id"], "expect": k["expect"], "got": got, "why": k["why"], "reasons": reasons,
                     "hidden_px": m["hidden_px"], **{key: m[key] for key in METRICS}})
    return rows, wrong


def pair_expectation(name):
    """The Swift negative controls must fail. Two-pointers is outside tolerance by a known 2.5 pt callout difference
    (tools/web-renderer/README.md, "Known gaps"), so it is reported, not expected either way."""
    if name.startswith("control_"):
        return "fail"
    return "known" if name.startswith(("two-pointers", "overview_png_two-pointers")) else "pass"


def expected_pairs():
    """The pair names `tools/web-renderer/scripts/parity-native.mjs --out` writes (`parityCases()` and
    `negativeControls()` in parity-cases.mjs, ids with `#.:` replaced by `_`): 58 frames and 2 negative controls."""
    scenes = ["tree", "two-pointers", "handoff", "function", "counts", "motion", "shortest-path"]
    names = [f"{s}_png" for s in scenes]
    names += [f"two-pointers_gif_{f}" for f in range(4)] + [f"shortest-path_gif_{f}" for f in range(8)]
    names += [f"motion_gif_{f}" for f in range(32)] + [f"overview_png_{s}" for s in scenes]
    return names + ["control_motion_png-without-B", "control_handoff_png-label-Queue-to-Store"]


def run_pairs(pairs_dir):
    """Every expected <name>-native.png / <name>-ours.png pair (parity-native.mjs --out), unmasked. A missing or an
    unexpected pair is an error, so a partial corpus cannot calibrate."""
    want = expected_pairs()
    found = {p.name[:-len("-native.png")] for p in Path(pairs_dir).glob("*-native.png")}
    missing = [n for n in want if n not in found or not (Path(pairs_dir) / f"{n}-ours.png").is_file()]
    extra = sorted(found - set(want))
    if missing or extra:
        raise ValueError(f"{pairs_dir}: missing pairs {missing}, unexpected pairs {extra}")
    import numpy as np
    rows, wrong = [], 0
    for name in want:
        native_path = Path(pairs_dir) / f"{name}-native.png"
        native, web = load_rgb(native_path), load_rgb(native_path.with_name(f"{name}-ours.png"))
        m = measure(native, web, np.ones(native.shape[:2], dtype=bool))
        ok, reasons = verdict(m)
        expect, got = pair_expectation(name), "pass" if ok else "fail"
        wrong += expect in ("pass", "fail") and got != expect
        rows.append({"id": name, "expect": expect, "got": got, "reasons": reasons, **{key: m[key] for key in METRICS}})
    return rows, wrong


def table(rows, cols):
    lines = ["| " + " | ".join(cols) + " |", "|" + "---|" * len(cols)]
    lines += ["| " + " | ".join(str(r.get(c, "")) for c in cols) + " |" for r in rows]
    return "\n".join(lines)


def main(argv=None):
    p = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    p.add_argument("--native", help="directory with the native PNGs and manifest.json")
    p.add_argument("--web", required=True, help="directory with the web PNGs and manifest.json (render_web.mjs)")
    p.add_argument("--controls", action="store_true", help="judge the web controls only")
    p.add_argument("--calibrate", metavar="PAIRS", help="also measure Swift/web pairs from parity-native.mjs --out")
    p.add_argument("--out", default=str(HERE / "out" / "report"))
    p.add_argument("--cases", default=str(CASES))
    args = p.parse_args(argv)
    if not args.native and not args.controls and not args.calibrate:
        p.error("give --native, --controls or --calibrate")
    spec = load_spec(args.cases)
    out = Path(args.out)
    out.mkdir(parents=True, exist_ok=True)
    web_manifest, web_frames, web_missing = read_manifest(args.web, spec, [c["id"] for c in spec["cases"]])
    failed = bool(web_missing)
    lines = ["# Native↔web frame parity", "", f"Thresholds: `{json.dumps(THRESHOLDS)}`.", ""]
    for mask in spec["masks"]:
        users = [c["id"] for c in spec["cases"] if mask["name"] in c.get("masks", [])]
        lines += [f"Mask `{mask['name']}` {mask['rect']} on {', '.join(users) or 'no case'}: {mask['why']} "
                  f"**A pass does not establish:** {mask['not_established']}", ""]
    lines += [f"Web: commit `{web_manifest['commit']}`, {web_manifest['platform']}, Chromium {web_manifest['chromium']}.", ""]
    if web_missing:
        lines += [f"Missing web frames: {', '.join(web_missing)}", ""]
    result = {"thresholds": THRESHOLDS, "web": {k: v for k, v in web_manifest.items() if k != "frames"}}
    if args.native:
        native_manifest, native_frames, missing = read_manifest(args.native, spec, [c["id"] for c in spec["cases"]])
        result["native"] = {k: v for k, v in native_manifest.items() if k != "frames"}
        lines += [f"Native: commit `{native_manifest.get('commit', 'unknown')}`, {native_manifest.get('os', '')}.", ""]
        if native_manifest.get("commit") != web_manifest["commit"]:
            lines += ["**Warning:** the native and web frames come from different commits.", ""]
        if missing:
            lines += [f"Missing native frames: {', '.join(missing)}", ""]
            failed = True
        rows = []
        for c in spec["cases"]:
            if c["id"] in missing or c["id"] in web_missing:
                continue
            native_path = Path(args.native) / native_frames[c["id"]]["file"]
            web_path = Path(args.web) / f"{c['id']}.png"
            native_png, native_sha = read_frame(native_path, native_frames[c["id"]], need_hash=False)
            web_png, web_sha = read_frame(web_path, web_frames[c["id"]], need_hash=True)
            native, web = load_rgb(native_path, native_png), load_rgb(web_path, web_png)
            valid = valid_mask(spec["width"], spec["height"], case_masks(spec, c))
            m = measure(native, web, valid)
            ok, reasons = verdict(m)
            failed |= not ok
            diff_png(native, web, valid, m, out / f"{c['id']}-diff.png")
            rows.append({"case": c["id"], "verdict": "pass" if ok else "**fail**", "mae": m["mae"],
                         "region_residual": m["region_residual"], "ssim": m["ssim"], "changed_area": m["changed_area"],
                         "masks": ", ".join(c.get("masks", [])) or "none", "hidden_px": m["hidden_px"],
                         "diff": f"[png]({c['id']}-diff.png)", "reasons": "; ".join(reasons),
                         "native_sha256": native_sha, "web_sha256": web_sha})
        result["cases"] = rows
        lines += ["## Cases", "", table(rows, ["case", "verdict", *METRICS, "masks", "hidden_px", "diff", "reasons"]), ""]
    if args.controls or args.calibrate:
        rows, wrong = run_controls(spec, args.web, web_frames, out)
        failed |= wrong > 0
        result["controls"] = rows
        lines += ["## Web controls", "", table(rows, ["id", "expect", "got", *METRICS, "why"]), ""]
    if args.calibrate:
        pairs, wrong = run_pairs(args.calibrate)
        failed |= wrong > 0
        result["swift_pairs"] = pairs
        lines += ["## Swift capture pairs (classic theme, unmasked)", "",
                  table(pairs, ["id", "expect", "got", *METRICS]), ""]
    (out / "report.md").write_text("\n".join(lines), encoding="utf-8", newline="\n")
    (out / "result.json").write_text(json.dumps(result, indent=1) + "\n", encoding="utf-8", newline="\n")
    sys.stdout.buffer.write(("\n".join(lines) + "\n").encode("utf-8"))
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())

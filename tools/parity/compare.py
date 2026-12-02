#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Native↔web frame parity: judge native PNGs against web PNGs with a tolerant perceptual metric (README.md here).

  python3 tools/parity/compare.py --native DIR --web DIR [--out DIR]    native vs web, writes report.md and diff PNGs
  python3 tools/parity/compare.py --controls --web DIR [--out DIR]      web controls only: each must get its verdict
  python3 tools/parity/compare.py --calibrate PAIRS --web DIR --out DIR  also measures *-native.png / *-ours.png pairs

Exit 1 when a case fails, a frame is missing, or a control gets the wrong verdict. Needs numpy and Pillow.
"""
import argparse
import hashlib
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
    return spec


def valid_mask(width, height, masks):
    import numpy as np
    valid = np.ones((height, width), dtype=bool)
    for m in masks:
        x, y, w, h = m["rect"]
        valid[max(0, y):max(0, y + h), max(0, x):max(0, x + w)] = False
    return valid


def load_rgb(path):
    import numpy as np
    from PIL import Image
    with Image.open(path) as im:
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


def residual(a, b, radius=RADIUS):
    """Per pixel, the worst-channel difference to the best match within `radius` px, taken both ways (max of a->b and
    b->a), so a mark displaced by up to `radius` px or drawn with other anti-aliasing scores near 0, while a missing,
    extra or recoloured mark keeps its full contrast."""
    import numpy as np

    def one_way(x, y):
        r = radius
        p = np.pad(y, ((r, r), (r, r), (0, 0)), mode="edge")
        best = None
        for dy in range(-r, r + 1):
            for dx in range(-r, r + 1):
                d = np.abs(x - p[r + dy:r + dy + x.shape[0], r + dx:r + dx + x.shape[1]]).max(axis=2)
                best = d if best is None else np.minimum(best, d)
        return best

    a16, b16 = a.astype(np.int16), b.astype(np.int16)
    return np.maximum(one_way(a16, b16), one_way(b16, a16))


def measure(native, web, valid):
    """The four parity numbers of one pair, plus where the worst region and tiles are."""
    import numpy as np
    if native.shape != web.shape:
        raise ValueError(f"size differs: native {native.shape[1]}x{native.shape[0]}, web {web.shape[1]}x{web.shape[0]}")
    height, width = valid.shape
    unit = max(0.5, min(width, height) / 1080)
    mae = float(np.abs(native - web).mean(axis=2)[valid].mean())
    res = residual(native, web).astype(np.float64)
    res[~valid] = 0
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
            "residual": res, "masked_share": round(1 - float(valid.mean()), 4)}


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
    frames = {f["id"]: f for f in manifest["frames"]}
    missing = [i for i in want if i not in frames]
    for f in frames.values():
        if (f["width"], f["height"]) != (spec["width"], spec["height"]):
            raise ValueError(f"{path}: {f['id']} is {f['width']}x{f['height']}, cases.json says {spec['width']}x{spec['height']}")
    return manifest, frames, missing


def sha(path):
    return hashlib.sha256(Path(path).read_bytes()).hexdigest()


def transform(web, how):
    import numpy as np
    from PIL import Image, ImageFilter
    if how == "shift1":
        return np.stack([shifted(web[..., c], -1, -1) for c in range(3)], axis=2)
    if how.startswith("blur"):
        im = Image.fromarray(web.astype(np.uint8)).filter(ImageFilter.GaussianBlur(float(how[4:])))
        return np.asarray(im, dtype=np.float64)
    raise ValueError(f"unknown transform {how}")


def run_controls(spec, web_dir, valid, out):
    """Web-vs-web controls: rendered variants and image transforms of a case frame, each with an expected verdict."""
    rows, wrong = [], 0
    for k in spec["controls"]:
        base = load_rgb(Path(web_dir) / f"{k['base']}.png")
        other = transform(base, k["transform"]) if "transform" in k else load_rgb(Path(web_dir) / "controls" / f"{k['id']}.png")
        m = measure(base, other, valid)
        ok, reasons = verdict(m)
        got = "pass" if ok else "fail"
        wrong += k["expect"] in ("pass", "fail") and got != k["expect"]  # "limit": a documented blind spot
        diff_png(base, other, valid, m, out / f"{k['id']}-diff.png")
        rows.append({"id": k["id"], "expect": k["expect"], "got": got, "why": k["why"], "reasons": reasons,
                     **{key: m[key] for key in METRICS}})
    return rows, wrong


def pair_expectation(name):
    """The Swift negative controls must fail. Two-pointers is outside tolerance by a known 2.5 pt callout difference
    (tools/web-renderer/README.md, "Known gaps"), so it is reported, not expected either way."""
    if name.startswith("control_"):
        return "fail"
    return "known" if name.startswith(("two-pointers", "overview_png_two-pointers")) else "pass"


def run_pairs(pairs_dir):
    """Every <name>-native.png / <name>-ours.png pair (tools/web-renderer/scripts/parity-native.mjs --out), unmasked."""
    import numpy as np
    rows, wrong = [], 0
    for native_path in sorted(Path(pairs_dir).glob("*-native.png")):
        name = native_path.name[:-len("-native.png")]
        native, web = load_rgb(native_path), load_rgb(native_path.with_name(f"{name}-ours.png"))
        m = measure(native, web, np.ones(native.shape[:2], dtype=bool))
        ok, reasons = verdict(m)
        expect, got = pair_expectation(name), "pass" if ok else "fail"
        wrong += expect in ("pass", "fail") and got != expect
        rows.append({"id": name, "expect": expect, "got": got, "reasons": reasons, **{key: m[key] for key in METRICS}})
    if not rows:
        raise ValueError(f"{pairs_dir}: no *-native.png / *-ours.png pairs")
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
    valid = valid_mask(spec["width"], spec["height"], spec["masks"])
    web_manifest, _, web_missing = read_manifest(args.web, spec, [c["id"] for c in spec["cases"]])
    failed = bool(web_missing)
    lines = ["# Native↔web frame parity", "", f"Thresholds: `{json.dumps(THRESHOLDS)}`. Masks: "
             + ", ".join(m["name"] for m in spec["masks"]) + f" ({1 - valid.mean():.1%} of each frame).", "",
             f"Web: commit `{web_manifest['commit']}`, {web_manifest['platform']}, Chromium {web_manifest['chromium']}.", ""]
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
            native, web = load_rgb(native_path), load_rgb(web_path)
            m = measure(native, web, valid)
            ok, reasons = verdict(m)
            failed |= not ok
            diff_png(native, web, valid, m, out / f"{c['id']}-diff.png")
            rows.append({"case": c["id"], "verdict": "pass" if ok else "**fail**", "mae": m["mae"],
                         "region_residual": m["region_residual"], "ssim": m["ssim"], "changed_area": m["changed_area"],
                         "diff": f"[png]({c['id']}-diff.png)", "reasons": "; ".join(reasons),
                         "native_sha256": sha(native_path), "web_sha256": sha(web_path)})
        result["cases"] = rows
        lines += ["## Cases", "", table(rows, ["case", "verdict", *METRICS, "diff", "reasons"]), ""]
    if args.controls or args.calibrate:
        rows, wrong = run_controls(spec, args.web, valid, out)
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

#!/usr/bin/env python3
# SPDX-License-Identifier: Apache-2.0
"""Scope-chip pixel checks with the raster tolerance of ImageRenderer (README.md here, "Chip raster determinism").

  python3 tools/parity/chip_tolerance.py OLD.png NEW.png [--box X,Y,W,H]

SwiftUI's `ImageRenderer.cgImage` draws the same chip in a few raster states, chosen by what the process drew before.
Two frames of one chip are the same chip when they differ only as those states do (`check`). Without `--box`, the box is
the bounding box of the pixels that differ from the top-left pixel of OLD, the reference: a chip on an empty board. A
change that only NEW has lies outside that box and fails. When OLD is one flat colour, the frames must be identical.
Exit 0 when the frames match within the tolerance, 1 when not. Loading PNGs needs Pillow; `check` itself does not.
"""
import argparse
import sys

# Calibrated in README.md ("Chip raster determinism") from every chip raster state measured on the Mac mini,
# 2026-11-29 to 2026-12-01: at most 85 pixels (2.2 % of the box) differ by 1, and pixels that differ by more lie on
# the outline's bottom edge row only, at most 49 apart, at most 88 of them in one 126 px wide chip.
EDGE_DELTA = 50  # most a pixel in the bottom two rows of the box may differ (worst channel, 0-255)
EDGE_ROWS = 2  # the outline's bottom edge: the last rows of the box
ONE_SHARE = 0.03  # share of the box's pixels that may differ by exactly 1


def box_of(reference, width):
    """The bounding box (x, y, w, h) of the pixels of the reference frame that differ from its top-left pixel, or None
    when it is one flat colour. Only the reference sets the box, so a change in the candidate cannot widen it."""
    ground = reference[0]
    xs, ys = [], []
    for i, pixel in enumerate(reference):
        if pixel != ground:
            xs.append(i % width)
            ys.append(i // width)
    if not xs:
        return None
    return (min(xs), min(ys), max(xs) - min(xs) + 1, max(ys) - min(ys) + 1)


def check(old, new, width, height, box):
    """Compare two frames: flat sequences of RGBA tuples, row by row. `box` is the chip's (x, y, w, h) in pixels,
    outline included. Returns (ok, stats). The frames match when:
    - no pixel outside the box differs;
    - a pixel differs by more than 1 (worst channel) only in the box's bottom `EDGE_ROWS` rows, by `EDGE_DELTA` at most,
      and no more than the box's width of them do;
    - no more than `ONE_SHARE` of the box's pixels differ by exactly 1."""
    if len(old) != width * height or len(new) != width * height:
        raise ValueError("frame size does not match width x height")
    bx, by, bw, bh = box
    stats = {"outside": 0, "one": 0, "edge": 0, "off_edge": 0, "max_delta": 0}
    for i, (a, b) in enumerate(zip(old, new)):
        if a == b:
            continue
        delta = max(abs(p - q) for p, q in zip(a, b))
        stats["max_delta"] = max(stats["max_delta"], delta)
        x, y = i % width, i // width
        if not (bx <= x < bx + bw and by <= y < by + bh):
            stats["outside"] += 1
        elif delta == 1:
            stats["one"] += 1
        elif y >= by + bh - EDGE_ROWS and delta <= EDGE_DELTA:
            stats["edge"] += 1
        else:
            stats["off_edge"] += 1
    ok = (stats["outside"] == 0 and stats["off_edge"] == 0 and stats["edge"] <= bw
          and stats["one"] <= ONE_SHARE * bw * bh)
    return ok, stats


def load(path):
    from PIL import Image
    with Image.open(path) as image:
        rgba = image.convert("RGBA")
        data = rgba.tobytes()
        return [tuple(data[i:i + 4]) for i in range(0, len(data), 4)], rgba.width, rgba.height


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("old")
    parser.add_argument("new")
    parser.add_argument("--box", help="the chip's X,Y,W,H in pixels, outline included")
    args = parser.parse_args(argv)
    old, width, height = load(args.old)
    new, new_width, new_height = load(args.new)
    if (width, height) != (new_width, new_height):
        print(f"FAIL: sizes differ, {width}x{height} and {new_width}x{new_height}")
        return 1
    box = tuple(int(v) for v in args.box.split(",")) if args.box else box_of(old, width)
    if box is None:
        same = old == new
        print(("PASS" if same else "FAIL") + ": the reference is one flat colour; the frames are "
              + ("identical" if same else "not identical"))
        return 0 if same else 1
    ok, stats = check(old, new, width, height, box)
    print(("PASS" if ok else "FAIL") + f": box {box}, " + ", ".join(f"{k} {v}" for k, v in stats.items()))
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())

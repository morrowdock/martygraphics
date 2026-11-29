// SPDX-License-Identifier: Apache-2.0
// Design v2 parity with the Swift renderer: the shared frame grid (parity/frame-grid.json, also read by
// FrameGridTests.swift) and the glyph set (parity/glyphs.json, also read by GlyphTests.swift).

import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import {
  frameFormat, frameSafeArea, frameType, frameUnit, readoutHeight, readoutLayers, readoutReach, scopeChipHeight, scopeKeepOut,
} from "../dist/frame-grid.js";
import {
  glyphShape, glyphSpokenName, glyphStrokeWidth, scopeIcon, scopeParts, statusGlyphGap, statusGlyphSize,
} from "../dist/glyphs.js";

const here = path.dirname(fileURLToPath(import.meta.url));
const parity = (name) => JSON.parse(fs.readFileSync(path.join(here, "..", "parity", name), "utf8"));

test("frame grid matches the shared fixture", () => {
  const { cases } = parity("frame-grid.json");
  assert.ok(cases.length >= 8);
  for (const c of cases) {
    const label = `${c.width}x${c.height}${c.presenter ? " presenter" : ""}`;
    const u = frameUnit(c.width, c.height);
    assert.equal(frameFormat(c.width, c.height), c.format, label);
    assert.equal(u, c.unit, label);
    assert.deepEqual(frameSafeArea(c.width, c.height, u, c.presenter), c.safe, label);
    const t = frameType(c.format, u);
    assert.deepEqual(t, c.type, label);
    assert.equal(scopeChipHeight(t.caption), c.scopeChipHeight, label);
    assert.equal(readoutHeight(t.value), c.readoutHeight, label);
    assert.equal(scopeKeepOut(u), c.scopeKeepOut, label);
    assert.equal(readoutReach(u), c.readoutReach, label);
    assert.deepEqual(readoutLayers(u), c.readoutLayers, label);
  }
});

test("glyph set matches the shared fixture", () => {
  const fx = parity("glyphs.json");
  for (const [name, g] of Object.entries(fx.glyphs)) {
    const { polylines, circle, halfFill } = glyphShape(name);
    assert.deepEqual({ polylines, circle, halfFill }, { polylines: g.polylines, circle: g.circle, halfFill: g.halfFill }, name);
    assert.equal(glyphSpokenName(name), g.spokenName, name);
    assert.ok(g.spokenName.length > 0, name);
  }
  for (const [size, w] of fx.strokeWidth) assert.equal(glyphStrokeWidth(size), w, `stroke ${size}`);
  for (const [size, d] of fx.statusSize) assert.equal(statusGlyphSize(size), d, `size ${size}`);
  for (const [size, d] of fx.statusGap) assert.equal(statusGlyphGap(size), d, `gap ${size}`);
  for (const [scope, kind, detail] of fx.scopeParts) assert.deepEqual(scopeParts(scope), { kind, detail }, scope);
  for (const [kind, icon] of fx.scopeIcon) assert.equal(scopeIcon(kind), icon, kind);
});

// SPDX-License-Identifier: Apache-2.0
// Design v2 parity with the Swift renderer: the shared frame grid (parity/frame-grid.json, also read by
// FrameGridTests.swift), the glyph set (parity/glyphs.json, GlyphTests.swift) and the focus choreography
// (parity/focus-motion.json, FocusMotionTests.swift).

import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import {
  frameFormat, frameSafeArea, frameType, frameUnit, readoutHeight, readoutLayers, readoutReach, scopeChipHeight, scopeKeepOut,
} from "../dist/frame-grid.js";
import {
  glyphShape, glyphSpokenName, glyphStrokeWidth, scopeIcon, scopeParts, statusGlyphGap, statusGlyphSize, statusRole,
} from "../dist/glyphs.js";
import { focusMotionAt } from "../dist/focus-motion.js";
import { focusOpacity } from "../dist/renderer.js";
import { board, color, paper, studio } from "../dist/theme.js";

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
    assert.equal(statusRole(name), g.statusRole, name);
    assert.ok(g.spokenName.length > 0, name);
  }
  for (const [size, w] of fx.strokeWidth) assert.equal(glyphStrokeWidth(size), w, `stroke ${size}`);
  for (const [size, d] of fx.statusSize) assert.equal(statusGlyphSize(size), d, `size ${size}`);
  for (const [size, d] of fx.statusGap) assert.equal(statusGlyphGap(size), d, `gap ${size}`);
  for (const [scope, kind, detail] of fx.scopeParts) assert.deepEqual(scopeParts(scope), { kind, detail }, scope);
  for (const [kind, icon] of fx.scopeIcon) assert.equal(scopeIcon(kind), icon, kind);
});

test("focus choreography matches the Swift frame table", () => {
  const table = parity("focus-motion.json");
  for (const [rows, reduced] of [[table.full, false], [table.reduced, true]]) {
    assert.ok(rows.length > 0);
    for (const row of rows) {
      const m = focusMotionAt(row.frame / 30, reduced);
      const name = `f${row.frame} reduced ${reduced}`;
      for (const key of ["ring", "wash", "dim", "leaving"]) assert.ok(Math.abs(m[key] - row[key]) < 1e-9, `${name} ${key}`);
      assert.equal(m.ringDrawsOn, row.ringDrawsOn, name);
    }
  }
});

test("focus dimming and ring colours follow the Swift board", () => {
  const dot = { id: "dot", kind: "body", flags: new Set(), pts: [], num: {}, list: [] };
  const axes = { ...dot, id: "ax", kind: "axes" };
  assert.equal(focusOpacity(dot, "other", studio, 0), 1);
  assert.equal(focusOpacity(dot, "other", studio), studio.dim);
  assert.equal(focusOpacity(dot, "other", paper, 0.5), 1 - (1 - paper.dim) / 2);
  assert.equal(focusOpacity(axes, "other", studio), 1);
  assert.equal(focusOpacity(dot, "dot", studio), 1);
  assert.equal(focusOpacity(dot, "other", board), 1);
  assert.deepEqual(paper.ring, paper.ink);
  assert.notDeepEqual(paper.ring, paper.focus);
  assert.deepEqual(studio.ring, studio.focus);
});

test("Reject is negative red in both modern themes (Swift MGGlyph.statusRole)", () => {
  const hex = (c) => [c.r, c.g, c.b];
  assert.deepEqual(hex(color(studio, statusRole("cross"))), [0xe2, 0x49, 0x47]);
  assert.deepEqual(hex(color(paper, statusRole("cross"))), [0xc2, 0x27, 0x2d]);
  assert.equal(statusRole("check"), "good");
});

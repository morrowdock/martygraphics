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
  exportCaption, frameFormat, frameSafeArea, frameType, frameUnit, readoutHeight, readoutLayers, readoutReach, scopeChipHeight,
  scopeKeepOut,
} from "../dist/frame-grid.js";
import {
  glyphShape, glyphSpokenName, glyphStrokeWidth, scopeIcon, scopeParts, statusGlyphGap, statusGlyphSize, statusRole,
} from "../dist/glyphs.js";
import { focusMotionAt } from "../dist/focus-motion.js";
import { ringFor, ringLength, ringPointAt, ringStart, ringTip, traceRing } from "../dist/focus-ring.js";
import { boardType, focusOpacity } from "../dist/renderer.js";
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
    assert.equal(exportCaption(u), c.exportCaption, label);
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

/** A sink that records where tracing goes: the first point and the current point. */
function recorder() {
  const out = { first: null, at: null, calls: [] };
  const go = (p) => {
    if (!out.first) out.first = p;
    out.at = p;
  };
  return {
    out,
    moveTo(x, y) { out.calls.push("move"); go({ x, y }); },
    lineTo(x, y) { out.calls.push("line"); go({ x, y }); },
    ellipse(cx, cy, rx, ry, rot, start, end) { out.calls.push("arc"); go({ x: cx + rx * Math.cos(end), y: cy + ry * Math.sin(end) }); },
    closePath() { out.calls.push("close"); out.at = out.first; },
  };
}

test("the ring draws on from (maxX, midY), clockwise, as Swift trims it (shared tips)", () => {
  const { full, drawOn } = parity("focus-motion.json");
  const table = new Map(full.map((row) => [row.frame, row.ring]));
  assert.ok(drawOn.shapes.length >= 2);
  for (const sh of drawOn.shapes) {
    const shape = ringFor({ x: sh.box.x, y: sh.box.y, w: sh.box.width, h: sh.box.height }, sh.round, sh.radius);
    assert.deepEqual(ringStart(shape), sh.start, sh.name);
    assert.deepEqual(sh.tips.map((t) => t.frame), [38, 39, 40, 41, 42, 43, 44, 45], sh.name);
    for (const t of sh.tips) {
      const name = `${sh.name} f${t.frame}`;
      const m = focusMotionAt(t.frame / 30, false);
      assert.ok(m.ringDrawsOn, name);
      assert.ok(Math.abs(m.ring - table.get(t.frame)) < 1e-12, name);
      const tip = ringTip(shape, m.ring);
      assert.ok(Math.abs(tip.x - t.x) < 1e-5 && Math.abs(tip.y - t.y) < 1e-5, `${name}: ${JSON.stringify(tip)}`);
      // The traced, trimmed path starts at the start and ends at the tip.
      const r = recorder();
      traceRing(r, shape, m.ring);
      assert.deepEqual(r.out.first, sh.start, name);
      assert.ok(Math.hypot(r.out.at.x - t.x, r.out.at.y - t.y) < 1e-5, `${name} trace end ${JSON.stringify(r.out.at)}`);
      assert.ok(!r.out.calls.includes("close"), name);
    }
    // Clockwise on screen: the first stretch goes down the right side (or round past the bottom of the ellipse).
    const early = ringPointAt(shape, 4);
    assert.ok(early.y > sh.start.y && early.x <= sh.start.x + 1e-9, `${sh.name} runs clockwise: ${JSON.stringify(early)}`);
    const whole = recorder();
    traceRing(whole, shape, 1);
    assert.equal(whole.out.calls.at(-1), "close", sh.name);
    assert.ok(ringLength(shape) > 0);
  }
  // Nothing is traced before the ring starts.
  const none = recorder();
  traceRing(none, ringFor({ x: 0, y: 0, w: 40, h: 30 }, false, 10), 0);
  assert.deepEqual(none.out.calls, []);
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

test("board text follows Swift boardFont: v2 faces at size × textScale; the classic theme unchanged", () => {
  // 1920 × 1080: u = 1, textScale 2, label scale 2, label floor 30.
  const v2 = boardType(true, 1920, 1080);
  assert.deepEqual(v2.style(14, "medium"), { size: 28, weight: "medium", face: "display" });
  assert.deepEqual(v2.style(13, "bold"), { size: 26, weight: "bold", face: "display" });
  assert.deepEqual(v2.style(14, "medium", { mono: true }), { size: 28, weight: "medium", face: "mono" });
  assert.deepEqual(v2.style(18, "bold", { design: "rounded" }), { size: 36, weight: "bold", face: "display" });
  assert.deepEqual(v2.label, { size: 38, weight: "semibold", face: "display" });
  assert.deepEqual(v2.small, { size: 24, weight: "medium", face: "display" });
  assert.deepEqual(v2.tick, { size: 30, weight: "regular", face: "mono" });
  // A small board: u floors at 0.5 (textScale 1); no label floor below 1080.
  const phone = boardType(true, 480, 320);
  assert.deepEqual(phone.style(14, "medium"), { size: 14, weight: "medium", face: "display" });
  assert.deepEqual(phone.tick, { size: 8, weight: "regular", face: "mono" });
  // Classic: the system stacks at the source sizes, as before.
  const classic = boardType(false, 1920, 1080);
  assert.deepEqual(classic.style(14, "medium"), { size: 14, weight: "medium" });
  assert.deepEqual(classic.style(14, "medium", { mono: true }), { size: 14, weight: "medium", design: "monospaced" });
  assert.deepEqual(classic.style(18, "bold", { design: "rounded" }), { size: 18, weight: "bold", design: "rounded" });
  assert.deepEqual(classic.label, { size: 13, weight: "semibold" });
  assert.deepEqual(classic.small, { size: 12, weight: "medium" });
  assert.deepEqual(classic.tick, classic.small);
});

test("the v2 themes carry the Swift line and object fill tokens", () => {
  const hex = (c) => (c.r << 16) | (c.g << 8) | c.b;
  assert.equal(hex(studio.grid), 0x2b2f38);
  assert.equal(hex(paper.grid), 0xdcd4cb);
  assert.equal(hex(studio.objectFill), 0x24354e);
  assert.equal(hex(paper.objectFill), 0xdee9f6);
  assert.equal(board.objectFill, undefined);
});

test("Reject is negative red in both modern themes (Swift MGGlyph.statusRole)", () => {
  const hex = (c) => [c.r, c.g, c.b];
  assert.deepEqual(hex(color(studio, statusRole("cross"))), [0xe2, 0x49, 0x47]);
  assert.deepEqual(hex(color(paper, statusRole("cross"))), [0xc2, 0x27, 0x2d]);
  assert.equal(statusRole("check"), "good");
});

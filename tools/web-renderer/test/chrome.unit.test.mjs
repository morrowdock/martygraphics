// SPDX-License-Identifier: Apache-2.0
// Design v2 chrome geometry against the shared fixture parity/chrome.json, which the Swift tests read too
// (FrameChromeTests.swift: the chip fit, the chip frame and the caption bar; BoardExportTests.swift: the export layout).

import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import {
  EXPORT_PRESETS, captionBar, exportLayout, exportPreset, fitScopeChip, scopeChipBand, scopeChipFrame, scopeText, titlePoints,
  wrapLines,
} from "../dist/chrome.js";
import { scopeChipHeight } from "../dist/frame-grid.js";
import { loadScene } from "../dist/frame.js";

const here = path.dirname(fileURLToPath(import.meta.url));
const fixture = JSON.parse(fs.readFileSync(path.join(here, "..", "parity", "chrome.json"), "utf8"));
const close = (a, b, name) => assert.ok(Math.abs(a - b) < 1e-9, `${name}: ${a} vs ${b}`);
const closeRect = (a, b, name) => ["x", "y", "width", "height"].forEach((k) => close(a[k], b[k], `${name} ${k}`));
/** 10 px per character (ScopeChipFitTests.measure; Swift counts characters). */
const tenPerCharacter = (s) => [...new Intl.Segmenter(undefined, { granularity: "grapheme" }).segment(s)].length * 10;

test("scope chip fit matches the shared fixture (Swift MGScopeChipFit.fit)", () => {
  const t = fixture.chipFit;
  assert.ok(t.cases.length >= 10);
  const measure = (detail) => tenPerCharacter(t.kind + (detail === null ? "" : " · " + detail));
  for (const c of t.cases) {
    assert.deepEqual(fitScopeChip(c.detail, c.band, t.unit, t.iconSize, t.iconGap, measure), c.fit, `band ${c.band}`);
  }
});

test("scope chip frame matches the shared fixture (Swift MGScopeChipFit.band and frame)", () => {
  assert.ok(fixture.chipFrame.cases.length >= 6);
  for (const c of fixture.chipFrame.cases) {
    close(scopeChipBand(c.safe, c.unit), c.band, c.name);
    const frame = scopeChipFrame(c.fitWidth, scopeChipHeight(c.caption), c.safe, c.unit, c.leading);
    closeRect(frame, c.frame, c.name);
    assert.ok(frame.x - c.unit >= c.safe.x - 1e-9 && frame.x + frame.width + c.unit <= c.safe.x + c.safe.width + 1e-9, c.name);
    assert.ok(frame.y - c.unit >= c.safe.y - 1e-9, c.name);
  }
});

test("caption bar matches the shared fixture (Swift MGFrameGrid.captionBar)", () => {
  assert.ok(fixture.captionBar.cases.length >= 5);
  for (const c of fixture.captionBar.cases) {
    const p = captionBar(c.bar, c.unit, c.width, c.height, c.step, c.steps);
    const want = c.parts;
    closeRect(p.pill, want.pill, `${c.name} pill`);
    assert.equal(p.badgeFont, want.badgeFont, c.name);
    assert.equal(p.ticks.length, c.steps, `${c.name}: one tick per step`);
    p.ticks.forEach((t, i) => closeRect(t, want.ticks[i], `${c.name} tick ${i}`));
    assert.equal(p.doneTicks, want.doneTicks, c.name);
    for (const k of ["wordmarkX", "wordmarkY", "textX", "textY"]) close(p[k], want[k], `${c.name} ${k}`);
    assert.equal(p.wordmarkTrailing, want.wordmarkTrailing, c.name);
  }
});

test("export layout matches the shared fixture (Swift MGBoardExport.layout)", () => {
  assert.ok(fixture.export.cases.length >= 5);
  for (const c of fixture.export.cases) {
    const scene = loadScene(new TextEncoder().encode(c.scene));
    const opts = { preset: exportPreset(c.preset), v2: c.theme !== "classic", burnCaptions: c.burnCaptions, scope: scopeText(scene) };
    const layout = exportLayout(scene, opts, { title: tenPerCharacter, caption: tenPerCharacter });
    for (const k of ["safe", "title", "scopeSafe", "bar", "board"]) closeRect(layout[k], c.layout[k], `${c.name} ${k}`);
    assert.deepEqual(layout.size, c.layout.size, c.name);
    close(layout.unit, c.layout.unit, c.name);
    close(layout.lineHeight, c.layout.lineHeight, c.name);
    assert.deepEqual(layout.lines.map((l) => l.length), c.lineCounts, c.name);
    assert.equal(layout.titleLines.length, c.titleLines, c.name);
    // The chrome never overlaps: title, then the board, then the bar; all inside the safe area.
    if (layout.bar.height > 0) assert.ok(layout.board.y + layout.board.height + 25 * layout.unit <= layout.bar.y + 1, c.name);
    assert.ok(layout.board.y >= layout.title.y + layout.title.height, c.name);
  }
});

test("presets and the title size come from the shared grid", () => {
  assert.deepEqual(Object.keys(EXPORT_PRESETS).sort(), ["lesson", "shorts", "x"]);
  assert.throws(() => exportPreset("tiktok"), (e) => e.reason === "render.preset");
  assert.throws(() => exportPreset("__proto__"), (e) => e.reason === "render.preset");
  assert.equal(titlePoints(1080, 1920, 1), 84);
  assert.equal(titlePoints(1920, 1080, 1), 72);
  assert.equal(titlePoints(1080, 1080, 1), 72);
});

test("the scope text follows Swift MGCanvasRenderer.scopeText", () => {
  const scene = (o) => loadScene(new TextEncoder().encode(JSON.stringify({ v: 1, world: { w: 12, h: 8 }, steps: [{ say: "S" }], ...o })), [], {});
  assert.equal(scopeText(scene({ items: [{ id: "p", k: "plot", at: [1, 1], w: 8, h: 4, xr: [0, 4], yr: [0, 4], pts: [[0, 0], [4, 4]] }] })),
    "Sampled · supplied points");
  assert.equal(scopeText(scene({ items: [{ id: "a", k: "body", at: [6, 4] }] })), null);
  const tree = fs.readFileSync(path.join(here, "..", "..", "..", "Examples", "Showcase", "Sources", "MartyShowcase", "Scenes", "tree.json"));
  const bst = loadScene(tree);
  assert.equal(bst.template, "bst");
  assert.equal(scopeText(bst), "Simplified · binary search tree");
});

test("caption and title wrapping follows Swift MGBoardExport.wrap", () => {
  const w = (s, width, limit) => wrapLines(s, width, limit, tenPerCharacter);
  // Breaks after spaces; trailing spaces go with the line and are trimmed.
  assert.deepEqual(w("one two three", 70, 3), ["one two", "three"]);
  // A line feed always breaks.
  assert.deepEqual(w("First line.\nSecond line.", 400, 3), ["First line.", "Second line."]);
  // A word wider than the line breaks inside the word.
  assert.deepEqual(w("abcdefghij", 40, 3), ["abcd", "efgh", "ij"]);
  // Text left after the last line: the last line keeps what fits before "…".
  assert.deepEqual(w("one two three four", 70, 2), ["one two", "three…"]);
  assert.deepEqual(w("alpha beta", 50, 1), ["alph…"]);
  assert.deepEqual(w("", 100, 2), []);
});

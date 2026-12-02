// SPDX-License-Identifier: Apache-2.0
// Design v2 chrome in a real canvas (Swift `MGCanvasRenderer.drawScopeChip`, `MGBoardExport.frame` and `drawCaption`):
// the board scope chip in the safe area, and an export's title, scope chip and caption bar (one tick per step) in
// Studio and Paper, with nothing drawn outside the safe area.

import assert from "node:assert/strict";
import { after, before, test } from "node:test";
import { openRenderer } from "../scripts/browser.mjs";

let session;
before(async () => {
  session = await openRenderer();
});
after(async () => {
  await session?.close();
});

/** A small plot low on the left (scope "Sampled · supplied points"), three steps, the second with two caption lines. */
const PLOT = JSON.stringify({
  v: 1, title: "Samples", world: { w: 12, h: 8 },
  items: [{ id: "p", k: "plot", at: [1, 0.5], w: 4, h: 2, xr: [0, 4], yr: [0, 4], pts: [[0, 0], [2, 2], [4, 3]] }],
  steps: [{ say: "One.", focus: "p" }, { say: "First line.\nSecond line." }, { say: "Three." }],
});
/** One small body low in the middle: no scope. */
const BODY = JSON.stringify({ v: 1, title: "Body", world: { w: 12, h: 8 }, items: [{ id: "a", k: "body", at: [6, 1], size: 1 }], steps: [{ say: "S." }] });

const TOKENS = {
  studio: { stage: [0x0b, 0x0c, 0x10], ink: [0xf4, 0xef, 0xea], surface: [0x15, 0x17, 0x1c], rule: [0x6b, 0x71, 0x80], ink3: [0x91, 0x8c, 0x89] },
  paper: { stage: [0xf5, 0xf1, 0xec], ink: [0x1b, 0x17, 0x16], surface: [0xff, 0xfd, 0xfa], rule: [0x85, 0x7b, 0x73], ink3: [0x6b, 0x61, 0x5c] },
};

const near = (p, rgb, tol = 2) => Array.isArray(p) && rgb.every((v, i) => Math.abs(p[i] - v) <= tol);

/** Pixel helpers, defined in the page by both probes. */
function pagePixels(canvas, width, height) {
  const data = canvas.getContext("2d").getImageData(0, 0, width, height).data;
  const px = (x, y) => {
    const i = (Math.floor(y) * width + Math.floor(x)) * 4;
    return [data[i], data[i + 1], data[i + 2]];
  };
  const close = (p, rgb, tol) => Math.abs(p[0] - rgb[0]) <= tol && Math.abs(p[1] - rgb[1]) <= tol && Math.abs(p[2] - rgb[2]) <= tol;
  const each = (r, f) => {
    for (let y = Math.max(0, Math.floor(r.y)); y < Math.min(height, Math.ceil(r.y + r.height)); y++) {
      for (let x = Math.max(0, Math.floor(r.x)); x < Math.min(width, Math.ceil(r.x + r.width)); x++) f(x, y);
    }
  };
  const count = (r, rgb, tol) => {
    let n = 0;
    each(r, (x, y) => { if (close(px(x, y), rgb, tol)) n++; });
    return n;
  };
  /** Up to five pixels of `r` that are not `rgb`. */
  const others = (r, rgb, tol) => {
    const found = [];
    each(r, (x, y) => { if (found.length < 5 && !close(px(x, y), rgb, tol)) found.push([x, y, ...px(x, y)]); });
    return found;
  };
  return { px, count, others };
}

/** Draws an export frame in the page and measures it against the theme's tokens. */
const exportProbe = (req) => session.page.evaluate(({ req, helpers }) => {
  const MG = window.MGWeb.MG;
  const preset = MG.exportPreset(req.preset);
  const canvas = document.createElement("canvas");
  canvas.width = preset.width;
  canvas.height = preset.height;
  const scene = MG.loadScene(new TextEncoder().encode(req.scene), [], {});
  const { layout: L, chip } = MG.drawExportFrame(canvas.getContext("2d"), scene, req.step, 0, MG.themeNamed(req.theme), preset, req.captions);
  const { px, count, others } = new Function(`return ${helpers}`)()(canvas, preset.width, preset.height);
  const t = req.tokens;
  const s = L.safe;
  const parts = MG.captionBar(L.bar, L.unit, L.size.width, L.size.height, req.step, scene.steps.length);
  const outside = [
    { x: 0, y: 0, width: L.size.width, height: s.y - 1 },
    { x: 0, y: s.y + s.height + 1, width: L.size.width, height: L.size.height - (s.y + s.height + 1) },
    { x: 0, y: 0, width: s.x - 1, height: L.size.height },
    { x: s.x + s.width + 1, y: 0, width: L.size.width - (s.x + s.width + 1), height: L.size.height },
  ].filter((r) => r.width > 0 && r.height > 0);
  const mark = parts.wordmarkTrailing
    ? { x: parts.wordmarkX - 320 * L.unit, y: parts.wordmarkY - 16 * L.unit, width: 320 * L.unit, height: 32 * L.unit }
    : { x: parts.wordmarkX, y: parts.wordmarkY, width: 320 * L.unit, height: 36 * L.unit };
  const text = { x: parts.textX, y: parts.textY, width: 400 * L.unit, height: 2 * L.lineHeight };
  return {
    layout: L, chip, parts,
    stray: outside.map((r) => others(r, t.stage, 0)),
    samples: {
      barInside: px(L.bar.x + L.bar.width - 40 * L.unit, L.bar.y + L.bar.height - 16 * L.unit),
      barEdge: px(L.bar.x + L.bar.width / 2, L.bar.y),
      pill: px(parts.pill.x + 10 * L.unit, parts.pill.y + parts.pill.height / 2),
      ticks: parts.ticks.map((r) => px(r.x + r.width / 2, r.y + r.height / 2)),
      chipFill: chip ? px(chip.x + chip.w - 6 * L.unit, chip.y + chip.h / 2) : null,
      chipEdge: chip ? px(chip.x + chip.w / 2, chip.y) : null,
    },
    inked: {
      title: count(L.title, t.ink, 24),
      mark: count(mark, t.ink3, 24),
      text: count(text, t.ink, 24),
      chipText: chip ? count({ x: chip.x, y: chip.y, width: chip.w, height: chip.h }, t.ink, 24) : 0,
    },
  };
}, { req, helpers: pagePixels.toString() });

/** Draws a board in the page and reports the pixels of its top band and safe area. */
const boardProbe = (req) => session.page.evaluate(({ req, helpers }) => {
  const MG = window.MGWeb.MG;
  const [width, height] = req.size;
  const canvas = document.createElement("canvas");
  canvas.width = width;
  canvas.height = height;
  const scene = MG.loadScene(new TextEncoder().encode(req.scene), [], {});
  const { input } = MG.prepareFrame(scene, { width, height, theme: req.theme });
  if (req.scope !== undefined) input.scope = req.scope;
  MG.draw(input, canvas.getContext("2d"), 1);
  const { px, count, others } = new Function(`return ${helpers}`)()(canvas, width, height);
  const unit = Math.max(0.5, Math.min(width, height) / 1080);
  const safe = MG.frameSafeArea(width, height, unit);
  const t = req.tokens;
  const band = { x: 0, y: 0, width, height: safe.y + Math.ceil(1.85 * Math.round(30 * unit)) + 4 };
  // Every non-stage pixel of the top band.
  const ink = [];
  for (let y = 0; y < band.height; y++) {
    for (let x = 0; x < width; x++) {
      const p = px(x, y);
      if (Math.abs(p[0] - t.stage[0]) + Math.abs(p[1] - t.stage[1]) + Math.abs(p[2] - t.stage[2]) > 0) ink.push([x, y]);
    }
  }
  const xs = ink.map((p) => p[0]);
  const ys = ink.map((p) => p[1]);
  return {
    safe, unit, painted: ink.length,
    minX: Math.min(...xs), maxX: Math.max(...xs), minY: Math.min(...ys), maxY: Math.max(...ys),
    surface: count(band, t.surface, 1), rule: count(band, t.rule, 24), others: others(band, t.stage, 0).length,
  };
}, { req, helpers: pagePixels.toString() });

test("the page loads the Bricolage Grotesque and DM Mono files the Swift package ships", async () => {
  assert.deepEqual(await session.page.evaluate(() => window.MGWebFonts), { display: true, mono: true });
});

for (const theme of ["studio", "paper"]) {
  const tokens = TOKENS[theme];

  for (const preset of ["shorts", "lesson"]) {
    test(`${theme} ${preset} export: title, scope chip and caption bar, nothing outside the safe area`, async () => {
      const got = await exportProbe({ scene: PLOT, preset, theme, step: 1, captions: true, tokens });
      const L = got.layout;
      got.stray.forEach((r) => assert.deepEqual(r, [], "pixels outside the safe area"));
      assert.deepEqual(L.titleLines, ["Samples"]);
      assert.deepEqual(L.lines.map((l) => l.length), [1, 2, 1]);
      assert.ok(got.inked.title > 300, `title ink: ${got.inked.title}`);
      assert.ok(got.inked.text > 300, `caption ink: ${got.inked.text}`);
      assert.ok(got.inked.mark > 40, `wordmark ink3: ${got.inked.mark}`);
      // The bar: surface fill and rule edge; the badge in ink; done and current ticks in ink, the rest in rule.
      assert.ok(near(got.samples.barInside, tokens.surface), `bar fill ${got.samples.barInside}`);
      assert.ok(near(got.samples.barEdge, tokens.rule, 48), `bar edge ${got.samples.barEdge}`);
      assert.ok(near(got.samples.pill, tokens.ink), `badge ${got.samples.pill}`);
      assert.equal(got.samples.ticks.length, 3, "one tick per step");
      got.samples.ticks.forEach((p, i) => assert.ok(near(p, i <= 1 ? tokens.ink : tokens.rule, 3), `tick ${i}: ${p}`));
      // The chip: surface fill, rule outline, inked words, on whole pixels inside the scope band.
      assert.ok(got.chip, "a scope chip");
      assert.ok(near(got.samples.chipFill, tokens.surface), `chip fill ${got.samples.chipFill}`);
      assert.ok(near(got.samples.chipEdge, tokens.rule, 48), `chip edge ${got.samples.chipEdge}`);
      assert.ok(got.inked.chipText > 100, `chip words: ${got.inked.chipText}`);
      const band = L.scopeSafe;
      assert.ok(got.chip.x - L.unit >= band.x && got.chip.x + got.chip.w + L.unit <= band.x + band.width + 1e-9, "inside the band");
      assert.equal(got.chip.y, Math.ceil(band.y + L.unit));
      if (preset === "shorts") assert.equal(got.chip.x, Math.ceil(band.x + L.unit), "9:16: the chip leads, under the title");
      else assert.ok(got.chip.x > L.title.x + L.title.width && got.chip.y < L.title.y + L.title.height, "16:9: right of the title");
    });
  }

  test(`${theme} export without captions has no bar, and step 3 of 3 marks all ticks done`, async () => {
    const plain = await exportProbe({ scene: PLOT, preset: "lesson", theme, step: 0, captions: false, tokens });
    assert.equal(plain.layout.bar.height, 0);
    assert.equal(plain.layout.board.y + plain.layout.board.height, plain.layout.safe.y + plain.layout.safe.height);
    const last = await exportProbe({ scene: PLOT, preset: "shorts", theme, step: 2, captions: true, tokens });
    last.samples.ticks.forEach((p, i) => assert.ok(near(p, tokens.ink, 3), `tick ${i}: ${p}`));
  });

  for (const [label, size, leading] of [["9:16", [1080, 1920], true], ["16:9", [1920, 1080], false]]) {
    test(`${theme} ${label} board: the scope chip sits in the safe area's top band`, async () => {
      const got = await boardProbe({ scene: PLOT, size, theme, tokens });
      const { safe, unit } = got;
      assert.ok(got.surface > 1000, `chip fill pixels: ${got.surface}`);
      assert.ok(got.rule > 100, `chip outline pixels: ${got.rule}`);
      assert.ok(got.minX >= safe.x && got.maxX <= safe.x + safe.width, `x ${got.minX}–${got.maxX} in ${safe.x}–${safe.x + safe.width}`);
      assert.ok(got.minY >= safe.y, `y ${got.minY} below ${safe.y}`);
      if (leading) assert.ok(got.minX <= safe.x + 2 * unit, `leading: ${got.minX}`);
      else assert.ok(got.maxX >= safe.x + safe.width - 2 * unit, `trailing: ${got.maxX}`);
    });
  }

  test(`${theme} board: no chip without a scope, or with an empty one`, async () => {
    const none = await boardProbe({ scene: BODY, size: [1080, 1920], theme, tokens });
    assert.equal(none.painted, 0);
    const hidden = await boardProbe({ scene: PLOT, size: [1080, 1920], theme, tokens, scope: "" });
    assert.equal(hidden.painted, 0);
  });

  test(`${theme} 170 x 278 pane: a long scope stays inside the safe area's sides and top`, async () => {
    const got = await boardProbe({ scene: BODY, size: [170, 278], theme, tokens, scope: "Sampled · supplied points across a much longer detail" });
    const { safe } = got;
    assert.ok(got.painted > 0, "a chip");
    assert.ok(got.minX >= safe.x && got.maxX <= safe.x + safe.width, `x ${got.minX}–${got.maxX} in ${safe.x}–${safe.x + safe.width}`);
    assert.ok(got.minY >= safe.y, `y ${got.minY} below ${safe.y}`);
  });
}

test("export requests refuse an unknown preset and a scale other than 1", async () => {
  const r = await session.page.evaluate((scene) => [
    window.MGWeb.render({ scene, preset: "tiktok" }),
    window.MGWeb.render({ scene, preset: "shorts", scale: 2 }),
    window.MGWeb.render({ scene, preset: "x", theme: "paper", captions: true }),
  ].map((x) => (x.ok ? { ok: true, step: x.step, png: x.png.length > 0 } : x)), PLOT);
  assert.deepEqual(r[0], { ok: false, reason: "render.preset" });
  assert.deepEqual(r[1], { ok: false, reason: "render.scale" });
  assert.deepEqual(r[2], { ok: true, step: 0, png: true });
});

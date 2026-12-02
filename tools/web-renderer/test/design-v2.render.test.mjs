// SPDX-License-Identifier: Apache-2.0
// Design v2 focus parity in a real canvas (Swift `MGCanvasRenderer`): the Paper ring is ink and never amber, the
// Studio ring is amber, the ring draws on with `focusMotion`, and no ring shows before it starts.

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

const SCENE = JSON.stringify({
  v: 1, title: "Focus", world: { w: 12, h: 8 },
  items: [{ id: "a", k: "body", at: [4, 4], size: 1.5 }, { id: "b", k: "body", at: [8, 4], size: 1.5 }],
  steps: [{ say: "Look at this one.", focus: "a" }],
});

/** Pixels within 6 of each colour, drawn at 480 × 320 with `motion` (undefined: settled) and `extra` input fields. */
const count = (theme, motion, colors, scene = SCENE, extra = {}) => session.page.evaluate(({ scene, theme, motion, colors, extra }) => {
  const MG = window.MGWeb.MG;
  const canvas = document.createElement("canvas");
  canvas.width = 480; canvas.height = 320;
  const ctx = canvas.getContext("2d");
  const s = MG.loadScene(new TextEncoder().encode(scene));
  const { input } = MG.prepareFrame(s, { width: 480, height: 320, theme });
  if (motion) input.focusMotion = motion;
  Object.assign(input, extra);
  MG.draw(input, ctx, 1);
  const data = ctx.getImageData(0, 0, 480, 320).data;
  return colors.map(([r, g, b]) => {
    let n = 0;
    for (let i = 0; i < data.length; i += 4) {
      if (Math.abs(data[i] - r) <= 6 && Math.abs(data[i + 1] - g) <= 6 && Math.abs(data[i + 2] - b) <= 6) n++;
    }
    return n;
  });
}, { scene, theme, motion, colors, extra });

const AMBER_PAPER = [0xf5, 0xb4, 0x00];
const AMBER_STUDIO = [0xff, 0xbe, 0x2e];
const INK_PAPER = [0x1b, 0x17, 0x16];

test("the Paper focus ring stays ink, never amber", async () => {
  const [ink, amber] = await count("paper", undefined, [INK_PAPER, AMBER_PAPER]);
  assert.ok(ink > 200, `ink ring pixels: ${ink}`);
  assert.equal(amber, 0);
});

test("the Studio focus ring is amber", async () => {
  const [amber] = await count("studio", undefined, [AMBER_STUDIO]);
  assert.ok(amber > 200, `amber ring pixels: ${amber}`);
});

test("the ring draws on with the focus motion and is absent before f37", async () => {
  const MG = await import("../dist/focus-motion.js");
  const [none] = await count("studio", MG.focusMotionAt(30 / 30, false), [AMBER_STUDIO]);
  const [part] = await count("studio", MG.focusMotionAt(39 / 30, false), [AMBER_STUDIO]);
  const [full] = await count("studio", MG.focusMotionAt(46 / 30, false), [AMBER_STUDIO]);
  assert.equal(none, 0);
  assert.ok(part > 0 && part < full, `part ${part} full ${full}`);
});

/**
 * Amber pixels within 3 px of points along the focus ring of SCENE's "a" at frame `f`: the ring's path is the renderer's
 * own (`ringFor` on the target's bounds, 10 u out), and each point is `ringPointAt` an arc length `s`.
 */
const alongRing = (f, lengths) => session.page.evaluate(({ scene, f, lengths }) => {
  const MG = window.MGWeb.MG;
  const canvas = document.createElement("canvas");
  canvas.width = 480; canvas.height = 320;
  const ctx = canvas.getContext("2d");
  const { input } = MG.prepareFrame(MG.loadScene(new TextEncoder().encode(scene)), { width: 480, height: 320, theme: "studio" });
  input.focusMotion = MG.focusMotionAt(f / 30, false);
  MG.draw(input, ctx, 1);
  const unit = Math.max(0.5, 320 / 1080);
  const b = MG.bounds(input.items.find((i) => i.id === "a"), input.items, input.viewport);
  const ring = MG.ringFor({ x: b.x - 10 * unit, y: b.y - 10 * unit, w: b.w + 20 * unit, h: b.h + 20 * unit }, false, 10 * unit);
  const total = MG.ringLength(ring);
  const tip = input.focusMotion.ring * total;
  const data = ctx.getImageData(0, 0, 480, 320).data;
  const amberNear = (p) => {
    let n = 0;
    for (let y = Math.round(p.y) - 3; y <= Math.round(p.y) + 3; y++) {
      for (let x = Math.round(p.x) - 3; x <= Math.round(p.x) + 3; x++) {
        const i = (y * 480 + x) * 4;
        if (Math.abs(data[i] - 0xff) <= 6 && Math.abs(data[i + 1] - 0xbe) <= 6 && Math.abs(data[i + 2] - 0x2e) <= 6) n++;
      }
    }
    return n;
  };
  return { total, tip, counts: lengths.map((s) => amberNear(MG.ringPointAt(ring, typeof s === "number" ? s : s === "end" ? total - 6 : tip + s.fromTip))) };
}, { scene: SCENE, f, lengths });

test("the ring draws on from mid-right, clockwise, up to its tip (Swift trimmedPath)", async () => {
  for (const f of [38, 39, 40, 41, 42]) {
    // Just after the start (down the right side), well behind the tip, well past the tip, just before the start.
    const { total, tip, counts: [start, behind, past, end] } = await alongRing(f, [6, { fromTip: -14 }, { fromTip: 14 }, "end"]);
    assert.ok(tip + 14 < total - 6, `f${f}: tip ${tip} of ${total}`);
    assert.ok(start > 0, `f${f}: drawn just after the start`);
    assert.ok(behind > 0, `f${f}: drawn behind the tip`);
    assert.equal(past, 0, `f${f}: nothing past the tip`);
    assert.equal(end, 0, `f${f}: the stretch before the start is drawn last`);
  }
  const { counts: [settled] } = await alongRing(46, ["end"]);
  assert.ok(settled > 0, "settled at f46: the whole ring");
});

const PLOT = JSON.stringify({
  v: 1, title: "Plot", world: { w: 12, h: 8 },
  items: [
    { id: "p", k: "plot", at: [1, 1], w: 8, h: 5, xr: [0, 4], yr: [0, 4], pts: [[0, 0], [1, 1], [2, 2], [3, 3], [4, 4]] },
    { id: "dot", k: "body", at: [10.5, 6], size: 0.8 },
  ],
  steps: [{ say: "The samples.", focus: "p" }],
});

test("a focused plot draws its point ring, with the motion (Swift parity)", async () => {
  const MG = await import("../dist/focus-motion.js");
  const [settled] = await count("studio", undefined, [AMBER_STUDIO], PLOT);
  const [before] = await count("studio", MG.focusMotionAt(30 / 30, false), [AMBER_STUDIO], PLOT);
  const [part] = await count("studio", MG.focusMotionAt(39 / 30, false), [AMBER_STUDIO], PLOT);
  assert.ok(settled > 20, `plot ring pixels: ${settled}`);
  assert.equal(before, 0);
  assert.ok(part > 0 && part < settled, `part ${part} settled ${settled}`);
});

test("the old ring and wash fade out inside the six-frame window", async () => {
  const MG = await import("../dist/focus-motion.js");
  const WASH_STUDIO = [0x48, 0x3c, 0x20];
  const leaving = { focus: "b", leavingFocus: "a" };
  const [ringAt0, washAt0] = await count("studio", MG.focusMotionAt(0, false), [AMBER_STUDIO, WASH_STUDIO], SCENE, leaving);
  const [ringAt3] = await count("studio", MG.focusMotionAt(3 / 30, false), [AMBER_STUDIO], SCENE, leaving);
  const [ringAt6, washAt6] = await count("studio", MG.focusMotionAt(6 / 30, false), [AMBER_STUDIO, WASH_STUDIO], SCENE, leaving);
  assert.ok(ringAt0 > 200, `old ring at f0: ${ringAt0}`);
  assert.ok(washAt0 > 0, `old wash at f0: ${washAt0}`); // the band between the mark and its ring
  assert.ok(ringAt3 < ringAt0, `fading at f3: ${ringAt3} < ${ringAt0}`);
  assert.equal(ringAt6, 0);
  assert.equal(washAt6, 0);
  const [plotRing] = await count("studio", MG.focusMotionAt(0, false), [AMBER_STUDIO], PLOT, { focus: "dot", leavingFocus: "p" });
  assert.ok(plotRing > 20, `old plot ring at f0: ${plotRing}`);
});

const VECTOR = JSON.stringify({
  v: 1, title: "Push", world: { w: 12, h: 8 },
  items: [{ id: "dot", k: "body", at: [4, 4], size: 1 }, { id: "push", k: "vector", from: [4, 4], angle: 0, len: 4 }],
  steps: [{ say: "Follow the force.", focus: "push" }],
});

test("a focused vector takes the ring colour: Paper ink, Studio amber", async () => {
  const [ink, amber] = await count("paper", undefined, [INK_PAPER, AMBER_PAPER], VECTOR);
  assert.ok(ink > 100, `ink vector pixels: ${ink}`);
  assert.equal(amber, 0);
  const [studioAmber] = await count("studio", undefined, [AMBER_STUDIO], VECTOR);
  assert.ok(studioAmber > 100, `amber vector pixels: ${studioAmber}`);
});

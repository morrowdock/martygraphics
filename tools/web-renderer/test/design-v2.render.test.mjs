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

/** Pixels within 6 of each colour, drawn at 480 × 320 with `motion` (undefined: settled). */
const count = (theme, motion, colors) => session.page.evaluate(({ scene, theme, motion, colors }) => {
  const MG = window.MGWeb.MG;
  const canvas = document.createElement("canvas");
  canvas.width = 480; canvas.height = 320;
  const ctx = canvas.getContext("2d");
  const s = MG.loadScene(new TextEncoder().encode(scene));
  const { input } = MG.prepareFrame(s, { width: 480, height: 320, theme });
  if (motion) input.focusMotion = motion;
  MG.draw(input, ctx, 1);
  const data = ctx.getImageData(0, 0, 480, 320).data;
  return colors.map(([r, g, b]) => {
    let n = 0;
    for (let i = 0; i < data.length; i += 4) {
      if (Math.abs(data[i] - r) <= 6 && Math.abs(data[i + 1] - g) <= 6 && Math.abs(data[i + 2] - b) <= 6) n++;
    }
    return n;
  });
}, { scene: SCENE, theme, motion, colors });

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

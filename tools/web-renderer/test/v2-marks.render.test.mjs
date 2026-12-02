// SPDX-License-Identifier: Apache-2.0
// The design v2 marks in a real canvas, as the Swift board draws them in Studio and Paper (`MGCanvasRenderer` v2
// branches): nodes in `objectFill` with no glow, bodies at 25 % of their hue with a blue 4 u outline, text in `ink`,
// a plot with no panel and its first series in blue, and a highlight shown only through the focus treatment. The
// classic theme keeps its look (the snapshot tests).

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

const W = 1920;
const H = 1080;
const TOKENS = {
  studio: { stage: [0x0b, 0x0c, 0x10], ink: [0xf4, 0xef, 0xea], objectFill: [0x24, 0x35, 0x4e], blue: [0x5a, 0x9f, 0xff], red: [0xe2, 0x49, 0x47], ring: [0xff, 0xbe, 0x2e], line: [0x2b, 0x2f, 0x38] },
  paper: { stage: [0xf5, 0xf1, 0xec], ink: [0x1b, 0x17, 0x16], objectFill: [0xde, 0xe9, 0xf6], blue: [0x11, 0x70, 0xe0], red: [0xc2, 0x27, 0x2d], ring: [0x1b, 0x17, 0x16], line: [0xdc, 0xd4, 0xcb] },
};
const near = (p, rgb, tol = 2) => rgb.every((v, i) => Math.abs(p[i] - v) <= tol);
const mix = (a, b, t) => a.map((v, i) => Math.round(v * (1 - t) + b[i] * t));

/**
 * Draws `scene` at 1920 × 1080 in `theme`. Returns the pixels at `points` ([id, dx, dy]: the item's screen point plus an
 * offset in world units, y down) and, for `boxes` ([id, dx, dy, w, h, rgb, tol], also in world units), how many pixels
 * are within `tol` of `rgb`.
 */
const probe = (scene, theme, points, boxes = []) => session.page.evaluate(({ scene, theme, points, boxes, W, H }) => {
  const MG = window.MGWeb.MG;
  const canvas = document.createElement("canvas");
  canvas.width = W;
  canvas.height = H;
  const ctx = canvas.getContext("2d");
  const { input } = MG.prepareFrame(MG.loadScene(new TextEncoder().encode(scene)), { width: W, height: H, theme });
  MG.draw(input, ctx, 1);
  const data = ctx.getImageData(0, 0, W, H).data;
  const px = (x, y) => {
    const i = (Math.round(y) * W + Math.round(x)) * 4;
    return [data[i], data[i + 1], data[i + 2]];
  };
  const at = (id) => input.viewport.point(input.items.find((i) => i.id === id).pts[0]);
  const k = input.viewport.scale;
  return {
    points: points.map(([id, dx, dy]) => { const c = at(id); return px(c.x + dx * k, c.y + dy * k); }),
    boxes: boxes.map(([id, dx, dy, w, h, rgb, tol]) => {
      const c = at(id);
      let n = 0;
      for (let y = Math.round(c.y + dy * k); y < Math.round(c.y + (dy + h) * k); y++) {
        for (let x = Math.round(c.x + dx * k); x < Math.round(c.x + (dx + w) * k); x++) {
          const p = px(x, y);
          if (Math.abs(p[0] - rgb[0]) <= tol && Math.abs(p[1] - rgb[1]) <= tol && Math.abs(p[2] - rgb[2]) <= tol) n++;
        }
      }
      return n;
    }),
  };
}, { scene, theme, points, boxes, W, H });

const NODE = JSON.stringify({ v: 1, world: { w: 12, h: 8 }, items: [{ id: "a", k: "node", at: [4, 4], r: 1, text: "A" }], steps: [{ say: "S." }] });
const BODY = JSON.stringify({ v: 1, world: { w: 12, h: 8 }, items: [{ id: "b", k: "body", at: [6, 4], size: 2, color: "blue" }], steps: [{ say: "S." }] });
const TEXT = JSON.stringify({ v: 1, world: { w: 12, h: 8 }, items: [{ id: "t", k: "text", at: [6, 4], text: "Measured", color: "red" }], steps: [{ say: "S." }] });
const PLOT = JSON.stringify({
  v: 1, world: { w: 12, h: 8 },
  items: [{ id: "p", k: "plot", at: [2, 2], w: 8, h: 4, xr: [0, 4], yr: [0, 4], pts: [[0, 0], [4, 4]], color: "teal" }],
  steps: [{ say: "S." }],
});
const HIGHLIGHT = JSON.stringify({
  v: 1, world: { w: 12, h: 8 },
  items: [{ id: "a", k: "node", at: [4, 4], r: 1, text: "A" }, { id: "z", k: "node", at: [8, 4], r: 1, text: "Z" }, { id: "h", k: "highlight", target: "a" }],
  steps: [{ say: "S." }],
});

for (const theme of ["studio", "paper"]) {
  const t = TOKENS[theme];

  test(`${theme}: a node is objectFill with no glow, its name in ink`, async () => {
    const r = await probe(NODE, theme, [["a", 0, -0.75], ["a", 0, -1.2]], [["a", -0.3, -0.3, 0.6, 0.6, t.ink, 24]]);
    assert.ok(near(r.points[0], t.objectFill), `fill ${r.points[0]}`);
    assert.ok(near(r.points[1], t.stage, 0), `no glow outside the disc: ${r.points[1]}`);
    assert.ok(r.boxes[0] > 100, `name ink pixels: ${r.boxes[0]}`);
  });

  test(`${theme}: a body is its hue at 25 % with a blue 4 u outline and no glow`, async () => {
    // Side 2 world units: the outline is centred on x + 1; 4 u wide at u = 1 (130.5 px per world unit here).
    const r = await probe(BODY, theme, [["b", 0, 0], ["b", 1 - 1 / 130.5, 0], ["b", 1 + 8 / 130.5, 0]]);
    assert.ok(near(r.points[0], mix(t.stage, t.blue, 0.25), 2), `fill ${r.points[0]} vs ${mix(t.stage, t.blue, 0.25)}`);
    assert.ok(near(r.points[1], t.blue, 6), `outline ${r.points[1]}`);
    assert.ok(near(r.points[2], t.stage, 0), `no glow: ${r.points[2]}`);
  });

  test(`${theme}: text is ink in the v2 face, not the item's hue`, async () => {
    const r = await probe(TEXT, theme, [], [["t", -0.8, -0.2, 1.6, 0.4, t.ink, 24], ["t", -0.8, -0.2, 1.6, 0.4, t.red, 24]]);
    assert.ok(r.boxes[0] > 400, `ink pixels: ${r.boxes[0]}`);
    assert.equal(r.boxes[1], 0, "no hue pixels");
  });

  test(`${theme}: a plot has no panel or glow, and its first series is blue`, async () => {
    // Inside the frame, off the grid lines and the series: the bare stage. The series (teal in the scene) is blue.
    const r = await probe(PLOT, theme, [["p", 0.1, -3.4]], [["p", 0, -4, 8, 4, t.blue, 30]]);
    assert.ok(near(r.points[0], t.stage, 0), `no panel: ${r.points[0]}`);
    assert.ok(r.boxes[0] > 500, `blue series pixels: ${r.boxes[0]}`);
  });

  test(`${theme}: a highlight draws no ring of its own; its target takes the focus ring and the others dim`, async () => {
    const r = await probe(HIGHLIGHT, theme, [["z", 0, -0.75]], [["a", -1.3, -1.3, 2.6, 2.6, t.ring, 8]]);
    assert.ok(r.boxes[0] > 500, `focus ring pixels around the target: ${r.boxes[0]}`);
    // The other node is dimmed (objectFill at 60 % over the stage).
    assert.ok(near(r.points[0], mix(t.stage, t.objectFill, 0.6), 3), `dimmed node ${r.points[0]}`);
  });
}

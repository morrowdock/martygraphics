#!/usr/bin/env node
// SPDX-License-Identifier: Apache-2.0
// Web half of the native↔web frame parity harness (README.md here). Renders every case and web control of cases.json
// with the web prototype in headless, muted Chromium (tools/web-renderer/scripts/browser.mjs) and writes
// OUT/<id>.png, OUT/controls/<id>.png and OUT/manifest.json. Read-only use of tools/web-renderer: build it first.
//
//   node tools/parity/render_web.mjs [--out DIR]     (default tools/parity/out/web)

import { execFileSync } from "node:child_process";
import { createHash } from "node:crypto";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";
import { REPO_ROOT, openRenderer } from "../web-renderer/scripts/browser.mjs";

const HERE = path.dirname(fileURLToPath(import.meta.url));
const spec = JSON.parse(fs.readFileSync(path.join(HERE, "cases.json"), "utf8"));
const outIndex = process.argv.indexOf("--out");
const OUT = path.resolve(outIndex > 0 ? process.argv[outIndex + 1] : path.join(HERE, "out", "web"));

/** One frame drawn in the page the way NativeWebParityFrameTests draws it natively: settled step items at `time`, the
 * full-board viewport, the case theme and focus motion. Returns the PNG data URL or the refusal reason. */
function draw({ scene, step, time, theme, motion, width, height }) {
  const MG = window.MGWeb.MG;
  try {
    const canvas = document.createElement("canvas");
    canvas.width = width;
    canvas.height = height;
    const loaded = MG.loadScene(new TextEncoder().encode(scene));
    const { input, step: shown } = MG.prepareFrame(loaded, { width, height, theme, step, time });
    input.focusMotion = motion.kind === "settled" ? MG.settledFocus : MG.focusMotionAt(motion.frame / 30, motion.kind === "reduce");
    MG.draw(input, canvas.getContext("2d"), 1);
    return { ok: true, step: shown, png: canvas.toDataURL("image/png") };
  } catch (e) {
    return { ok: false, reason: e?.reason ?? String(e) };
  }
}

const byID = new Map(spec.cases.map((c) => [c.id, c]));
const jobs = [
  ...spec.cases.map((c) => ({ c, file: `${c.id}.png` })),
  ...spec.controls.filter((k) => k.override).map((k) => ({ c: { ...byID.get(k.base), ...k.override, id: k.id }, file: `controls/${k.id}.png` })),
];

const commit = (() => {
  try { return execFileSync("git", ["rev-parse", "HEAD"], { cwd: REPO_ROOT, encoding: "utf8" }).trim(); } catch { return "unknown"; }
})();
fs.mkdirSync(path.join(OUT, "controls"), { recursive: true });
const session = await openRenderer();
const frames = [];
let failed = false;
try {
  for (const { c, file } of jobs) {
    const scene = fs.readFileSync(path.join(REPO_ROOT, c.scene), "utf8");
    const r = await session.page.evaluate(draw, { scene, step: c.step, time: c.time, theme: c.theme, motion: c.motion, width: spec.width, height: spec.height });
    if (!r.ok) {
      console.error(`${c.id}: refused: ${r.reason}`);
      failed = true;
      continue;
    }
    const png = Buffer.from(r.png.slice(r.png.indexOf(",") + 1), "base64");
    fs.writeFileSync(path.join(OUT, file), png);
    frames.push({ id: c.id, file, width: spec.width, height: spec.height, step: r.step, sha256: createHash("sha256").update(png).digest("hex") });
  }
  if (session.errors.length) throw new Error(session.errors.join("\n"));
  const manifest = {
    renderer: "web", commit, platform: `${os.type()} ${os.release()} ${os.arch()}`, node: process.version,
    chromium: session.browser.version(), frames,
  };
  fs.writeFileSync(path.join(OUT, "manifest.json"), JSON.stringify(manifest, null, 2) + "\n");
  console.log(`wrote ${frames.length} frames to ${OUT}`);
} finally {
  await session.close();
}
process.exit(failed ? 1 : 0);

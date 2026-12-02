// SPDX-License-Identifier: Apache-2.0
// Browser entry point: validates scene bytes with the Swift rules and draws one settled frame into a canvas: a board,
// or a board export with its title, scope chip and caption bar (`preset`).
// The CLI (render.mjs) loads web/render.html, which calls `MGWeb.render` through Playwright.

import { exportPreset } from "./chrome.js";
import { MGError, fail } from "./errors.js";
import { drawExportFrame } from "./export.js";
import { type FrameOptions, loadScene, prepareFrame, resolveStep, themeNamed } from "./frame.js";
import { SHADOW_BLUR_PER_RADIUS, setShadowBlurPerRadius } from "./gfx.js";
import { draw } from "./renderer.js";
import { board } from "./theme.js";

export interface RenderRequest extends FrameOptions {
  /** Scene JSON text (UTF-8 is re-encoded from the string, so pass the file text unchanged). */
  scene: string;
  /** Patch JSON texts applied in order before rendering. */
  patches?: string[];
  /** Opt-in template packs (`graphs`). */
  packs?: string[];
  /** Device pixels per point. The PNG is width*scale × height*scale. */
  scale?: number;
  /**
   * Overrides the shadow calibration (canvas blur per SwiftUI shadow radius) for this render only. The previous value
   * is restored when the call returns, whether it draws or refuses.
   */
  shadowBlurPerRadius?: number;
  /**
   * Frame the step as a board export (Swift `MGBoardExport`): "shorts" (1080 × 1920), "x" (1080 × 1080) or "lesson"
   * (1920 × 1080). The preset sets the size at one pixel per point, so `width`, `height` and `scale` are ignored (a
   * scale other than 1 is refused). The theme defaults to Studio, as Swift's export does.
   */
  preset?: string;
  /** Burn the step caption into a caption bar. Default: on for "shorts" only, as Swift. */
  captions?: boolean;
}

export type RenderResult =
  | { ok: true; step: number; steps: number; title: string; items: number; template: string | null }
  | { ok: false; reason: string };

const encoder = new TextEncoder();

export function render(canvas: HTMLCanvasElement, req: RenderRequest): RenderResult {
  const calibration = SHADOW_BLUR_PER_RADIUS;
  try {
    if (req.shadowBlurPerRadius !== undefined) setShadowBlurPerRadius(req.shadowBlurPerRadius);
    if (req.preset !== undefined) return renderExport(canvas, req);
    const scale = req.scale ?? 1;
    if (!(scale > 0 && scale <= 8)) fail("render.scale");
    const width = req.width * scale;
    const height = req.height * scale;
    if (!(width >= 16 && width <= 8192 && height >= 16 && height <= 8192)) fail("render.size");
    const scene = loadScene(encoder.encode(req.scene), (req.patches ?? []).map((p) => encoder.encode(p)), { packs: req.packs ?? [] });
    const prepared = prepareFrame(scene, req);
    canvas.width = Math.round(width);
    canvas.height = Math.round(height);
    const ctx = canvas.getContext("2d")!;
    ctx.setTransform(scale, 0, 0, scale, 0, 0);
    draw(prepared.input, ctx, scale);
    return { ok: true, step: prepared.step, steps: scene.steps.length, title: scene.title, items: prepared.input.items.length, template: scene.template ?? null };
  } catch (e) {
    if (e instanceof MGError) return { ok: false, reason: e.reason };
    return { ok: false, reason: `render.error: ${(e as Error)?.message ?? String(e)}` };
  } finally {
    setShadowBlurPerRadius(calibration);
  }
}

function renderExport(canvas: HTMLCanvasElement, req: RenderRequest): RenderResult {
  const preset = exportPreset(req.preset!);
  if (req.scale !== undefined && req.scale !== 1) fail("render.scale");
  const scene = loadScene(encoder.encode(req.scene), (req.patches ?? []).map((p) => encoder.encode(p)), { packs: req.packs ?? [] });
  if (scene.is3D) fail("render.3d.unsupported");
  const step = resolveStep(scene, req.step);
  canvas.width = preset.width;
  canvas.height = preset.height;
  const ctx = canvas.getContext("2d")!;
  ctx.setTransform(1, 0, 0, 1, 0, 0);
  const theme = themeNamed(req.theme ?? "studio") ?? board;
  const out = drawExportFrame(ctx, scene, step, req.time ?? 0, theme, preset, req.captions ?? preset.name === "shorts");
  return { ok: true, step, steps: scene.steps.length, title: scene.title, items: out.items, template: scene.template ?? null };
}

export * from "./index.js";

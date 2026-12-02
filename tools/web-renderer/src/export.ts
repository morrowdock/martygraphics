// SPDX-License-Identifier: Apache-2.0
// One frame of a board export (Swift `MGBoardExport.frame`): the board fitted into its rectangle under the title and
// the scope chip and above the step caption bar, on the stage colour. The chrome's geometry is in chrome.ts.

import {
  type ExportLayout, type ExportPreset, canvasMeasure, drawCaptionBar, drawExportTitle, drawScopeChip, exportLayout, scopeText,
} from "./chrome.js";
import { frameUnit } from "./frame-grid.js";
import { fill, rectPath } from "./gfx.js";
import { Viewport, bounds, inset, midX, midY, rect, union, type Rect } from "./layout.js";
import { type MGCamera, type MGItem, type MGScene, P } from "./model.js";
import { draw } from "./renderer.js";
import { type Theme, css } from "./theme.js";
import { frame, itemsAtStep } from "./timeline.js";

const toRect = (r: { x: number; y: number; width: number; height: number }): Rect => rect(r.x, r.y, r.width, r.height);

/**
 * Swift `MGBoardExport.fittedViewport`: the step's items, with the step camera, scaled down (never up) and centred to
 * fit the board rectangle less 64 u of padding (at most a quarter of each side).
 */
export function fittedViewport(scene: MGScene, items: MGItem[], layout: ExportLayout, camera?: MGCamera): Viewport {
  const base = Viewport.fit(layout.size, scene.width, scene.height, camera);
  let box: Rect | null = null;
  for (const item of items) {
    const b = bounds(item, items, base);
    if (b) box = box ? union(box, b) : b;
  }
  if (!box) return base;
  const board = toRect(layout.board);
  const padding = 64 * frameUnit(layout.size.width, layout.size.height);
  const target = inset(board, Math.min(padding, board.w / 4), Math.min(padding, board.h / 4)) ?? board;
  const horizontal = target.w / Math.max(1, box.w);
  const vertical = target.h / Math.max(1, box.h);
  const scale = Math.max(0.001, base.scale * Math.min(1, horizontal, vertical));
  const dx = (midX(box) - layout.size.width / 2) / base.scale;
  const dy = (layout.size.height / 2 - midY(box)) / base.scale;
  const offsetX = (layout.size.width / 2 - midX(target)) / scale;
  const offsetY = (midY(target) - layout.size.height / 2) / scale;
  return new Viewport(layout.size, scale, P(base.center.x + dx + offsetX, base.center.y + dy + offsetY));
}

export interface ExportFrame {
  layout: ExportLayout;
  scope: string | null;
  /** The scope chip as drawn, or null. */
  chip: Rect | null;
  items: number;
}

/**
 * Draws step `step` of `scene` at `time` as `preset` frames it, into a canvas of the preset's size at one pixel per
 * point. The board is clipped to its rectangle and keeps its labels inside it; the board's own scope chip is replaced
 * by the export's, placed in the title's band. Throws `board.export.captionLayout` like Swift.
 */
export function drawExportFrame(ctx: CanvasRenderingContext2D, scene: MGScene, step: number, time: number, theme: Theme,
                                preset: ExportPreset, burnCaptions: boolean, dpr = 1): ExportFrame {
  const v2 = theme.surface !== undefined;
  const scope = scopeText(scene);
  const layout = exportLayout(scene, { preset, v2, burnCaptions, scope }, canvasMeasure(ctx));
  const current = scene.steps[step];
  const items = frame(scene, itemsAtStep(scene, step), time);
  const viewport = fittedViewport(scene, items, layout, current?.camera ?? scene.camera);
  const full = rect(0, 0, layout.size.width, layout.size.height);
  fill(ctx, rectPath(full), css(theme.backgroundTop));
  const board = toRect(layout.board);
  ctx.save();
  const clip = new Path2D();
  clip.rect(board.x, board.y, board.w, board.h);
  ctx.clip(clip);
  draw({ scene, items, viewport, theme, focus: current?.focus, time, scope: "", drawsBackground: false,
    labelBounds: v2 ? board : undefined }, ctx, dpr);
  ctx.restore();
  const chip = scope === null ? null
    : drawScopeChip(ctx, theme, scope, layout.scopeSafe, layout.size, frameUnit(layout.size.width, layout.size.height))?.chip ?? null;
  if (v2) drawExportTitle(ctx, theme, layout);
  if (burnCaptions && scene.steps.length > 0) drawCaptionBar(ctx, theme, layout, step, scene.steps.length);
  return { layout, scope, chip, items: items.length };
}

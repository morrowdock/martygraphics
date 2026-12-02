// SPDX-License-Identifier: Apache-2.0
// Design v2 frame chrome, ported from Swift: the scope chip (`MGCanvasRenderer.drawScopeChip`, `MGScopeChipFit`) and a
// board export's title and step caption bar (`MGBoardExport.layout`, `frame` and `drawCaption`,
// `MGFrameGrid.captionBar`), placed on the shared grid (frame-grid.ts). The geometry is pure and checked against
// parity/chrome.json, which FrameChromeTests.swift and BoardExportTests.swift read too. Lengths in output pixels, y down.

import { MGError } from "./errors.js";
import {
  type FrameRect, exportCaption, frameFormat, frameSafeArea, frameType, frameUnit, scopeChipHeight,
} from "./frame-grid.js";
import { V2_METRICS, type V2Face, fill, roundedRect, stroke, v2Font } from "./gfx.js";
import { drawGlyph, scopeIcon, scopeParts } from "./glyphs.js";
import { type Rect, rect } from "./layout.js";
import type { MGScene } from "./model.js";
import { type Theme, color as roleColor, css, opacity, studio } from "./theme.js";
import { graphemes, isWhitespaceOrNewlineScalar, isWhitespaceScalar, trimScalars } from "./unicode.js";

// MARK: scope chip geometry

/** Swift `MGCanvasRenderer.scopeText`: what the scene simplifies or samples, or null. */
export function scopeText(scene: MGScene): string | null {
  if (scene.template === "bst") return "Simplified · binary search tree";
  if (scene.items.some((i) => i.kind === "plot")) return "Sampled · supplied points";
  return null;
}

/** Swift `MGScopeChipFit`. */
export interface ScopeChipFit {
  /** The side padding, each side. */
  padding: number;
  showsIcon: boolean;
  /** The detail as drawn: whole, shortened with "…", or null when it is left out. */
  detail: string | null;
  /** The width of the drawn words, from `measure`. */
  wordsWidth: number;
  /** The chip's width, whole pixels, never more than the band. */
  width: number;
  /** True only when even the kind alone is wider than the chip can be, so it is clipped. */
  clipsKind: boolean;
}

/**
 * Swift `MGScopeChipFit.fit`: 16 u side padding, then 8 u, then the detail shortened from its end with "…" and then
 * left out, then the icon left out; as a last resort the chip takes the whole band and clips the kind. `measure(detail)`
 * is the width of the kind followed by " · " and `detail`, or of the kind alone for null.
 */
export function fitScopeChip(detail: string | null, band: number, unit: number, iconSize: number, iconGap: number,
                             measure: (detail: string | null) => number): ScopeChipFit {
  const room = Math.max(0, band);
  const wide = 16 * unit;
  const tight = 8 * unit;
  const icon = iconSize + iconGap;
  const chip = (words: number, pad: number, withIcon: boolean) => Math.ceil((withIcon ? icon : 0) + words + 2 * pad);
  const result = (text: string | null, words: number, pad: number, withIcon: boolean): ScopeChipFit =>
    ({ padding: pad, showsIcon: withIcon, detail: text, wordsWidth: words, width: chip(words, pad, withIcon), clipsKind: false });
  const whole = measure(detail);
  if (chip(whole, wide, true) <= room) return result(detail, whole, wide, true);
  if (chip(whole, tight, true) <= room) return result(detail, whole, tight, true);
  if (detail !== null && detail !== "") {
    const kept = graphemes(detail);
    while (kept.length > 0) {
      kept.pop();
      const text = trimScalars(kept.join(""), isWhitespaceScalar) + "…";
      const words = measure(text);
      if (chip(words, tight, true) <= room) return result(text, words, tight, true);
    }
  }
  const kind = measure(null);
  if (chip(kind, tight, true) <= room) return result(null, kind, tight, true);
  if (chip(kind, tight, false) <= room) return result(null, kind, tight, false);
  return { padding: tight, showsIcon: false, detail: null, wordsWidth: kind, width: Math.floor(room), clipsKind: true };
}

/** Swift `MGScopeChipFit.band`: the width a chip may take, 1 u inside the safe area's sides. */
export function scopeChipBand(safe: FrameRect, unit: number): number {
  return Math.max(0, (safe.x + safe.width - unit) - (safe.x + unit));
}

/**
 * Swift `MGScopeChipFit.frame`: the chip on whole pixels 1 u inside the safe area's sides and top, at the band's left
 * when `leading` (9:16), else at its right; its width clamped to the band's whole pixels.
 */
export function scopeChipFrame(width: number, height: number, safe: FrameRect, unit: number, leading: boolean): FrameRect {
  const bandMinX = safe.x + unit;
  const bandMaxX = safe.x + safe.width - unit;
  const left = Math.ceil(bandMinX);
  const snapped = Math.floor(bandMaxX) - left;
  const clamped = Math.min(width, Math.max(0, snapped));
  const right = Math.floor(bandMaxX - clamped);
  return { x: leading ? left : Math.max(left, right), y: Math.ceil(safe.y + unit), width: clamped, height };
}

// MARK: caption bar geometry

/** Swift `MGFrameGrid.CaptionBar`. */
export interface CaptionBar {
  pill: FrameRect;
  badgeFont: number;
  ticks: FrameRect[];
  doneTicks: number;
  wordmarkX: number;
  wordmarkY: number;
  wordmarkTrailing: boolean;
  textX: number;
  textY: number;
}

/**
 * Swift `MGFrameGrid.captionBar`: in `bar`, the step badge (152 × 40 u, 28 u in), one tick per step from 12 u after
 * it (8 u, narrower when the steps would pass the tick room), the wordmark's point and the first caption line's top
 * left, for step `step` (0-based) of `steps` in a `width` × `height` export.
 */
export function captionBar(bar: FrameRect, unit: number, width: number, height: number, step: number, steps: number): CaptionBar {
  const portrait = height > width;
  const left = bar.x + 28 * unit;
  const top = bar.y + 28 * unit;
  const badgeSize = width > height ? 30 : 28;
  const pill = { x: left, y: top, width: 152 * unit, height: 40 * unit };
  const middle = pill.y + pill.height / 2;
  const firstTick = pill.x + pill.width + 12 * unit;
  const tickEnd = portrait ? bar.x + bar.width - 230 * unit : left + 256 * unit;
  const count = Math.max(0, steps);
  const stride = Math.min(12 * unit, (tickEnd - firstTick) / Math.max(1, count));
  const ticks: FrameRect[] = [];
  if (stride > 0) {
    const tickWidth = Math.min(8 * unit, stride * 0.7);
    for (let tick = 0; tick < count; tick++) {
      ticks.push({ x: firstTick + tick * stride, y: middle - 4 * unit, width: tickWidth, height: 8 * unit });
    }
  }
  return {
    pill, badgeFont: Math.ceil(badgeSize * unit), ticks, doneTicks: Math.min(count, Math.max(0, step + 1)),
    wordmarkX: portrait ? bar.x + bar.width - 28 * unit : left, wordmarkY: portrait ? middle : top + 48 * unit,
    wordmarkTrailing: portrait, textX: left + (portrait ? 0 : 264 * unit), textY: top + (portrait ? 56 * unit : 0),
  };
}

// MARK: export layout

export type PresetName = "shorts" | "x" | "lesson";

/** Swift `MGExportPreset`: frame size and the platform's own interface, as fractions of each side. */
export interface ExportPreset {
  name: PresetName;
  width: number;
  height: number;
  safeArea: { top: number; left: number; bottom: number; right: number };
}

export const EXPORT_PRESETS: Record<PresetName, ExportPreset> = {
  shorts: { name: "shorts", width: 1080, height: 1920, safeArea: { top: 0.1, left: 0.06, bottom: 0.22, right: 0.18 } },
  x: { name: "x", width: 1080, height: 1080, safeArea: { top: 0.05, left: 0.05, bottom: 0.12, right: 0.05 } },
  lesson: { name: "lesson", width: 1920, height: 1080, safeArea: { top: 0, left: 0, bottom: 0, right: 0 } },
};

export function exportPreset(name: string): ExportPreset {
  if (!Object.prototype.hasOwnProperty.call(EXPORT_PRESETS, name)) throw new MGError("render.preset");
  return EXPORT_PRESETS[name as PresetName];
}

/** Swift `MGBoardExport.Layout`. */
export interface ExportLayout {
  size: { width: number; height: number };
  unit: number;
  board: FrameRect;
  safe: FrameRect;
  title: FrameRect;
  titleLines: string[];
  scopeSafe: FrameRect;
  bar: FrameRect;
  lines: string[][];
  lineHeight: number;
}

export interface ExportOptions {
  preset: ExportPreset;
  /** A Studio or Paper theme: the title shows, and the chip and bar take the theme's tokens. */
  v2: boolean;
  /** Burn the step captions into a caption bar (Swift default: Shorts only). */
  burnCaptions: boolean;
  scope: string | null;
}

/** Text widths for the layout: the title in Bricolage 700 and the captions in Bricolage 500, at `size` px. */
export interface ExportMeasure {
  title(text: string, size: number): number;
  caption(text: string, size: number): number;
}

/** The `title` role size (`MGBoardExport.titlePoints`): 84 u in 9:16, 72 u in 1:1 and 16:9. */
export function titlePoints(width: number, height: number, unit: number): number {
  return frameType(frameFormat(width, height), unit).title;
}

/**
 * Swift `MGBoardExport.wrap`: up to `limit` lines of `text`, each no wider than `width`, broken where a typesetter
 * suggests (after spaces and at line feeds; inside a word only when the word alone is too wide). Lines are trimmed; when
 * text remains after the last line, it keeps what fits before a "…". CoreText also breaks after hyphens; this port does
 * not.
 */
export function wrapLines(text: string, width: number, limit: number, measure: (s: string) => number): string[] {
  const g = graphemes(text);
  const n = g.length;
  const space = (c: string) => c !== "\n" && isWhitespaceOrNewlineScalar(c);
  const lines: string[] = [];
  let i = 0;
  while (i < n && lines.length < limit) {
    let end = i;
    let j = i;
    while (j < n) {
      let k = j;
      while (k < n && g[k] !== "\n" && !space(g[k])) k++;
      if (k > j && measure(g.slice(i, k).join("")) > width) break;
      let m = k;
      while (m < n && space(g[m])) m++;
      end = m;
      j = m;
      if (j < n && g[j] === "\n") {
        end = j + 1;
        break;
      }
    }
    if (end === i) {
      if (g[i] === "\n") end = i + 1;
      else {
        let k = i + 1;
        while (k < n && g[k] !== "\n" && !space(g[k]) && measure(g.slice(i, k + 1).join("")) <= width) k++;
        end = k;
      }
    }
    const line = g.slice(i, end).join("");
    i = end;
    let visible = trimScalars(line, isWhitespaceOrNewlineScalar);
    if (lines.length === limit - 1 && i < n) {
      const kept = graphemes(visible);
      while (kept.length > 0 && measure(kept.join("") + "…") > width) kept.pop();
      visible = kept.join("") + "…";
    }
    lines.push(visible);
  }
  return lines;
}

/**
 * Swift `MGBoardExport.layout(theme:)`: the design safe area (Shorts also keep clear of the platform's action rail), the
 * title band, the scope chip's band, the caption bar at the bottom of the safe area and the board between them.
 * Throws `board.export.captionLayout` when the captions do not fit.
 */
export function exportLayout(scene: MGScene, opts: ExportOptions, measure: ExportMeasure): ExportLayout {
  const { preset } = opts;
  const size = { width: preset.width, height: preset.height };
  const unit = Math.min(size.width, size.height) / 1080;
  const standard = frameSafeArea(size.width, size.height, unit);
  let safe = standard;
  if (preset.name === "shorts") {
    const x0 = Math.ceil(preset.safeArea.left * size.width);
    const x1 = Math.floor(size.width - preset.safeArea.right * size.width);
    const left = Math.max(standard.x, x0);
    const right = Math.min(standard.x + standard.width, x0 + Math.max(0, x1 - x0));
    safe = { x: left, y: standard.y, width: Math.max(0, right - left), height: standard.height };
  }
  const boardUnit = frameUnit(size.width, size.height);
  const scope = opts.scope;
  const scopeBand = scope === null ? 0 : 97 * boardUnit;
  const portrait = size.height > size.width;
  const showTitle = opts.v2 && scene.title !== "";
  const titleHeight = showTitle ? (portrait ? 184 : 96) * unit : 0;
  const titleWidth = !portrait && scope !== null ? safe.width * 0.54 : safe.width;
  const title = { x: safe.x, y: safe.y, width: titleWidth, height: titleHeight };
  const points = titlePoints(size.width, size.height, unit);
  const titleLines = showTitle
    ? wrapLines(scene.title, titleWidth - 8 * unit, portrait ? 2 : 1, (s) => measure.title(s, points))
    : [];
  const titleGap = portrait && showTitle && scope !== null ? 16 * unit : 0;
  const scopeOffset = portrait ? titleHeight + titleGap : 0;
  let scopeSafe: FrameRect;
  if (!portrait && showTitle && scope !== null) {
    const chipLeft = title.x + title.width + 12 * unit;
    scopeSafe = { x: chipLeft, y: safe.y, width: Math.max(0, safe.x + safe.width - chipLeft), height: safe.height };
  } else {
    scopeSafe = { x: safe.x, y: safe.y + scopeOffset, width: safe.width, height: safe.height };
  }
  const top = safe.y + Math.max(titleHeight, scopeOffset + scopeBand);
  const full = { x: safe.x, y: top, width: safe.width, height: Math.max(0, safe.y + safe.height - top) };
  const base = { size, unit, safe, title, titleLines, scopeSafe };
  if (!opts.burnCaptions || scene.steps.length === 0) {
    return { ...base, board: full, bar: { x: 0, y: 0, width: 0, height: 0 }, lines: [], lineHeight: 0 };
  }
  const fontSize = Math.ceil(exportCaption(unit));
  const lineHeight = Math.ceil(fontSize * 1.25);
  const badgeWidth = portrait ? 0 : 264 * unit;
  const captionWidth = safe.width - badgeWidth - 60 * unit;
  if (captionWidth < fontSize || safe.height <= 0) throw new MGError("board.export.captionLayout");
  const lines = scene.steps.map((s) => wrapLines(s.say, captionWidth, portrait ? 3 : 2, (t) => measure.caption(t, fontSize)));
  const longest = Math.max(0, ...lines.map((l) => l.length));
  const badgeHeight = portrait ? 56 * unit : 0;
  const barHeight = Math.ceil(Math.max(128 * unit, 56 * unit + longest * lineHeight + badgeHeight));
  const bar = { x: safe.x, y: safe.y + safe.height - barHeight, width: safe.width, height: barHeight };
  const boardHeight = Math.floor(bar.y - 25 * unit);
  if (!(bar.height <= safe.height) || !(boardHeight > top)) throw new MGError("board.export.captionLayout");
  return { ...base, board: { x: safe.x, y: top, width: safe.width, height: boardHeight - top }, bar, lines, lineHeight };
}

// MARK: drawing

/** Text measured in a v2 face on `ctx`. */
export function measureText(ctx: CanvasRenderingContext2D, face: V2Face, weight: number, size: number, text: string): number {
  ctx.save();
  ctx.font = v2Font(face, weight, size);
  const w = ctx.measureText(text).width;
  ctx.restore();
  return w;
}

/** `measure` for `exportLayout` from the canvas fonts. */
export function canvasMeasure(ctx: CanvasRenderingContext2D): ExportMeasure {
  return {
    title: (s, size) => measureText(ctx, "display", 700, size, s),
    caption: (s, size) => measureText(ctx, "display", 500, size, s),
  };
}

interface TextRun {
  text: string;
  face: V2Face;
  weight: number;
  color: string;
}

/**
 * Text runs on one line with SwiftUI's line box: the tallest ascent and descent of the faces in it. `y` is the box's
 * top (`top`), or its vertical centre (`centre`), as SwiftUI's `.topLeading` and `.leading` anchors place it.
 */
function drawRuns(ctx: CanvasRenderingContext2D, runs: TextRun[], size: number, x: number, y: number, align: "top" | "centre",
                  trailing = false): void {
  const ascent = Math.max(...runs.map((r) => V2_METRICS[r.face].ascent)) * size;
  const descent = Math.max(...runs.map((r) => V2_METRICS[r.face].descent)) * size;
  const baseline = align === "top" ? y + ascent : y - (ascent + descent) / 2 + ascent;
  ctx.save();
  ctx.textAlign = "left";
  ctx.textBaseline = "alphabetic";
  const widths = runs.map((r) => {
    ctx.font = v2Font(r.face, r.weight, size);
    return ctx.measureText(r.text).width;
  });
  let at = trailing ? x - widths.reduce((a, b) => a + b, 0) : x;
  runs.forEach((r, i) => {
    ctx.font = v2Font(r.face, r.weight, size);
    ctx.fillStyle = r.color;
    ctx.fillText(r.text, at, baseline);
    at += widths[i];
  });
  ctx.restore();
}

/**
 * Swift `drawScopeChip`: the pill (`surface`, 2 u `rule` outline), its icon and its words (the kind in Bricolage 600
 * `ink`, " · detail" in DM Mono `ink2`), placed in `safe` by `fitScopeChip` and `scopeChipFrame`. The caption size is
 * round(30 u), u the board unit of `size`. Returns the chip and, for label placement, the chip grown by its 25 u
 * keep-out (Swift's return value); null for a theme without v2 tokens or an empty scope.
 */
export function drawScopeChip(ctx: CanvasRenderingContext2D, theme: Theme, scope: string, safe: FrameRect,
                              size: { width: number; height: number }, unit: number): { chip: Rect; keepOut: Rect } | null {
  if (!theme.surface || !theme.rule || scope === "") return null;
  const { kind, detail } = scopeParts(scope);
  const caption = Math.max(1, Math.round(30 * unit));
  const iconGap = 10 * unit;
  const words = (d: string | null) => measureText(ctx, "display", 600, caption, kind)
    + (d === null ? 0 : measureText(ctx, "mono", 400, caption, " · " + d));
  const fit = fitScopeChip(detail, scopeChipBand(safe, unit), unit, caption, iconGap, words);
  const placed = scopeChipFrame(fit.width, scopeChipHeight(caption), safe, unit, size.height > size.width);
  const chip = rect(placed.x, placed.y, placed.width, placed.height);
  const pill = roundedRect(chip, chip.h / 2);
  fill(ctx, pill, css(theme.surface));
  stroke(ctx, pill, css(theme.rule), { width: 2 * unit });
  const middle = chip.y + chip.h / 2;
  let wordsX = chip.x + fit.padding;
  if (fit.showsIcon) {
    const glyph = scopeIcon(kind);
    drawGlyph(ctx, glyph, wordsX, middle - caption / 2, caption, css(glyph === "solved" ? roleColor(theme, "good") : theme.ink));
    wordsX += caption + iconGap;
  }
  ctx.save();
  if (fit.clipsKind) {
    const clip = new Path2D();
    clip.rect(chip.x + fit.padding, chip.y, Math.max(0, chip.w - 2 * fit.padding), chip.h);
    ctx.clip(clip);
  }
  const runs: TextRun[] = [{ text: kind, face: "display", weight: 600, color: css(theme.ink) }];
  if (fit.detail !== null) runs.push({ text: " · " + fit.detail, face: "mono", weight: 400, color: css(theme.subtleInk) });
  drawRuns(ctx, runs, caption, wordsX, middle, "centre");
  ctx.restore();
  const keepOut = (24 + 1) * unit;
  return { chip, keepOut: rect(chip.x - keepOut, chip.y - keepOut, chip.w + 2 * keepOut, chip.h + 2 * keepOut) };
}

/** Swift `MGBoardExport.frame`'s title: Bricolage 700 at the `title` size in `ink`, one line every 88 u. */
export function drawExportTitle(ctx: CanvasRenderingContext2D, theme: Theme, layout: ExportLayout): void {
  if (!(layout.title.width > 0 && layout.title.height > 0)) return;
  const points = titlePoints(layout.size.width, layout.size.height, layout.unit);
  layout.titleLines.forEach((line, i) => {
    drawRuns(ctx, [{ text: line, face: "display", weight: 700, color: css(theme.ink) }], points,
      layout.title.x, layout.title.y + i * 88 * layout.unit, "top");
  });
}

/**
 * Swift `MGBoardExport.drawCaption`: the bar (`surface`, radius 28 u, 2 u `rule` edge), the step badge (`ink` pill, the
 * step and total in DM Mono `stage`, the total at 60 %), one tick per step (done and current in `ink`, the rest in
 * `rule`), the "MartyGraphics" wordmark in DM Mono `ink3` and the caption lines in Bricolage 500 `ink`. A theme without
 * v2 tokens takes Studio's, as Swift does.
 */
export function drawCaptionBar(ctx: CanvasRenderingContext2D, theme: Theme, layout: ExportLayout, step: number, steps: number): void {
  const u = layout.unit;
  const bar = rect(layout.bar.x, layout.bar.y, layout.bar.width, layout.bar.height);
  if (!(bar.w > 0 && bar.h > 0)) return;
  const surface = theme.surface ?? studio.surface!;
  const rule = theme.rule ?? studio.rule!;
  const ink3 = theme.ink3 ?? studio.ink3!;
  const panel = roundedRect(bar, 28 * u);
  fill(ctx, panel, css(surface));
  stroke(ctx, panel, css(rule), { width: 2 * u });
  const parts = captionBar(layout.bar, u, layout.size.width, layout.size.height, step, steps);
  const pill = rect(parts.pill.x, parts.pill.y, parts.pill.width, parts.pill.height);
  fill(ctx, roundedRect(pill, 18 * u), css(theme.ink));
  const stage = theme.backgroundTop;
  drawRuns(ctx, [
    { text: String(step + 1), face: "mono", weight: 400, color: css(stage) },
    { text: `/${steps}`, face: "mono", weight: 400, color: css(opacity(stage, 0.6)) },
  ], parts.badgeFont, pill.x + pill.w / 2 - (measureText(ctx, "mono", 400, parts.badgeFont, `${step + 1}/${steps}`) / 2),
  pill.y + pill.h / 2, "centre");
  parts.ticks.forEach((t, i) => fill(ctx, roundedRect(rect(t.x, t.y, t.width, t.height), 2 * u), css(i < parts.doneTicks ? theme.ink : rule)));
  drawRuns(ctx, [{ text: "MartyGraphics", face: "mono", weight: 400, color: css(ink3) }], parts.badgeFont,
    parts.wordmarkX, parts.wordmarkY, parts.wordmarkTrailing ? "centre" : "top", parts.wordmarkTrailing);
  const fontSize = Math.ceil(exportCaption(u));
  (layout.lines[step] ?? []).forEach((line, i) => {
    drawRuns(ctx, [{ text: line, face: "display", weight: 500, color: css(theme.ink) }], fontSize,
      parts.textX, parts.textY + i * layout.lineHeight, "top");
  });
}

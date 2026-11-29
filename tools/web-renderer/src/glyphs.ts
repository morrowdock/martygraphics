// SPDX-License-Identifier: Apache-2.0
// Port of `MGGlyph` (Sources/MartyGraphics/MGGlyph.swift): the design v2 glyph set, drawn as strokes at one weight
// instead of font characters. Both sides are checked against parity/glyphs.json.

export type Glyph = "check" | "cross" | "solved" | "simplified";

export interface GlyphShape {
  /** Open polylines, 0...1 in a square box, y down; stroked with round caps and joins. */
  polylines: [number, number][][];
  /** An outline circle inset by half the stroke. */
  circle: boolean;
  /** The right half of that circle, filled. */
  halfFill: boolean;
}

const SHAPES: Record<Glyph, GlyphShape> = {
  check: { polylines: [[[0.10, 0.54], [0.38, 0.82], [0.90, 0.25]]], circle: false, halfFill: false },
  cross: { polylines: [[[0.18, 0.18], [0.82, 0.82]], [[0.82, 0.18], [0.18, 0.82]]], circle: false, halfFill: false },
  solved: { polylines: [[[0.28, 0.52], [0.44, 0.68], [0.73, 0.36]]], circle: true, halfFill: false },
  simplified: { polylines: [], circle: true, halfFill: true },
};

const SPOKEN: Record<Glyph, string> = { check: "Correct", cross: "Wrong", solved: "Solved", simplified: "Simplified" };

export const glyphShape = (g: Glyph): GlyphShape => SHAPES[g];
/** The word a text alternative uses; a status word or scope kind always sits beside the glyph. */
export const glyphSpokenName = (g: Glyph): string => SPOKEN[g];
/** One stroke weight for every glyph `size` px across: 9 %, never under 2 px. */
export const glyphStrokeWidth = (size: number): number => Math.max(2, 0.09 * size);
export const statusGlyphSize = (textSize: number): number => Math.round(0.72 * textSize);
export const statusGlyphGap = (textSize: number): number => Math.round(0.3 * textSize);
export const scopeIcon = (kind: string): Glyph => (kind === "Solved" ? "solved" : "simplified");
/**
 * Swift `MGGlyph.statusRole`: the colour role of a status glyph and its arrow. ✓ is `positive` (`good`), ✕ is
 * `negative` (`red`: Studio #E24947, Paper #C2272D); the word beside it stays ink. Null for the scope icons.
 */
export const statusRole = (g: Glyph): "good" | "red" | null => (g === "check" ? "good" : g === "cross" ? "red" : null);

export function scopeParts(scope: string): { kind: string; detail: string | null } {
  const at = scope.indexOf(" · ");
  return at < 0 ? { kind: scope, detail: null } : { kind: scope.slice(0, at), detail: scope.slice(at + 3) };
}

/** Draws the glyph in the square of side `size` at (`x`, `y`). */
export function drawGlyph(ctx: CanvasRenderingContext2D, g: Glyph, x: number, y: number, size: number, color: string): void {
  const s = SHAPES[g];
  const w = glyphStrokeWidth(size);
  ctx.save();
  ctx.strokeStyle = color;
  ctx.fillStyle = color;
  ctx.lineWidth = w;
  ctx.lineCap = "round";
  ctx.lineJoin = "round";
  ctx.beginPath();
  for (const line of s.polylines) {
    line.forEach(([px, py], i) => (i === 0 ? ctx.moveTo(x + px * size, y + py * size) : ctx.lineTo(x + px * size, y + py * size)));
  }
  const r = size / 2 - w / 2;
  if (s.circle) {
    ctx.moveTo(x + size / 2 + r, y + size / 2);
    ctx.arc(x + size / 2, y + size / 2, r, 0, 2 * Math.PI);
  }
  ctx.stroke();
  if (s.halfFill) {
    ctx.beginPath();
    ctx.arc(x + size / 2, y + size / 2, r, -Math.PI / 2, Math.PI / 2, false);
    ctx.closePath();
    ctx.fill();
  }
  ctx.restore();
}

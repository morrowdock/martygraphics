// SPDX-License-Identifier: Apache-2.0
// Port of `MGFrameGrid` (Sources/MartyGraphics/MGFrameGrid.swift): the design v2 safe area, type table and chip
// metrics shared by every surface. Both sides are checked against parity/frame-grid.json. Lengths in output pixels.

export type FrameFormat = "portrait" | "square" | "landscape";

export interface FrameRect {
  x: number;
  y: number;
  width: number;
  height: number;
}

export interface FrameType {
  title: number; titleLine: number;
  step: number; stepLine: number;
  label: number; labelLine: number;
  value: number; valueLine: number;
  caption: number; captionLine: number;
  floor: number;
}

export function frameFormat(width: number, height: number): FrameFormat {
  if (height > width) return "portrait";
  return width > height ? "landscape" : "square";
}

/** u = short side ÷ 1080, floored at 0.5. */
export function frameUnit(width: number, height: number): number {
  return Math.max(0.5, Math.min(width, height) / 1080);
}

/** 9:16 220 / 64 / 420 / 64, 1:1 64 all round, 16:9 64 / 96 / 64 / 96 (top, right, bottom, left, in u). */
export function frameSafeArea(width: number, height: number, unit: number, presenter = false): FrameRect {
  const f = frameFormat(width, height);
  const side = (f === "landscape" && !presenter ? 96 : 64) * unit;
  const top = (f === "portrait" ? 220 : 64) * unit;
  const bottom = (f === "portrait" ? 420 : 64) * unit;
  const left = side + (presenter ? width * 0.45 : 0);
  return { x: left, y: top, width: Math.max(0, width - left - side), height: Math.max(0, height - top - bottom) };
}

const TYPE: Record<FrameFormat, FrameType> = {
  portrait: { title: 84, titleLine: 88, step: 44, stepLine: 54, label: 40, labelLine: 46, value: 38, valueLine: 46, caption: 30, captionLine: 38, floor: 28 },
  square: { title: 72, titleLine: 76, step: 40, stepLine: 50, label: 36, labelLine: 42, value: 34, valueLine: 42, caption: 28, captionLine: 36, floor: 28 },
  landscape: { title: 72, titleLine: 76, step: 40, stepLine: 50, label: 38, labelLine: 44, value: 36, valueLine: 44, caption: 30, captionLine: 38, floor: 30 },
};

export function frameType(format: FrameFormat, unit: number): FrameType {
  const base = TYPE[format];
  const out = {} as FrameType;
  for (const key of Object.keys(base) as (keyof FrameType)[]) out[key] = base[key] * unit;
  return out;
}

/** The burned-in caption of a board export's caption bar: 40 u in every format (Swift `MGFrameGrid.exportCaption`). */
export const exportCaption = (unit: number): number => 40 * unit;
export const scopeChipHeight = (caption: number): number => Math.ceil(1.85 * caption);
export const readoutHeight = (value: number): number => Math.ceil(1.62 * value);
export const scopeKeepOut = (unit: number): number => 24 * unit + 2 * unit;
export const readoutReach = (unit: number): number => 6 * unit;

export type ReadoutLayer = "ring" | "casing" | "wash";

/** Outermost first: the 3 u ring outside a 3 u stage casing, then the wash; radius = 10 u + outset. */
export function readoutLayers(unit: number): { layer: ReadoutLayer; outset: number; radius: number }[] {
  return [
    { layer: "ring", outset: 6 * unit, radius: 16 * unit },
    { layer: "casing", outset: 3 * unit, radius: 13 * unit },
    { layer: "wash", outset: 0, radius: 10 * unit },
  ];
}

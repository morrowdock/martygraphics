// SPDX-License-Identifier: Apache-2.0
// Port of `MGBezierEasing` and `MGFocusMotion` (Sources/MartyGraphics/MGFocusMotion.swift): the design v2 focus
// choreography at 30 fps. Both sides are checked against parity/focus-motion.json, a table the Swift code generated.

export interface Bezier { x1: number; y1: number; x2: number; y2: number }

export const EASING: Record<"enter" | "move" | "draw" | "exit", Bezier> = {
  enter: { x1: 0.16, y1: 1, x2: 0.3, y2: 1 },
  move: { x1: 0.65, y1: 0, x2: 0.35, y2: 1 },
  draw: { x1: 0.33, y1: 1, x2: 0.68, y2: 1 },
  exit: { x1: 0.4, y1: 0, x2: 1, y2: 1 },
};

const coordinate = (t: number, a: number, b: number) => {
  const s = 1 - t;
  return 3 * s * s * t * a + 3 * s * t * t * b + t * t * t;
};
const slope = (t: number, a: number, b: number) => {
  const s = 1 - t;
  return 3 * s * s * a + 6 * s * t * (b - a) + 3 * t * t * (1 - b);
};

/** The same solver as the Swift side: Newton steps, then bisection. */
export function bezierAt(c: Bezier, x: number): number {
  const p = Number.isNaN(x) ? 0 : Math.min(1, Math.max(0, x));
  if (p === 0 || p === 1) return p;
  let t = p;
  for (let i = 0; i < 8; i++) {
    const error = coordinate(t, c.x1, c.x2) - p;
    if (Math.abs(error) < 1e-7) return coordinate(t, c.y1, c.y2);
    const d = slope(t, c.x1, c.x2);
    if (Math.abs(d) < 1e-6) break;
    t = Math.min(1, Math.max(0, t - error / d));
  }
  let low = 0;
  let high = 1;
  t = p;
  for (let i = 0; i < 40; i++) {
    const value = coordinate(t, c.x1, c.x2);
    if (Math.abs(value - p) < 1e-7) break;
    if (value < p) low = t;
    else high = t;
    t = (low + high) / 2;
  }
  return coordinate(t, c.y1, c.y2);
}

export interface FocusMotion { ring: number; ringDrawsOn: boolean; wash: number; dim: number; leaving: number }

export const SETTLED: FocusMotion = { ring: 1, ringDrawsOn: false, wash: 1, dim: 1, leaving: 0 };

/** Rows 2 (f0, 6 f, exit) and 7 (f37, 9 f, draw); with Reduce Motion one 6 f crossfade from f0. */
export function focusMotionAt(elapsed: number, reduceMotion: boolean): FocusMotion {
  if (Number.isNaN(elapsed)) return SETTLED;
  const frame = elapsed * 30;
  if (reduceMotion) {
    const p = Math.min(1, Math.max(0, frame / 6));
    return { ring: p, ringDrawsOn: false, wash: p, dim: p, leaving: 1 - p };
  }
  const fade = bezierAt(EASING.exit, frame / 6);
  const draw = bezierAt(EASING.draw, (frame - 37) / 9);
  return { ring: draw, ringDrawsOn: draw > 0 && draw < 1, wash: draw, dim: fade, leaving: 1 - fade };
}

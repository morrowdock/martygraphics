// SPDX-License-Identifier: Apache-2.0
// The design v2 focus ring's path, traced and trimmed as Swift does it (`MGCanvasRenderer.focusShape`, `ringShape` and
// `drawFocusRing`). SwiftUI's `Path(roundedRect:cornerRadius:)` and `Path(ellipseIn:)` both start at (maxX, midY) and
// run clockwise on screen, and the draw-on is `trimmedPath(from: 0, to: progress)`: the first `progress` of the path's
// length. The canvas `roundRect` starts at (minX + r, minY) instead, so the ring is traced here segment by segment.
// Pure: parity/focus-motion.json (`drawOn`) pins the start and the tip of every mid-draw-on frame, and
// FocusMotionTests.swift checks the same table against SwiftUI.
//
// Corners: SwiftUI's default corner style is `.continuous`; this port draws circular corners of the same radius. A
// corner's path length differs by under 0.1 u, so a tip on a straight side lands within 0.3 u of Swift's.

import type { Rect } from "./layout.js";

export interface RingShape {
  box: Rect;
  /** An ellipse in `box` (nodes, balls, the plot point ring), else a rounded rectangle. */
  round: boolean;
  /** The rounded rectangle's corner radius, clamped to half the shorter side. Unused for an ellipse. */
  radius: number;
}

export interface RingPoint {
  x: number;
  y: number;
}

/** What tracing needs from a `Path2D` or a canvas context. */
export interface RingSink {
  moveTo(x: number, y: number): void;
  lineTo(x: number, y: number): void;
  ellipse(x: number, y: number, rx: number, ry: number, rotation: number, start: number, end: number): void;
  closePath(): void;
}

type Line = { kind: "line"; ax: number; ay: number; bx: number; by: number; length: number };
type Arc = { kind: "arc"; cx: number; cy: number; rx: number; ry: number; start: number; end: number; length: number };
type Segment = Line | Arc;

export function ringFor(box: Rect, round: boolean, radius: number): RingShape {
  return { box, round, radius: Math.max(0, Math.min(radius, box.w / 2, box.h / 2)) };
}

/** Where the path starts: (maxX, midY), for both shapes. */
export function ringStart(shape: RingShape): RingPoint {
  return { x: shape.box.x + shape.box.w, y: shape.box.y + shape.box.h / 2 };
}

const line = (ax: number, ay: number, bx: number, by: number): Line => ({ kind: "line", ax, ay, bx, by, length: Math.hypot(bx - ax, by - ay) });

/** Arc length of an elliptical arc from angle `a` to `b` (radians, clockwise on screen), by Simpson's rule. */
function arcLength(rx: number, ry: number, a: number, b: number): number {
  if (rx === ry) return rx * (b - a);
  const steps = 256;
  const h = (b - a) / steps;
  const speed = (t: number) => Math.hypot(rx * Math.sin(t), ry * Math.cos(t));
  let sum = speed(a) + speed(b);
  for (let i = 1; i < steps; i++) sum += speed(a + i * h) * (i % 2 === 1 ? 4 : 2);
  return (sum * h) / 3;
}

const arc = (cx: number, cy: number, rx: number, ry: number, start: number, end: number): Arc =>
  ({ kind: "arc", cx, cy, rx, ry, start, end, length: arcLength(rx, ry, start, end) });

/** The ring's segments in drawing order: from (maxX, midY), clockwise on screen (y down). */
function segments(shape: RingShape): Segment[] {
  const { x, y, w, h } = shape.box;
  if (shape.round) return [arc(x + w / 2, y + h / 2, w / 2, h / 2, 0, 2 * Math.PI)];
  const r = shape.radius;
  const right = x + w;
  const bottom = y + h;
  const mid = y + h / 2;
  const half = Math.PI / 2;
  return [
    line(right, mid, right, bottom - r),
    arc(right - r, bottom - r, r, r, 0, half),
    line(right - r, bottom, x + r, bottom),
    arc(x + r, bottom - r, r, r, half, Math.PI),
    line(x, bottom - r, x, y + r),
    arc(x + r, y + r, r, r, Math.PI, 3 * half),
    line(x + r, y, right - r, y),
    arc(right - r, y + r, r, r, 3 * half, 2 * Math.PI),
    line(right, y + r, right, mid),
  ];
}

export function ringLength(shape: RingShape): number {
  return segments(shape).reduce((sum, s) => sum + s.length, 0);
}

/** The angle at arc length `s` into an arc, inverting `arcLength` by bisection for an ellipse. */
function arcAngle(a: Arc, s: number): number {
  if (a.rx === a.ry) return a.start + (a.rx > 0 ? s / a.rx : 0);
  let lo = a.start;
  let hi = a.end;
  for (let i = 0; i < 60; i++) {
    const mid = (lo + hi) / 2;
    if (arcLength(a.rx, a.ry, a.start, mid) < s) lo = mid;
    else hi = mid;
  }
  return (lo + hi) / 2;
}

/** The point at arc length `s` from the start, clamped to the path. */
export function ringPointAt(shape: RingShape, s: number): RingPoint {
  let left = Math.max(0, s);
  for (const seg of segments(shape)) {
    if (left <= seg.length) {
      const f = seg.length > 0 ? left / seg.length : 0;
      if (seg.kind === "line") return { x: seg.ax + (seg.bx - seg.ax) * f, y: seg.ay + (seg.by - seg.ay) * f };
      const t = arcAngle(seg, left);
      return { x: seg.cx + seg.rx * Math.cos(t), y: seg.cy + seg.ry * Math.sin(t) };
    }
    left -= seg.length;
  }
  return ringStart(shape);
}

/** The drawn end of the ring at draw-on `progress` (Swift `trimmedPath(from: 0, to: progress).currentPoint`). */
export function ringTip(shape: RingShape, progress: number): RingPoint {
  return ringPointAt(shape, Math.min(1, Math.max(0, progress)) * ringLength(shape));
}

/**
 * Traces the ring into `sink`: the whole closed path at `progress` ≥ 1, else its first `progress` of length, open, as
 * `trimmedPath(from: 0, to: progress)` gives it. Nothing is traced at `progress` ≤ 0.
 */
export function traceRing(sink: RingSink, shape: RingShape, progress = 1): void {
  if (!(progress > 0)) return;
  const segs = segments(shape);
  const whole = progress >= 1;
  let left = whole ? Infinity : progress * segs.reduce((sum, s) => sum + s.length, 0);
  const start = ringStart(shape);
  sink.moveTo(start.x, start.y);
  for (const seg of segs) {
    if (!(left > 0)) break;
    const part = left >= seg.length;
    if (seg.kind === "line") {
      const f = part || seg.length === 0 ? 1 : left / seg.length;
      sink.lineTo(seg.ax + (seg.bx - seg.ax) * f, seg.ay + (seg.by - seg.ay) * f);
    } else {
      sink.ellipse(seg.cx, seg.cy, seg.rx, seg.ry, 0, seg.start, part ? seg.end : arcAngle(seg, left));
    }
    left -= seg.length;
  }
  if (whole) sink.closePath();
}

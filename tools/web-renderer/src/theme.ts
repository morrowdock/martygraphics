// SPDX-License-Identifier: Apache-2.0
// Port of `MGTheme.board` (Sources/MartyGraphics/MGTheme.swift): the dark "lab board" and the 22 role colours.

import type { MGColorRole } from "./model.js";

export interface RGBA {
  r: number;
  g: number;
  b: number;
  a: number;
}

const hex = (v: number): RGBA => ({ r: (v >> 16) & 0xff, g: (v >> 8) & 0xff, b: v & 0xff, a: 1 });

/** SwiftUI `Color.opacity(x)`: multiplies the alpha. */
export const opacity = (c: RGBA, x: number): RGBA => ({ ...c, a: c.a * x });

export function css(c: RGBA): string {
  const a = Math.max(0, Math.min(1, c.a));
  return `rgba(${c.r}, ${c.g}, ${c.b}, ${+a.toFixed(4)})`;
}

export interface Theme {
  backgroundTop: RGBA;
  backgroundBottom: RGBA;
  grid: RGBA;
  ink: RGBA;
  subtleInk: RGBA;
  labelFill: RGBA;
  palette: Record<MGColorRole, RGBA>;
  focus?: RGBA;
  dim?: number;
  /** v2 only: the focus ring (`highlightRing`; ink in Paper) and the wash under the focused mark (`highlightWash`). */
  ring?: RGBA;
  wash?: RGBA;
  /** v2 only (Swift `MGTheme.V2`): `surface` (the scope chip and caption bar fill), `rule` (their outlines, the rest
   * ticks) and `ink3` (the wordmark). */
  surface?: RGBA;
  rule?: RGBA;
  ink3?: RGBA;
  /** v2 only: the node fill (Swift `MGTheme.V2.objectFill`). A v2 theme's `grid` is its `line` token. */
  objectFill?: RGBA;
}

export const board: Theme = {
  backgroundTop: hex(0x111a33),
  backgroundBottom: hex(0x0a0f1f),
  grid: { r: 255, g: 255, b: 255, a: 0.06 },
  ink: hex(0xeef2ff),
  subtleInk: hex(0x9aa4c7),
  labelFill: opacity(hex(0x0a0f1f), 0.82),
  palette: {
    force: hex(0xff5d73), normal: hex(0x4fc3f7), friction: hex(0xffb74d), gravity: hex(0xb388ff),
    tension: hex(0x64ffda), velocity: hex(0x69f0ae), accel: hex(0xffd54f), energy: hex(0xffd54f),
    kinetic: hex(0x69f0ae), potential: hex(0x4fc3f7), accent: hex(0x7c9cff), muted: hex(0x8a94b8),
    good: hex(0x69f0ae), warn: hex(0xffb74d), blue: hex(0x5b8cff), red: hex(0xff5d73), green: hex(0x4ade80),
    orange: hex(0xff9f43), purple: hex(0xb388ff), yellow: hex(0xffe066), teal: hex(0x2dd4bf), white: hex(0xeef2ff),
  },
};

export function color(theme: Theme, role: MGColorRole): RGBA {
  return theme.palette[role] ?? theme.ink;
}

function modern(stage: number, ink: number, secondary: number, surface2: number,
                focus: number, dim: number, hues: number[], muted: number, ring: number, wash: number,
                surface: number, rule: number, ink3: number, line: number, objectFill: number): Theme {
  const roles: MGColorRole[][] = [
    ["accent", "normal", "potential", "blue"], ["friction", "warn", "orange"],
    ["tension", "teal"], ["accel", "energy"], ["velocity", "kinetic", "good", "green"],
    ["gravity", "purple"], ["force", "red"],
  ];
  const palette = { ...board.palette, muted: hex(muted), white: hex(ink), yellow: hex(ink) };
  roles.forEach((group, index) => group.forEach((role) => { palette[role] = hex(hues[index]); }));
  return {
    ...board, backgroundTop: hex(stage), backgroundBottom: hex(stage), grid: hex(line), ink: hex(ink),
    subtleInk: hex(secondary), labelFill: hex(surface2), palette, focus: hex(focus), dim, ring: hex(ring), wash: hex(wash),
    surface: hex(surface), rule: hex(rule), ink3: hex(ink3), objectFill: hex(objectFill),
  };
}

export const studio = modern(0x0b0c10, 0xf4efea, 0xb9b2ac, 0x1e2128, 0xffbe2e, 0.60,
  [0x5a9fff, 0xea8402, 0x12d6d6, 0xe25bb0, 0x5fe87c, 0x9665e7, 0xe24947], 0x5b606c, 0xffbe2e, 0x483c20,
  0x15171c, 0x6b7180, 0x918c89, 0x2b2f38, 0x24354e);
export const paper = modern(0xf5f1ec, 0x1b1716, 0x544b47, 0xece6df, 0xf5b400, 0.60,
  [0x1170e0, 0xcc7200, 0x009494, 0x9a0a70, 0x006e29, 0x632bab, 0xc2272d], 0xa39a92, 0x1b1716, 0xfbde91,
  0xfffdfa, 0x857b73, 0x6b615c, 0xdcd4cb, 0xdee9f6);

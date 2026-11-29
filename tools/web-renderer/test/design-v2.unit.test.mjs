// SPDX-License-Identifier: Apache-2.0
// Design v2 parity with the Swift renderer: the shared frame grid (parity/frame-grid.json, also read by
// FrameGridTests.swift).

import assert from "node:assert/strict";
import fs from "node:fs";
import path from "node:path";
import { test } from "node:test";
import { fileURLToPath } from "node:url";
import {
  frameFormat, frameSafeArea, frameType, frameUnit, readoutHeight, readoutLayers, readoutReach, scopeChipHeight, scopeKeepOut,
} from "../dist/frame-grid.js";

const here = path.dirname(fileURLToPath(import.meta.url));
const parity = (name) => JSON.parse(fs.readFileSync(path.join(here, "..", "parity", name), "utf8"));

test("frame grid matches the shared fixture", () => {
  const { cases } = parity("frame-grid.json");
  assert.ok(cases.length >= 8);
  for (const c of cases) {
    const label = `${c.width}x${c.height}${c.presenter ? " presenter" : ""}`;
    const u = frameUnit(c.width, c.height);
    assert.equal(frameFormat(c.width, c.height), c.format, label);
    assert.equal(u, c.unit, label);
    assert.deepEqual(frameSafeArea(c.width, c.height, u, c.presenter), c.safe, label);
    const t = frameType(c.format, u);
    assert.deepEqual(t, c.type, label);
    assert.equal(scopeChipHeight(t.caption), c.scopeChipHeight, label);
    assert.equal(readoutHeight(t.value), c.readoutHeight, label);
    assert.equal(scopeKeepOut(u), c.scopeKeepOut, label);
    assert.equal(readoutReach(u), c.readoutReach, label);
    assert.deepEqual(readoutLayers(u), c.readoutLayers, label);
  }
});

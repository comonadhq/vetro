import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";

import { clampedBackingSize, HERO_OPTICS, VETRO_OPTICS } from "@/lib/optics/constants";
import {
  applyPostureImpulse,
  computeRestAnchors,
  createGrainField,
  GRAIN_KIND_SIGNAL,
  stepGrainField,
} from "@/lib/optics/hero-particles";
import { computeHeroScene, keepOutMask, refractBehindRightPane } from "@/lib/optics/hero-scene";
import { HERO_GRAIN_WGSL, HERO_PANES_WGSL, HERO_RECEIVER_WGSL } from "@/lib/optics/hero-wgsl";

test("clampedBackingSize enforces <= 1.5M decorative pixel cap with zero tolerance", () => {
  for (const [w, h, dpr] of [
    [2560, 1440, 2],
    [1440, 1546, 2],
    [1920, 1200, 3],
    [3840, 2160, 2],
  ] as const) {
    const out = clampedBackingSize(w, h, dpr);
    assert.ok(
      out.width * out.height <= VETRO_OPTICS.maxDecorativePixels,
      `Expected ${out.width}x${out.height} <= ${VETRO_OPTICS.maxDecorativePixels}`,
    );
    assert.ok(out.scale <= VETRO_OPTICS.maxDpr + 1e-6);
  }
});

test("hero scene pushes monumental panes apart on unfold and refracts points behind the right glass pane", () => {
  const closed = computeHeroScene({ width: 1440, height: 1120, foldDeg: 0 });
  const open = computeHeroScene({ width: 1440, height: 1120, foldDeg: 174 });

  // Unfolding pushes both panes smoothly outward so the unfolded workspace clears
  assert.ok(open.leftPane.cx < closed.leftPane.cx - 100, "Left Mac pane must move outward on unfold");
  assert.ok(open.rightPane.cx > closed.rightPane.cx + 100, "Right glass pane must move outward on unfold");
  assert.ok(open.seamWidthPx > closed.seamWidthPx + 200);

  // Copy keep-out masks out headline center and admits points well outside copy
  assert.equal(keepOutMask(720, 180, closed), 0);
  assert.equal(keepOutMask(120, 820, closed), 1);

  // Points inside the clear right optical pane experience ~31px lateral refraction shift
  const inside = refractBehindRightPane(closed.rightPane.cx, closed.rightPane.cy, closed.rightPane);
  assert.equal(inside.inside, true);
  const shift = Math.hypot(inside.rx - closed.rightPane.cx, inside.ry - closed.rightPane.cy);
  assert.ok(shift > 20 && shift < 48, `Expected ~31px optical shift, got ${shift}`);

  // Points outside the right pane are untouched
  const outside = refractBehindRightPane(closed.leftPane.cx, closed.leftPane.cy, closed.rightPane);
  assert.equal(outside.inside, false);
  assert.equal(outside.rx, closed.leftPane.cx);
  assert.equal(outside.ry, closed.leftPane.cy);
});

test("hero particle field is deterministic, non-diagonal, velocity-driven, and frame-rate independent", () => {
  const scene = computeHeroScene({ width: 1440, height: 1120, foldDeg: 0 });
  const a = createGrainField(scene, 1024, 20261228);
  const b = createGrainField(scene, 1024, 20261228);

  // Deterministic initialization
  assert.deepEqual(Array.from(a.x), Array.from(b.x));
  assert.deepEqual(Array.from(a.y), Array.from(b.y));

  // Verify 32 signal grains exist and 0 decorative copper on initial load
  let signalCount = 0;
  for (let i = 0; i < a.count; i += 1) {
    if (a.kind[i] === GRAIN_KIND_SIGNAL) signalCount += 1;
    assert.equal(a.copperEnergy[i], 0, "No decorative copper on initial load");
    assert.ok((a.diameter[i] ?? 0) >= 0.8 && (a.diameter[i] ?? 0) <= 2.15, "Grains stay fine micro-grain 0.85-2.1px");
  }
  assert.equal(signalCount, HERO_OPTICS.signalGrainCount);

  // Non-diagonal distribution check: verify normalized (x + y) does not collapse onto 2 lines
  const sumBuckets = new Set<number>();
  for (let i = 0; i < a.count; i += 1) {
    const bucket = Math.floor((((a.x[i] ?? 0) / scene.width) + ((a.y[i] ?? 0) / scene.height)) * 20);
    sumBuckets.add(bucket);
  }
  assert.ok(sumBuckets.size >= 14, `Expected broad spatial spread across >= 14 diagonal bands, got ${sumBuckets.size}`);

  // A stationary cursor exerts zero force; a moving cursor displaces nearby grains
  const stillActive = stepGrainField(a, {
    dtSec: 1 / 60,
    scene,
    posture: "closed",
    pointerActive: true,
    prevPointerX: 720,
    prevPointerY: 640,
    pointerX: 720,
    pointerY: 640,
    pointerVelX: 0,
    pointerVelY: 0,
    foldVelocity: 0,
    yawVelocity: 0,
    motionFactor: 1,
  });
  assert.equal(stillActive, false, "Stationary cursor on settled field must remain settled");

  const swipeX = scene.rightPane.cx - scene.rightPane.halfW - 20;
  const swipeY = scene.phoneCenterY;
  const movedActive = stepGrainField(a, {
    dtSec: 1 / 60,
    scene,
    posture: "closed",
    pointerActive: true,
    prevPointerX: swipeX - 60,
    prevPointerY: swipeY - 20,
    pointerX: swipeX,
    pointerY: swipeY,
    pointerVelX: 900,
    pointerVelY: 200,
    foldVelocity: 0,
    yawVelocity: 0,
    motionFactor: 1,
  });
  assert.equal(movedActive, true, "Fast pointer swipe must wake nearby micro-grains");

  // Frame-rate equivalence across 30Hz, 60Hz, and 120Hz after identical posture impulse over 0.5s
  const runAtHz = (hz: number) => {
    const f = createGrainField(scene, 256, 4242);
    const openScene = computeHeroScene({ width: 1440, height: 1120, foldDeg: 100 });
    computeRestAnchors(f, openScene, "laptop");
    applyPostureImpulse(f, openScene, "laptop", "user");
    const dt = 1 / hz;
    for (let s = 0; s < hz * 0.5; s += 1) {
      stepGrainField(f, {
        dtSec: dt,
        scene: openScene,
        posture: "laptop",
        pointerActive: false,
        prevPointerX: 0,
        prevPointerY: 0,
        pointerX: 0,
        pointerY: 0,
        pointerVelX: 0,
        pointerVelY: 0,
        foldVelocity: 0,
        yawVelocity: 0,
        motionFactor: 1,
      });
    }
    return f;
  };

  const f30 = runAtHz(30);
  const f60 = runAtHz(60);
  const f120 = runAtHz(120);
  let maxDiff30vs120 = 0;
  let maxDiff60vs120 = 0;
  for (let i = 0; i < f120.count; i += 1) {
    maxDiff30vs120 = Math.max(maxDiff30vs120, Math.hypot((f30.x[i] ?? 0) - (f120.x[i] ?? 0), (f30.y[i] ?? 0) - (f120.y[i] ?? 0)));
    maxDiff60vs120 = Math.max(maxDiff60vs120, Math.hypot((f60.x[i] ?? 0) - (f120.x[i] ?? 0), (f60.y[i] ?? 0) - (f120.y[i] ?? 0)));
  }
  assert.ok(maxDiff30vs120 < 1.5, `30Hz vs 120Hz drift too large: ${maxDiff30vs120}`);
  assert.ok(maxDiff60vs120 < 0.75, `60Hz vs 120Hz drift too large: ${maxDiff60vs120}`);

  // Settles cleanly back to rest within bounded duration
  let stillMoving = true;
  for (let s = 0; s < 240 && stillMoving; s += 1) {
    stillMoving = stepGrainField(f60, {
      dtSec: 1 / 60,
      scene: computeHeroScene({ width: 1440, height: 1120, foldDeg: 100 }),
      posture: "laptop",
      pointerActive: false,
      prevPointerX: 0,
      prevPointerY: 0,
      pointerX: 0,
      pointerY: 0,
      pointerVelX: 0,
      pointerVelY: 0,
      foldVelocity: 0,
      yawVelocity: 0,
      motionFactor: 1,
    });
  }
  assert.equal(stillMoving, false, "Impulse must settle cleanly to 0% CPU rest state");
});

test("all Hero multipass WGSL shaders compile with @vgpu/wgsl, avoid non-uniform textureSample, and match inverse refraction UVs", async () => {
  const { compile } = await import("@vgpu/wgsl");
  const modules = [
    ["HERO_RECEIVER_WGSL", HERO_RECEIVER_WGSL],
    ["HERO_GRAIN_WGSL", HERO_GRAIN_WGSL],
    ["HERO_PANES_WGSL", HERO_PANES_WGSL],
  ] as const;

  const vgpuSource = readFileSync("src/lib/optics/vgpu-engine.ts", "utf8");

  for (const [name, wgsl] of modules) {
    const compiled = compile(wgsl);
    assert.deepEqual(
      compiled.diagnostics.filter((d: { severity?: string }) => d.severity === "error"),
      [],
      `${name}: @vgpu/wgsl compile reported errors`,
    );
    assert.ok(compiled.entryPoints.includes("vs_main"), `${name}: missing compiled vs_main entry point`);
    assert.ok(compiled.entryPoints.includes("fs_main"), `${name}: missing compiled fs_main entry point`);
    assert.doesNotMatch(
      wgsl,
      /\btextureSample\s*\(/,
      `${name}: must use explicit textureSampleLevel(..., 0.0) to avoid non-uniform control-flow rejection`,
    );
    for (const match of wgsl.matchAll(/smoothstep\(\s*(-?\d+(?:\.\d+)?)\s*,\s*(-?\d+(?:\.\d+)?)\s*,/g)) {
      const lo = Number(match[1]);
      const hi = Number(match[2]);
      assert.ok(lo < hi, `${name}: WGSL smoothstep requires low < high, got smoothstep(${lo}, ${hi}, ...)`);
    }
    assert.doesNotMatch(wgsl, /pow\([^,]+,\s*2\.0\s*\)/, `${name}: avoid signed-input pow(x, 2.0) in WGSL`);
  }

  // Verify inverse refraction lookup matches Canvas 2D positive forward shift & physical n_R < n_G < n_B dispersion
  assert.match(HERO_PANES_WGSL, /px\s*-\s*shiftWorldG\s*\+\s*dispWorld/);
  assert.match(HERO_PANES_WGSL, /px\s*-\s*shiftWorldG\)/);
  assert.match(HERO_PANES_WGSL, /px\s*-\s*shiftWorldG\s*-\s*dispWorld/);
  assert.match(HERO_PANES_WGSL, /textureSampleLevel\(sceneTex,\s*sceneSampler,\s*uvR,\s*0\.0\)/);

  // Confirm superseded dead HERO_SLABS_WGSL was removed from vgpu-engine.ts
  assert.doesNotMatch(vgpuSource, /HERO_SLABS_WGSL/);
});

import { HERO_OPTICS } from "@/lib/optics/constants";
import {
  keepOutMask,
  paneLocalToWorld,
  paneSeamEdgeX,
  type HeroSceneGeometry,
} from "@/lib/optics/hero-scene";

export type HeroPostureKey = "closed" | "landscape-ajar" | "laptop" | "landscape";

export const GRAIN_KIND_MINERAL = 0;
export const GRAIN_KIND_SEAM = 1;
export const GRAIN_KIND_SIGNAL = 2;

export type GrainField = {
  readonly count: number;
  readonly x: Float32Array;
  readonly y: Float32Array;
  readonly vx: Float32Array;
  readonly vy: Float32Array;
  readonly restX: Float32Array;
  readonly restY: Float32Array;
  readonly baseNormX: Float32Array;
  readonly baseNormY: Float32Array;
  readonly depth: Float32Array;
  readonly diameter: Float32Array;
  readonly inverseMass: Float32Array;
  readonly omega: Float32Array;
  readonly damping: Float32Array;
  readonly kind: Uint8Array;
  readonly row: Uint8Array;
  readonly phase: Float32Array;
  readonly copperEnergy: Float32Array;
};

export type ParticleStepInput = {
  readonly dtSec: number;
  readonly scene: HeroSceneGeometry;
  readonly posture: HeroPostureKey;
  readonly pointerActive: boolean;
  readonly prevPointerX: number;
  readonly prevPointerY: number;
  readonly pointerX: number;
  readonly pointerY: number;
  readonly pointerVelX: number;
  readonly pointerVelY: number;
  readonly foldVelocity: number;
  readonly yawVelocity: number;
  readonly motionFactor: number;
};

/** Fast deterministic Mulberry32 PRNG — independent draws eliminate diagonal lattice artifacts. */
function mulberry32(seed: number): () => number {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

function clamp(v: number, lo: number, hi: number): number {
  return Math.min(hi, Math.max(lo, v));
}

function smoothstep(edge0: number, edge1: number, x: number): number {
  const t = clamp((x - edge0) / Math.max(1e-6, edge1 - edge0), 0, 1);
  return t * t * (3 - 2 * t);
}

/**
 * Deterministic physical micro-grain field (~1,800 crisp 0.8-2.1px architectural particles):
 * - 32 literal ADR 0020 signal grains ordered across the Mac -> seam -> iPhone approval corridor
 * - 62% sculptural seam current clumped organically along both encrypted seam flanks and phone corridor
 * - 28% positioned behind the thick right optical glass slab (visibly stepped by +31px Snell refraction)
 * - 10% subtle peripheral mineral/obsidian depth grains framing the stage
 */
export function createGrainField(
  scene: HeroSceneGeometry,
  count: number = HERO_OPTICS.desktopParticleCount,
  seed: number = 20261228,
): GrainField {
  const safeCount = Math.max(HERO_OPTICS.signalGrainCount, Math.floor(count));
  const rand = mulberry32(seed);

  const x = new Float32Array(safeCount);
  const y = new Float32Array(safeCount);
  const vx = new Float32Array(safeCount);
  const vy = new Float32Array(safeCount);
  const restX = new Float32Array(safeCount);
  const restY = new Float32Array(safeCount);
  const baseNormX = new Float32Array(safeCount);
  const baseNormY = new Float32Array(safeCount);
  const depth = new Float32Array(safeCount);
  const diameter = new Float32Array(safeCount);
  const inverseMass = new Float32Array(safeCount);
  const omega = new Float32Array(safeCount);
  const damping = new Float32Array(safeCount);
  const kind = new Uint8Array(safeCount);
  const row = new Uint8Array(safeCount);
  const phase = new Float32Array(safeCount);
  const copperEnergy = new Float32Array(safeCount);

  const signalCount = HERO_OPTICS.signalGrainCount;
  const nonSignal = safeCount - signalCount;
  const seamBandCount = Math.floor(nonSignal * 0.62);
  const glassCount = Math.floor(nonSignal * 0.28);

  for (let i = 0; i < safeCount; i += 1) {
    const r0 = rand();
    const r1 = rand();
    const r2 = rand();
    const r3 = rand();

    // Fine calibrated grain distribution: 72% ultra-fine 0.85-1.35px, 23% crisp 1.35-1.75px, 5% accent 1.75-2.1px
    let dia: number;
    if (r0 < 0.72) {
      dia = 0.85 + (r0 / 0.72) * 0.5;
    } else if (r0 < 0.95) {
      dia = 1.35 + ((r0 - 0.72) / 0.23) * 0.4;
    } else {
      dia = 1.75 + ((r0 - 0.95) / 0.05) * 0.35;
    }

    const dVal = 0.35 + r1 * 0.65;
    depth[i] = dVal;
    diameter[i] = dia;
    inverseMass[i] = clamp(1.38 - dia * 0.38, 0.55, 1.15);
    omega[i] = 9.2 + (1 - dVal) * 6.4;
    damping[i] = 0.82 + r2 * 0.11;
    phase[i] = r3 * Math.PI * 2;
    copperEnergy[i] = 0;

    if (i < signalCount) {
      // 32 ADR 0020 signal grains organized in 32 ordered rows from Mac edge -> seam -> waiting beside iPhone
      kind[i] = GRAIN_KIND_SIGNAL;
      row[i] = i;
      diameter[i] = 1.55 + r2 * 0.55;
      baseNormX[i] = r1;
      baseNormY[i] = (i + 0.5) / signalCount;
    } else if (i < signalCount + seamBandCount) {
      // 62% sculpted organic flow concentrated along the seam flanks & around the lower phone aperture
      kind[i] = GRAIN_KIND_SEAM;
      row[i] = i % 32;
      const clumpU = (rand() + rand() + rand()) / 3;
      const side = rand() < 0.48 ? -1 : 1;
      baseNormX[i] = side * (0.03 + Math.pow(clumpU, 1.25) * 0.97);
      // Natural density peak around the phone's flank & lower caustic corridor (y ~ 34%..88%)
      baseNormY[i] = 0.06 + Math.pow(rand(), 0.72) * 0.88;
    } else if (i < signalCount + seamBandCount + glassCount) {
      // 28% anchored physically behind the thick right glass slab (visibly stepped +31px via Snell refraction)
      kind[i] = GRAIN_KIND_MINERAL;
      row[i] = 255;
      baseNormX[i] = (rand() - 0.5) * 1.78;
      baseNormY[i] = (rand() - 0.5) * 1.84;
    } else {
      // 10% subtle mineral depth dust across the outer flanks and caustic floor
      kind[i] = GRAIN_KIND_MINERAL;
      row[i] = 254;
      const band = rand();
      if (band < 0.42) {
        baseNormX[i] = 0.24 + rand() * 0.52;
        baseNormY[i] = 0.48 + rand() * 0.28;
      } else if (band < 0.72) {
        baseNormX[i] = 0.02 + rand() * 0.24;
        baseNormY[i] = 0.12 + rand() * 0.68;
      } else {
        baseNormX[i] = 0.74 + rand() * 0.24;
        baseNormY[i] = 0.12 + rand() * 0.68;
      }
    }
  }

  const field: GrainField = {
    count: safeCount,
    x,
    y,
    vx,
    vy,
    restX,
    restY,
    baseNormX,
    baseNormY,
    depth,
    diameter,
    inverseMass,
    omega,
    damping,
    kind,
    row,
    phase,
    copperEnergy,
  };

  computeRestAnchors(field, scene, "closed");
  x.set(restX);
  y.set(restY);

  return field;
}

/**
 * Recompute physical rest anchors from live scene geometry & active Duo posture:
 * - closed (Approval): ordered on Mac edge -> organic seam current -> 32-byte approval cluster beside phone
 * - landscape-ajar (Half-open V): parts into twin currents hugging the unfolding glass wings
 * - laptop (Tabletop): lower seam grains settle gently onto a horizontal desk plane below the keyboard
 * - landscape (Open screen): clears smoothly outward to let the full Mac desktop breathe
 */
export function computeRestAnchors(
  field: GrainField,
  scene: HeroSceneGeometry,
  posture: HeroPostureKey,
): void {
  const { width, height, leftPane, rightPane, phoneCenterX, phoneCenterY, foldFraction } = scene;
  const scale = Math.min(1.15, Math.max(0.55, width / 1440));
  const seamBand = 152 * scale;
  const bandTop = Math.max(height * 0.12, 130);
  const bandBottom = Math.min(height * 0.78, phoneCenterY + 235 * scale);
  const bandSpan = Math.max(240, bandBottom - bandTop);

  for (let i = 0; i < field.count; i += 1) {
    const k = field.kind[i] ?? GRAIN_KIND_MINERAL;
    const rId = field.row[i] ?? 0;
    const nx = field.baseNormX[i] ?? 0;
    const ny = field.baseNormY[i] ?? 0.5;
    const ph = field.phase[i] ?? 0;

    let tx = phoneCenterX;
    let ty = phoneCenterY;

    if (k === GRAIN_KIND_SIGNAL) {
      // 32 ADR 0020 signal grains spanning the encrypted Mac -> Phone corridor in 32 distinct rows
      const rowT = (rId + 0.5) / HERO_OPTICS.signalGrainCount;
      const yBase = phoneCenterY - 178 * scale + rowT * 356 * scale;
      const macEdge = paneSeamEdgeX(leftPane, yBase, false);
      const glassEdge = paneSeamEdgeX(rightPane, yBase, true);
      const span = Math.max(120, glassEdge - macEdge);

      if (posture === "closed") {
        // Left half of 32 bytes emerging ordered from Mac edge, right half condensing beside the approval phone
        const isMacSide = rId % 2 === 0;
        const lane = isMacSide ? 0.06 + nx * 0.22 : 0.74 + nx * 0.21;
        tx = macEdge + span * lane;
        ty = yBase + Math.sin(ph) * 4 * scale;
      } else if (posture === "landscape-ajar") {
        const side = rId % 2 === 0 ? -1 : 1;
        tx = side < 0 ? macEdge + 18 * scale + nx * 36 * scale : glassEdge - 18 * scale - nx * 36 * scale;
        ty = yBase + side * 12 * scale;
      } else if (posture === "laptop") {
        const floorY = Math.min(height - 185, phoneCenterY + 188 * scale);
        tx = phoneCenterX - 270 * scale + rowT * 540 * scale + Math.cos(ph) * 8 * scale;
        ty = floorY + (nx - 0.5) * 26 * scale;
      } else {
        const side = rId % 2 === 0 ? -1 : 1;
        tx = side < 0 ? macEdge + 14 * scale + nx * 20 * scale : glassEdge - 14 * scale - nx * 20 * scale;
        ty = yBase;
      }
    } else if (k === GRAIN_KIND_SEAM) {
      const yWorld = bandTop + ny * bandSpan;
      const macEdge = paneSeamEdgeX(leftPane, yWorld, false);
      const glassEdge = paneSeamEdgeX(rightPane, yWorld, true);
      const isRightSide = nx >= 0;
      const dist = Math.abs(nx) * seamBand;

      if (posture === "laptop" && ny > 0.58) {
        // Lower seam grains settle onto a tactile horizontal desk dust bed below the tabletop keyboard
        const floorY = Math.min(height - 175, phoneCenterY + 182 * scale);
        const spread = (ny - 0.58) / 0.42;
        tx = phoneCenterX + (isRightSide ? 1 : -1) * (55 + dist * 2.4) * scale + Math.sin(ph) * 18 * scale;
        ty = floorY + (spread - 0.5) * 38 * scale;
      } else {
        // Organic wind-swept architectural current hugging the Mac & Client cut edges around the phone
        const wave = Math.sin(ph * 1.4 + ny * 7.5) * 18 * scale * (1 - foldFraction * 0.4);
        const openClear = posture === "landscape" ? 36 * scale : foldFraction * 28 * scale;
        if (isRightSide) {
          tx = glassEdge - dist * (posture === "landscape" ? 0.52 : 0.92) + openClear + wave * 0.5;
        } else {
          tx = macEdge + dist * (posture === "landscape" ? 0.52 : 0.92) - openClear + wave * 0.5;
        }
        ty = yWorld + Math.cos(ph * 1.2 + ny * 5) * 12 * scale;
      }
    } else if (rId === 255) {
      // 28% anchored physically behind the thick right glass slab (moves with slab + refracted +31px!)
      const world = paneLocalToWorld(nx * rightPane.halfW, ny * rightPane.halfH, rightPane);
      tx = world.x;
      ty = world.y;
    } else {
      // 10% quiet peripheral mineral grains
      tx = nx * width;
      ty = ny * height;
    }

    // Keep-out push: gently steer any anchor away from headline/form/dock so zero grain collides with copy
    const mask = keepOutMask(tx, ty, scene);
    if (mask < 0.99 && rId !== 255) {
      const pushDir = tx < phoneCenterX ? -1 : 1;
      const edgeTarget =
        pushDir < 0
          ? paneSeamEdgeX(leftPane, ty, false) - 18 * scale
          : paneSeamEdgeX(rightPane, ty, true) + 18 * scale;
      tx = tx + (edgeTarget - tx) * (1 - mask);
    }

    field.restX[i] = tx;
    field.restY[i] = ty;
  }
}

/**
 * Trigger a crisp physical impulse when the user switches posture or loads the Hero:
 * - load: request-in-transit wave sweeping gently from Mac pane into the seam (zero decorative copper)
 * - user: directional impulse matching the hardware fold + restrained copper acknowledgment on 32 signal grains
 */
export function applyPostureImpulse(
  field: GrainField,
  scene: HeroSceneGeometry,
  posture: HeroPostureKey,
  source: "load" | "user",
): void {
  const scale = Math.min(1.15, Math.max(0.55, scene.width / 1440));
  for (let i = 0; i < field.count; i += 1) {
    const k = field.kind[i] ?? GRAIN_KIND_MINERAL;
    const invM = field.inverseMass[i] ?? 1;
    const ph = field.phase[i] ?? 0;

    if (source === "load") {
      if (k === GRAIN_KIND_SIGNAL) {
        field.x[i] = (field.restX[i] ?? scene.phoneCenterX) - (140 + (i % 7) * 16) * scale;
        field.vx[i] = (92 + (i % 5) * 12) * scale;
        field.vy[i] = Math.sin(ph) * 14 * scale;
      } else if (k === GRAIN_KIND_SEAM) {
        const shift = ((field.baseNormX[i] ?? 0) < 0 ? -1 : 1) * 20 * scale;
        field.x[i] = (field.restX[i] ?? 0) + shift;
        field.vx[i] = -shift * 2.4 * invM;
      }
      field.copperEnergy[i] = 0;
      continue;
    }

    const dx = (field.restX[i] ?? 0) - (field.x[i] ?? 0);
    const dy = (field.restY[i] ?? 0) - (field.y[i] ?? 0);
    field.vx[i] = (field.vx[i] ?? 0) + clamp(dx * 1.6, -240, 240) * invM;
    field.vy[i] = (field.vy[i] ?? 0) + clamp(dy * 1.6, -240, 240) * invM;

    if (k === GRAIN_KIND_SIGNAL) {
      field.copperEnergy[i] = posture === "closed" ? 0.95 : 0.7;
    }
  }
}

function distanceToSegment(
  px: number,
  py: number,
  ax: number,
  ay: number,
  bx: number,
  by: number,
): { readonly dist: number; readonly nx: number; readonly ny: number } {
  const abx = bx - ax;
  const aby = by - ay;
  const lenSq = abx * abx + aby * aby;
  let t = 0;
  if (lenSq > 1e-6) {
    t = clamp(((px - ax) * abx + (py - ay) * aby) / lenSq, 0, 1);
  }
  const cx = ax + abx * t;
  const cy = ay + aby * t;
  const dx = px - cx;
  const dy = py - cy;
  const dist = Math.hypot(dx, dy);
  if (dist < 1e-4) {
    return { dist: 0, nx: 0, ny: -1 };
  }
  return { dist, nx: dx / dist, ny: dy / dist };
}

/**
 * Step CPU micro-grain physics using bounded semi-implicit Euler substeps (<= 1/120s).
 * Returns `true` while any grain has meaningful energy, or `false` once cleanly settled (0% idle CPU).
 */
export function stepGrainField(field: GrainField, input: ParticleStepInput): boolean {
  const clampedDt = Math.min(Math.max(0, input.dtSec), HERO_OPTICS.maxFrameDtSeconds);
  if (clampedDt <= 0) {
    return false;
  }

  const { scene, posture, pointerActive, pointerVelX, pointerVelY, foldVelocity, yawVelocity, motionFactor } =
    input;
  computeRestAnchors(field, scene, posture);

  const steps = Math.max(1, Math.ceil(clampedDt / HERO_OPTICS.maxSubstepSeconds));
  const h = clampedDt / steps;
  const ptrSpeed = Math.hypot(pointerVelX, pointerVelY);
  const wakeActive = pointerActive && ptrSpeed > 8 && motionFactor > 0;
  const wakeRadius = HERO_OPTICS.pointerWakeRadiusPx;
  const maxDisp = HERO_OPTICS.pointerMaxPushPx;

  let maxPosErr = 0;
  let maxSpeed = 0;
  let maxCopper = 0;

  for (let s = 0; s < steps; s += 1) {
    const stepReset = s === steps - 1;
    for (let i = 0; i < field.count; i += 1) {
      let px = field.x[i] ?? 0;
      let py = field.y[i] ?? 0;
      let vx = field.vx[i] ?? 0;
      let vy = field.vy[i] ?? 0;
      const rx = field.restX[i] ?? px;
      const ry = field.restY[i] ?? py;
      const w = field.omega[i] ?? 12;
      const z = field.damping[i] ?? 0.86;
      const invM = field.inverseMass[i] ?? 1;

      // Damped harmonic restoring spring toward live anchor
      let ax = w * w * (rx - px) - 2 * z * w * vx;
      let ay = w * w * (ry - py) - 2 * z * w * vy;

      // Velocity-based swept-segment pointer wake (still cursor exerts zero force)
      if (wakeActive) {
        const seg = distanceToSegment(
          px,
          py,
          input.prevPointerX,
          input.prevPointerY,
          input.pointerX,
          input.pointerY,
        );
        if (seg.dist < wakeRadius) {
          const falloff = 1 - smoothstep(0, wakeRadius, seg.dist);
          const speedFactor = clamp(ptrSpeed / 650, 0.15, 1.35) * motionFactor;
          const radialPush = 920 * falloff * falloff * speedFactor * invM;
          const shearPush = 2.6 * falloff * motionFactor * invM;
          ax += seg.nx * radialPush + pointerVelX * shearPush;
          ay += seg.ny * radialPush + pointerVelY * shearPush;
        }
      }

      // Physical coupling to <unfold-device> fold & yaw angular velocity
      if (Math.abs(foldVelocity) > 2 || Math.abs(yawVelocity) > 2) {
        const dirFromCenter = px < scene.phoneCenterX ? -1 : 1;
        const seamNear = 1 - smoothstep(40, 420, Math.abs(px - scene.phoneCenterX));
        ax += dirFromCenter * foldVelocity * 1.45 * seamNear * invM;
        ax += yawVelocity * 0.85 * seamNear * invM;
        ay += Math.sin((field.phase[i] ?? 0) + px * 0.01) * Math.abs(foldVelocity) * 0.25 * seamNear;
      }

      vx += ax * h;
      vy += ay * h;
      px += vx * h;
      py += vy * h;

      // Bound maximum displacement from rest anchor so fast swipes stay physically taut
      const offX = px - rx;
      const offY = py - ry;
      const offDist = Math.hypot(offX, offY);
      if (offDist > maxDisp) {
        const kClamp = maxDisp / offDist;
        px = rx + offX * kClamp;
        py = ry + offY * kClamp;
        vx *= 0.65;
        vy *= 0.65;
      }

      field.x[i] = px;
      field.y[i] = py;
      field.vx[i] = vx;
      field.vy[i] = vy;

      const copper = field.copperEnergy[i] ?? 0;
      if (copper > 0) {
        const nextC = Math.max(0, copper - h * 1.15);
        field.copperEnergy[i] = nextC < 0.004 ? 0 : nextC;
      }

      if (stepReset) {
        const posErr = Math.hypot(px - rx, py - ry);
        const speed = Math.hypot(vx, vy);
        if (posErr > maxPosErr) maxPosErr = posErr;
        if (speed > maxSpeed) maxSpeed = speed;
        const cNow = field.copperEnergy[i] ?? 0;
        if (cNow > maxCopper) maxCopper = cNow;
      }
    }
  }

  const settled =
    maxPosErr <= HERO_OPTICS.settlePosEpsilon &&
    maxSpeed <= HERO_OPTICS.settleVelEpsilon &&
    maxCopper <= 0.004 &&
    !wakeActive &&
    Math.abs(foldVelocity) <= 2 &&
    Math.abs(yawVelocity) <= 2;

  if (settled) {
    field.x.set(field.restX);
    field.y.set(field.restY);
    field.vx.fill(0);
    field.vy.fill(0);
    field.copperEnergy.fill(0);
    return false;
  }

  return true;
}

/// <reference types="@webgpu/types" />

import {
  bind,
  createBindGroup,
  createBindGroupLayout,
  createPipelineLayout,
  Device,
  type Buffer,
} from "@vgpu/core";

export type OpticalUniformFrame = {
  readonly width: number;
  readonly height: number;
  readonly time: number;
  readonly progress: number;
  readonly pointerX: number;
  readonly pointerY: number;
  readonly dark: number;
  readonly sweep: number;
};

export type VgpuSurfaceRenderer = {
  render(frame: OpticalUniformFrame): boolean;
  dispose(): void;
};

type SharedDeviceRecord = {
  readonly device: Device;
  readonly format: GPUTextureFormat;
  readonly lossListeners: Set<() => void>;
};

let sharedPromise: Promise<SharedDeviceRecord | null> | null = null;
let sharedRecord: SharedDeviceRecord | null = null;

async function acquireSharedDevice(): Promise<SharedDeviceRecord | null> {
  if (sharedRecord) {
    return sharedRecord;
  }
  if (sharedPromise) {
    return sharedPromise;
  }
  if (typeof navigator === "undefined" || !("gpu" in navigator) || !navigator.gpu) {
    return null;
  }

  sharedPromise = (async () => {
    try {
      const adapter = await navigator.gpu.requestAdapter({ powerPreference: "low-power" });
      if (!adapter) {
        return null;
      }
      const gpuDevice = await adapter.requestDevice();
      const format = navigator.gpu.getPreferredCanvasFormat();
      const device = new Device(gpuDevice, adapter.info ?? null);
      const lossListeners = new Set<() => void>();
      const record: SharedDeviceRecord = { device, format, lossListeners };
      sharedRecord = record;

      void gpuDevice.lost.then(() => {
        if (sharedRecord === record) {
          sharedRecord = null;
          sharedPromise = null;
        }
        for (const listener of lossListeners) {
          listener();
        }
        lossListeners.clear();
      });

      return record;
    } catch {
      sharedPromise = null;
      return null;
    }
  })();

  return sharedPromise;
}

const FULLSCREEN_VERTEX_WGSL = /* wgsl */ `
struct VertexOut {
  @builtin(position) pos: vec4<f32>,
  @location(0) uv: vec2<f32>,
};

@vertex
fn vs_main(@builtin(vertex_index) idx: u32) -> VertexOut {
  var positions = array<vec2<f32>, 3>(
    vec2<f32>(-1.0, -3.0),
    vec2<f32>(3.0, 1.0),
    vec2<f32>(-1.0, 1.0),
  );
  let p = positions[idx];
  var out: VertexOut;
  out.pos = vec4<f32>(p, 0.0, 1.0);
  out.uv = vec2<f32>(p.x * 0.5 + 0.5, 0.5 - p.y * 0.5);
  return out;
}
`;

const SHARED_OPTICS_WGSL = /* wgsl */ `
struct Uniforms {
  resolution: vec2<f32>,
  time: f32,
  progress: f32,
  pointer: vec2<f32>,
  dark: f32,
  sweep: f32,
};

@group(0) @binding(0) var<uniform> u: Uniforms;

const LEAN_RAD: f32 = 0.45204027;
const FRESNEL_F0: f32 = 0.0362;
const SHIFT_R: f32 = 0.15262;
const SHIFT_G: f32 = 0.15686;
const SHIFT_B: f32 = 0.16097;

fn rot2d(p: vec2<f32>, a: f32) -> vec2<f32> {
  let c = cos(a);
  let s = sin(a);
  return vec2<f32>(c * p.x - s * p.y, s * p.x + c * p.y);
}

fn sdRoundedBox(p: vec2<f32>, b: vec2<f32>, r: f32) -> f32 {
  let q = abs(p) - b + vec2<f32>(r, r);
  return length(max(q, vec2<f32>(0.0))) + min(max(q.x, q.y), 0.0) - r;
}

fn sdSegment(p: vec2<f32>, a: vec2<f32>, b: vec2<f32>) -> f32 {
  let pa = p - a;
  let ba = b - a;
  let h = clamp(dot(pa, ba) / max(dot(ba, ba), 1e-6), 0.0, 1.0);
  return length(pa - ba * h);
}

fn prismGradient(t: f32) -> vec3<f32> {
  let cobalt = vec3<f32>(0.184, 0.435, 0.894);
  let ice = vec3<f32>(0.749, 0.894, 1.0);
  let copper = vec3<f32>(1.0, 0.663, 0.369);
  if (t < 0.52) {
    return mix(cobalt, ice, clamp(t / 0.52, 0.0, 1.0));
  }
  return mix(ice, copper, clamp((t - 0.52) / 0.48, 0.0, 1.0));
}

fn latticePattern(px: vec2<f32>, spacing: f32, radius: f32) -> f32 {
  let cell = fract(px / spacing + 0.5) - 0.5;
  let d = length(cell * spacing);
  return 1.0 - smoothstep(radius - 0.55, radius + 0.55, d);
}
`;

export const HERO_SLABS_WGSL = /* wgsl */ `
${FULLSCREEN_VERTEX_WGSL}
${SHARED_OPTICS_WGSL}

fn sdSlab(px: vec2<f32>, center: vec2<f32>, halfSize: vec2<f32>, lean: f32, rad: f32) -> f32 {
  let q = rot2d(px - center, -lean);
  return sdRoundedBox(q, halfSize, rad);
}

fn sdCrystalDiamond(px: vec2<f32>, center: vec2<f32>, size: vec2<f32>, lean: f32) -> f32 {
  let q = abs(rot2d(px - center, -lean));
  let n = normalize(vec2<f32>(size.y, size.x));
  return dot(q, n) - (size.x * size.y) / length(size);
}

@fragment
fn fs_main(@location(0) uv: vec2<f32>) -> @location(0) vec4<f32> {
  let res = u.resolution;
  let px = uv * res;
  let dark = u.dark;
  let t = u.time;

  // Rise-in settle offset (24px -> 0px)
  let rise = (1.0 - smoothstep(0.0, 1.0, u.progress)) * 24.0;
  let slabH = min(max(res.y * 0.24, 150.0), res.y * 0.27);
  let slabW = clamp(res.x * 0.042, 34.0, 58.0);
  let halfSize = vec2<f32>(slabW, slabH);

  let leftCenter = vec2<f32>(res.x * 0.052, res.y * 0.62 + rise);
  let rightCenter = vec2<f32>(res.x * 0.948, res.y * 0.62 + rise);

  // Subtle ambient 18px optical dot lattice in the lower stage zone behind the floating 3D Duo
  let stageVert = smoothstep(0.36, 0.50, uv.y) * (1.0 - smoothstep(0.84, 0.96, uv.y));
  let stageRadial = 1.0 - smoothstep(0.18, 0.52, abs(uv.x - 0.5));
  let gutterMask = (1.0 - smoothstep(0.06, 0.24, uv.x)) + smoothstep(0.76, 0.94, uv.x);
  let latticeMask = clamp(gutterMask * 0.8 + stageRadial * 0.48, 0.0, 1.0) * stageVert;
  let ambientLattice = latticePattern(px, 18.0, 1.1) * latticeMask;
  let latticeTint = mix(vec3<f32>(0.24, 0.28, 0.36), vec3<f32>(0.72, 0.82, 0.96), dark);

  var col = latticeTint * ambientLattice * mix(0.18, 0.24, dark);
  var alpha = ambientLattice * mix(0.18, 0.24, dark);

  // Soft studio caustic bloom & precision optical lens ring behind the floating 3D phone
  let haloCenter = vec2<f32>(res.x * 0.5, res.y * 0.635);
  let haloVec = (uv - vec2<f32>(0.5, 0.635)) / vec2<f32>(0.34, 0.22);
  let halo = exp(-dot(haloVec, haloVec) * 1.6) * stageVert;
  let haloCol = mix(vec3<f32>(0.72, 0.86, 1.0), vec3<f32>(0.22, 0.48, 0.92), dark);
  col += haloCol * halo * mix(0.11, 0.16, dark);
  alpha = max(alpha, halo * mix(0.11, 0.16, dark));

  // Fine calibrated optical reticle arcs behind the 3D Duo
  let pOff = u.pointer - vec2<f32>(0.5, 0.5);
  let ringDist = length(px - (haloCenter - pOff * vec2<f32>(14.0, 10.0)));
  let ringR1 = min(res.x, res.y) * 0.24;
  let ringR2 = min(res.x, res.y) * 0.34;
  let ring1 = (1.0 - smoothstep(0.5, 1.8, abs(ringDist - ringR1))) * stageVert * mix(0.11, 0.15, dark);
  let ring2 = (1.0 - smoothstep(0.5, 1.8, abs(ringDist - ringR2))) * stageVert * mix(0.07, 0.10, dark);
  let ringTint = mix(vec3<f32>(0.22, 0.46, 0.88), vec3<f32>(0.75, 0.89, 1.0), dark);
  col = mix(col, ringTint, clamp(ring1 + ring2, 0.0, 1.0));
  alpha = max(alpha, ring1 + ring2);

  // Pointer-tracked softbox key light
  let lightDir = normalize(vec3<f32>(-0.46 + pOff.x * 0.32, -0.56 + pOff.y * 0.26, 0.68));
  let viewDir = vec3<f32>(0.0, 0.0, 1.0);
  let halfVec = normalize(lightDir + viewDir);

  // 6 sharp-faceted optical crystal diamond prisms framing the open cavity (never overlapping outer slabs)
  var crystals = array<vec4<f32>, 6>(
    vec4<f32>(0.21, 0.53, 26.0, 52.0),
    vec4<f32>(0.29, 0.75, 20.0, 42.0),
    vec4<f32>(0.34, 0.49, 14.0, 28.0),
    vec4<f32>(0.66, 0.50, 15.0, 30.0),
    vec4<f32>(0.72, 0.74, 22.0, 46.0),
    vec4<f32>(0.79, 0.54, 28.0, 56.0),
  );

  for (var i = 0; i < 6; i = i + 1) {
    let specItem = crystals[i];
    let fi = f32(i);
    let side = select(1.0, -1.0, specItem.x < 0.5);
    let depth = 0.48 + fract(fi * 0.37) * 0.52;
    let driftX = sin(t * (0.45 + depth * 0.22) + fi * 1.9) * 5.0 * depth;
    let driftY = cos(t * (0.55 + depth * 0.22) + fi * 2.3) * 7.0 * depth;
    let center = vec2<f32>(
      specItem.x * res.x + driftX - pOff.x * 26.0 * depth,
      specItem.y * res.y + rise * depth + driftY - pOff.y * 18.0 * depth,
    );
    let sz = vec2<f32>(specItem.z, specItem.w) * clamp(res.x / 1440.0, 0.74, 1.05);
    let lean = side * LEAN_RAD;

    let dC = sdCrystalDiamond(px, center, sz, lean);
    if (dC < 14.0) {
      let qC = rot2d(px - center, -lean);
      let glowC = exp(-max(dC, 0.0) * 0.22) * mix(0.06, 0.16, dark);
      col += mix(vec3<f32>(0.45, 0.72, 1.0), vec3<f32>(0.75, 0.89, 1.0), dark) * glowC;
      alpha = max(alpha, glowC * 0.75);

      let maskC = 1.0 - smoothstep(-0.9, 0.9, dC);
      if (maskC > 0.001) {
        // Faceted crystal planes (left/right facet catchlight split along spine)
        let facetSplit = smoothstep(-2.0, 2.0, qC.x);
        let bevelC = 1.0 - smoothstep(0.0, 8.0, -dC);
        let gxC = sdCrystalDiamond(px + vec2<f32>(1.2, 0.0), center, sz, lean) - dC;
        let gyC = sdCrystalDiamond(px + vec2<f32>(0.0, 1.2), center, sz, lean) - dC;
        let nc = normalize(vec3<f32>(gxC * 0.65 * bevelC + (facetSplit - 0.5) * 0.28, gyC * 0.65 * bevelC, 1.0));
        let fC = FRESNEL_F0 + (1.0 - FRESNEL_F0) * pow(1.0 - clamp(dot(nc, viewDir), 0.0, 1.0), 3.6);
        let spC = pow(max(dot(nc, halfVec), 0.0), 64.0) * 0.62;

        let gLight = mix(vec3<f32>(0.98, 0.99, 1.0), vec3<f32>(0.18, 0.25, 0.38), dark);
        let gShade = mix(vec3<f32>(0.84, 0.90, 0.98), vec3<f32>(0.09, 0.13, 0.21), dark);
        var facetCol = mix(gLight, gShade, facetSplit);
        facetCol = mix(facetCol, vec3<f32>(0.94, 0.98, 1.0), clamp(fC * 1.35, 0.0, 0.62)) + vec3<f32>(1.0) * spC;

        // Spine refraction highlight
        let spine = (1.0 - smoothstep(0.0, 1.6, abs(qC.x))) * 0.42;
        facetCol += vec3<f32>(0.86, 0.94, 1.0) * spine;

        // Single lit prism cut edge on the inner side
        let edgeC = smoothstep(-2.2, 0.0, dC) * select(step(qC.x, 0.0), step(0.0, qC.x), side < 0.0);
        let pT = clamp((qC.y / max(sz.y, 1.0)) * 0.5 + 0.5, 0.0, 1.0);
        facetCol = mix(facetCol, prismGradient(pT), edgeC * 0.92);

        let opC = mix(0.42, 0.56, dark) * (0.7 + depth * 0.3) + edgeC * 0.36 + spC * 0.28;
        col = mix(col, facetCol, maskC * opC);
        alpha = max(alpha, maskC * opC);
      }
    }
  }

  // 12 razor-thin encrypted light-guide streaks angled at +-25.9 deg
  for (var s = 0; s < 12; s = s + 1) {
    let fs = f32(s);
    let side = select(1.0, -1.0, s < 6);
    let lane = fract(fs * 0.293 + 0.14);
    let travel = fract(t * (0.09 + fract(fs * 0.19) * 0.06) + fs * 0.17);
    let baseX = select(0.56 + lane * 0.31, 0.13 + lane * 0.31, s < 6) * res.x - pOff.x * 16.0;
    let baseY = (0.43 + travel * 0.46) * res.y;
    let fade = sin(travel * 3.14159265);
    let lean = side * LEAN_RAD;
    let dir = vec2<f32>(sin(lean), cos(lean));
    let len = 18.0 + fract(fs * 0.43) * 20.0;
    let dS = sdSegment(px, vec2<f32>(baseX, baseY) - dir * len * 0.5, vec2<f32>(baseX, baseY) + dir * len * 0.5);
    if (dS < 5.0) {
      let core = (1.0 - smoothstep(0.5, 1.8, dS)) * fade;
      let glow = exp(-dS * 0.75) * fade * 0.38;
      let tint = select(vec3<f32>(0.749, 0.894, 1.0), vec3<f32>(0.184, 0.435, 0.894), (s % 2) == 0);
      let sAlpha = (core * 0.78 + glow) * mix(0.65, 0.90, dark);
      col = mix(col, tint + vec3<f32>(0.28) * core, clamp(sAlpha, 0.0, 1.0));
      alpha = max(alpha, sAlpha);
    }
  }

  // 32 domed optical glass lens beads (ADR 0020 32-byte protocol grains shimmering in depth)
  for (var b = 0; b < 32; b = b + 1) {
    let fb = f32(b);
    let uX = 0.13 + fract(fb * 0.6180339 + 0.05) * 0.74;
    let uY = 0.42 + fract(fb * 0.381966 + 0.19) * 0.46;
    let depth = 0.35 + fract(fb * 0.29) * 0.65;
    let bx = uX * res.x + sin(t * (0.55 + depth * 0.3) + fb * 1.7) * 6.5 * depth - pOff.x * 24.0 * depth;
    let by = uY * res.y + cos(t * (0.48 + depth * 0.3) + fb * 2.1) * 7.5 * depth - pOff.y * 15.0 * depth;
    let br = (1.9 + fract(fb * 0.53) * 3.6) * (0.8 + depth * 0.3);
    let rel = px - vec2<f32>(bx, by);
    let dist = length(rel);
    if (dist < br + 5.0) {
      let bMask = 1.0 - smoothstep(br - 0.65, br + 0.65, dist);
      let bGlow = exp(-max(dist - br * 0.35, 0.0) * 0.55) * 0.28;
      let isCopper = (b % 7) == 0;
      let baseTint = select(
        mix(vec3<f32>(0.34, 0.60, 0.96), vec3<f32>(0.75, 0.90, 1.0), dark),
        mix(vec3<f32>(0.82, 0.44, 0.18), vec3<f32>(1.0, 0.66, 0.37), dark),
        isCopper,
      );
      let catchPos = rel - vec2<f32>(-br * 0.32, -br * 0.32);
      let catchlight = exp(-dot(catchPos, catchPos) / max(br * br * 0.18, 0.45));
      let rim = smoothstep(br * 0.5, br, dist) * bMask;
      let beadCol = mix(baseTint * 0.62 + vec3<f32>(0.38), vec3<f32>(1.0), catchlight * 0.9 + rim * 0.38);
      let beadAlpha = bMask * mix(0.72, 0.88, dark) + bGlow;
      col = mix(col, beadCol, clamp(beadAlpha, 0.0, 1.0));
      alpha = max(alpha, beadAlpha);
    }
  }

  // LEFT SLAB: Solid satin Mac pane (reflects, never refracts, 2px inner cut edge)
  let dLeft = sdSlab(px, leftCenter, halfSize, -LEAN_RAD, 10.0);
  if (dLeft < 18.0) {
    let qL = rot2d(px - leftCenter, LEAN_RAD);
    let shadow = exp(-max(dLeft, 0.0) * 0.14) * mix(0.11, 0.28, dark);
    col = mix(col, vec3<f32>(0.03, 0.035, 0.045), shadow * (1.0 - step(dLeft, 0.0)));
    alpha = max(alpha, shadow * 0.85);

    let fillMask = 1.0 - smoothstep(-1.0, 1.0, dLeft);
    if (fillMask > 0.001) {
      let eps = 1.5;
      let gx = sdSlab(px + vec2<f32>(eps, 0.0), leftCenter, halfSize, -LEAN_RAD, 10.0) - dLeft;
      let gy = sdSlab(px + vec2<f32>(0.0, eps), leftCenter, halfSize, -LEAN_RAD, 10.0) - dLeft;
      let bevel = 1.0 - smoothstep(0.0, 14.0, -dLeft);
      let N = normalize(vec3<f32>(gx * 0.45 * bevel, gy * 0.45 * bevel, 1.0));
      let fresnel = FRESNEL_F0 + (1.0 - FRESNEL_F0) * pow(1.0 - clamp(dot(N, viewDir), 0.0, 1.0), 5.0);
      let spec = pow(max(dot(N, halfVec), 0.0), 64.0) * 0.26;

      let sweepPos = mix(-slabH, slabH, u.sweep);
      let softbox = exp(-pow((qL.y - sweepPos) / (slabH * 0.42), 2.0)) * (1.0 - smoothstep(0.65, 1.0, u.sweep) * 0.55);

      let satinBase = mix(vec3<f32>(0.905, 0.898, 0.878), vec3<f32>(0.115, 0.122, 0.145), dark);
      let faceCol = satinBase + vec3<f32>(1.0) * (fresnel * 0.26 + spec + softbox * mix(0.14, 0.12, dark));

      let innerEdge = smoothstep(-2.4, 0.0, dLeft) * smoothstep(slabW * 0.55, slabW * 0.96, qL.x);
      let prismT = clamp((qL.y / slabH) * 0.5 + 0.5, 0.0, 1.0);
      let litEdge = prismGradient(prismT) * innerEdge * (0.76 + softbox * 0.24);

      let outL = mix(faceCol, litEdge + faceCol * 0.22, innerEdge * 0.88);
      col = mix(col, outL, fillMask);
      alpha = mix(alpha, 0.94, fillMask);
    }
  }

  // RIGHT SLAB: Clear refractive iPhone optical pane (n=1.47, RGB dispersion on bevel, displaced lattice)
  let dRight = sdSlab(px, rightCenter, halfSize, LEAN_RAD, 10.0);
  if (dRight < 28.0) {
    let qR = rot2d(px - rightCenter, -LEAN_RAD);
    let causticDist = length((px - (rightCenter + vec2<f32>(-14.0, slabH * 0.88))) / vec2<f32>(slabW * 1.4, 18.0));
    let caustic = exp(-causticDist * causticDist * 1.8) * 0.055;
    col += prismGradient(clamp(uv.y, 0.0, 1.0)) * caustic;
    alpha = max(alpha, caustic);

    let fillMask = 1.0 - smoothstep(-1.0, 1.0, dRight);
    if (fillMask > 0.001) {
      let eps = 1.5;
      let gx = sdSlab(px + vec2<f32>(eps, 0.0), rightCenter, halfSize, LEAN_RAD, 10.0) - dRight;
      let gy = sdSlab(px + vec2<f32>(0.0, eps), rightCenter, halfSize, LEAN_RAD, 10.0) - dRight;
      let bevel = 1.0 - smoothstep(0.0, 16.0, -dRight);
      let N = normalize(vec3<f32>(gx * 0.55 * bevel, gy * 0.55 * bevel, 1.0));
      let fresnel = FRESNEL_F0 + (1.0 - FRESNEL_F0) * pow(1.0 - clamp(dot(N, viewDir), 0.0, 1.0), 5.0);
      let spec = pow(max(dot(N, halfVec), 0.0), 96.0) * 0.44;

      let thickness = 46.0;
      let lR = latticePattern(px + vec2<f32>(SHIFT_R * thickness, 0.0) + N.xy * 4.5, 16.0, 1.45);
      let lG = latticePattern(px + vec2<f32>(SHIFT_G * thickness, 0.0) + N.xy * 4.5, 16.0, 1.45);
      let lB = latticePattern(px + vec2<f32>(SHIFT_B * thickness, 0.0) + N.xy * 4.5, 16.0, 1.45);
      let refractedDots = vec3<f32>(lR, lG, lB);

      let sweepPos = mix(-slabH, slabH, u.sweep);
      let softbox = exp(-pow((qR.y - sweepPos) / (slabH * 0.36), 2.0)) * (1.0 - smoothstep(0.65, 1.0, u.sweep) * 0.5);

      let glassTint = mix(vec3<f32>(0.96, 0.97, 0.99), vec3<f32>(0.11, 0.14, 0.20), dark);
      let dotColor = mix(vec3<f32>(0.16, 0.26, 0.46), vec3<f32>(0.76, 0.88, 1.0), dark);
      let transmitted = glassTint + refractedDots * dotColor * mix(0.32, 0.55, dark);
      let reflected = vec3<f32>(0.92, 0.96, 1.0) * (0.28 + softbox * 0.45);

      var faceCol = mix(transmitted, reflected, clamp(fresnel * 1.4, 0.0, 0.65)) + vec3<f32>(1.0) * spec;

      let innerEdge = smoothstep(-2.6, 0.0, dRight) * (1.0 - smoothstep(-slabW * 0.96, -slabW * 0.55, qR.x));
      let prismT = clamp((qR.y / slabH) * 0.5 + 0.5, 0.0, 1.0);
      let edgeColor = prismGradient(prismT);
      faceCol = mix(faceCol, edgeColor, innerEdge * 0.92);

      let outerRim = smoothstep(-1.4, 0.0, dRight) * (1.0 - innerEdge);
      faceCol += vec3<f32>(0.75, 0.85, 0.98) * outerRim * mix(0.28, 0.34, dark);

      col = mix(col, faceCol, fillMask);
      alpha = mix(alpha, mix(0.56, 0.66, dark) + innerEdge * 0.36 + spec * 0.3, fillMask);
    }
  }

  let finalAlpha = clamp(alpha, 0.0, 1.0);
  let finalRgb = clamp(col, vec3<f32>(0.0), vec3<f32>(1.0));
  return vec4<f32>(finalRgb * finalAlpha, finalAlpha);
}
`;

export const GLASS_MARK_WGSL = /* wgsl */ `
${FULLSCREEN_VERTEX_WGSL}
${SHARED_OPTICS_WGSL}

// Pinned SVG <clipPath> in download-glass-mark.tsx is the sole silhouette mask from docs/assets/vetro-mark.svg.
// This shader fills 100% of the left (Mac) and right (Client) half-planes split cleanly along the 32-unit diagonal
// seam corridor so every pixel inside either master path receives full optical shading with zero missing corners.

fn seamCenterX(y: f32) -> f32 {
  return 204.5 + 0.48526 * (y - 143.6);
}

@fragment
fn fs_main(@location(0) uv: vec2<f32>) -> @location(0) vec4<f32> {
  // Normalize to the 512x512 master coordinate space
  let g = uv * 512.0;

  // Seam closes smoothly from 3/16 (extra 28 units each side) to pinned 1/16 (0 extra)
  let settle = smoothstep(0.0, 1.0, u.progress);
  let extraSep = (1.0 - settle) * 28.0;

  let lightDir = normalize(vec3<f32>(-0.46 + (u.pointer.x - 0.5) * 0.34, -0.58 + (u.pointer.y - 0.5) * 0.24, 0.68));
  let viewDir = vec3<f32>(0.0, 0.0, 1.0);
  let halfVec = normalize(lightDir + viewDir);

  let sweepLine = mix(110.0, 420.0, u.sweep);
  let sweepGlow = exp(-pow((g.y - sweepLine) / 50.0, 2.0)) * (1.0 - smoothstep(0.7, 1.0, u.sweep) * 0.60);

  // Split cleanly down the 32-unit diagonal seam corridor between macPane and clientPane
  let isRightPane = g.x >= seamCenterX(g.y);

  var col = vec3<f32>(0.0);
  var alpha = 1.0;

  if (!isRightPane) {
    // LEFT PANE (Mac): solid architectural white-mineral satin shifted with the closing seam
    let pL = g + vec2<f32>(extraSep, 0.0);
    let macGrad = clamp((pL.x - 71.0) / 240.0 * 0.55 + (pL.y - 138.0) / 272.0 * 0.45, 0.0, 1.0);
    let bevelN = normalize(vec3<f32>((pL.x - 190.0) * 0.0025, (pL.y - 274.0) * 0.0022, 1.0));
    let spec = pow(max(dot(bevelN, halfVec), 0.0), 64.0) * 0.26;
    let baseMac = mix(vec3<f32>(0.985, 0.982, 0.974), vec3<f32>(0.875, 0.868, 0.848), macGrad);
    col = baseMac + vec3<f32>(1.0) * (spec + sweepGlow * 0.14);
    alpha = 0.99;
  } else {
    // RIGHT PANE (iPhone / iPad): clear optical glass refracting the dot lattice (n=1.47, RGB dispersion)
    let pR = g - vec2<f32>(extraSep, 0.0);
    let dUpperSeam = sdSegment(pR, vec2<f32>(325.3, 143.6), vec2<f32>(274.6, 249.7));
    let dLowerSeam = sdSegment(pR, vec2<f32>(274.6, 249.7), vec2<f32>(330.2, 366.0));
    let dSeam = min(dUpperSeam, dLowerSeam);

    let dOuter = sdSegment(pR, vec2<f32>(441.0, 152.4), vec2<f32>(337.4, 366.0));
    let bevelFactor = 1.0 - smoothstep(0.0, 24.0, min(dSeam, dOuter));
    let tiltX = select(0.45, -0.45, dSeam < dOuter);
    let N = normalize(vec3<f32>(tiltX * bevelFactor, (pR.y - 252.0) * 0.0018, 1.0));
    let fresnel = FRESNEL_F0 + (1.0 - FRESNEL_F0) * pow(1.0 - clamp(dot(N, viewDir), 0.0, 1.0), 4.5);
    let spec = pow(max(dot(N, halfVec), 0.0), 84.0) * 0.52;

    // Displace background dot lattice sideways by 0.157 * thickness
    let thickness = 88.0;
    let lR = latticePattern(pR + vec2<f32>(SHIFT_R * thickness, 0.0) + N.xy * 10.0, 24.0, 2.5);
    let lG = latticePattern(pR + vec2<f32>(SHIFT_G * thickness, 0.0) + N.xy * 10.0, 24.0, 2.5);
    let lB = latticePattern(pR + vec2<f32>(SHIFT_B * thickness, 0.0) + N.xy * 10.0, 24.0, 2.5);

    let glassBody = vec3<f32>(0.16, 0.21, 0.29) + vec3<f32>(lR, lG, lB) * vec3<f32>(0.68, 0.86, 1.0) * 0.52;
    let refl = vec3<f32>(0.90, 0.95, 1.0) * (0.34 + sweepGlow * 0.52);
    var outR = mix(glassBody, refl, clamp(fresnel * 1.5 + 0.14, 0.0, 0.72)) + vec3<f32>(1.0) * spec;

    // Single lit inner seam cut edge hugging the pinned clientPane seam segments
    let seamEdge = 1.0 - smoothstep(2.0, 8.5, dSeam);
    let prismT = clamp((pR.y - 138.0) / 230.0, 0.0, 1.0);
    outR = mix(outR, prismGradient(prismT), seamEdge * 0.94);

    // Subtle outer crystal rim
    let outerRim = (1.0 - smoothstep(1.5, 5.5, dOuter)) * (1.0 - seamEdge);
    outR += vec3<f32>(0.75, 0.89, 1.0) * outerRim * 0.40;

    col = outR;
    alpha = clamp(0.78 + seamEdge * 0.20 + spec * 0.22, 0.0, 1.0);
  }

  let markAlpha = clamp(alpha, 0.0, 1.0);
  let markRgb = clamp(col, vec3<f32>(0.0), vec3<f32>(1.0));
  return vec4<f32>(markRgb * markAlpha, markAlpha);
}
`;

export async function createVgpuOpticalSurface({
  canvas,
  wgsl,
  label,
  onLost,
}: {
  readonly canvas: HTMLCanvasElement;
  readonly wgsl: string;
  readonly label: string;
  readonly onLost?: () => void;
}): Promise<VgpuSurfaceRenderer | null> {
  const shared = await acquireSharedDevice();
  if (!shared) {
    return null;
  }

  const context = canvas.getContext("webgpu");
  if (!context) {
    return null;
  }

  let disposed = false;
  let uniformBuffer: Buffer | null = null;
  const lostHandler = () => {
    disposed = true;
    onLost?.();
  };
  shared.lossListeners.add(lostHandler);

  try {
    context.configure({
      device: shared.device.gpu,
      format: shared.format,
      alphaMode: "premultiplied",
    });

    const shader = shared.device.createShader(wgsl);
    const bindGroupLayout = createBindGroupLayout(shared.device, {
      label: `${label}-bgl`,
      entries: [bind.uniform(0, ["fragment"])],
    });
    const pipelineLayout = createPipelineLayout(shared.device, {
      label: `${label}-pl`,
      bindGroups: [bindGroupLayout],
    });

    uniformBuffer = shared.device.createBuffer({
      label: `${label}-uniforms`,
      size: 32,
      usage: ["uniform", "copy_dst"],
    });

    const bindGroup = createBindGroup(shared.device, {
      label: `${label}-bg`,
      layout: bindGroupLayout,
      entries: [bind.resource(0, uniformBuffer)],
    });

    const pipeline = shared.device.gpu.createRenderPipeline({
      label: `${label}-pipeline`,
      layout: pipelineLayout,
      vertex: {
        module: shader.gpu,
        entryPoint: "vs_main",
      },
      fragment: {
        module: shader.gpu,
        entryPoint: "fs_main",
        targets: [
          {
            format: shared.format,
          },
        ],
      },
      primitive: {
        topology: "triangle-list",
      },
    });

    const uniformData = new Float32Array(8);

    return {
      render(frame) {
        if (disposed || !uniformBuffer) {
          return false;
        }
        try {
          uniformData[0] = frame.width;
          uniformData[1] = frame.height;
          uniformData[2] = frame.time;
          uniformData[3] = frame.progress;
          uniformData[4] = frame.pointerX;
          uniformData[5] = frame.pointerY;
          uniformData[6] = frame.dark;
          uniformData[7] = frame.sweep;
          uniformBuffer.write(uniformData);

          const textureView = context.getCurrentTexture().createView();
          const encoder = shared.device.gpu.createCommandEncoder();
          const pass = encoder.beginRenderPass({
            colorAttachments: [
              {
                view: textureView,
                clearValue: { r: 0, g: 0, b: 0, a: 0 },
                loadOp: "clear",
                storeOp: "store",
              },
            ],
          });
          pass.setPipeline(pipeline);
          pass.setBindGroup(0, bindGroup);
          pass.draw(3);
          pass.end();
          shared.device.queue.gpu.submit([encoder.finish()]);
          return true;
        } catch {
          return false;
        }
      },
      dispose() {
        if (disposed) {
          return;
        }
        disposed = true;
        shared.lossListeners.delete(lostHandler);
        uniformBuffer?.dispose();
        uniformBuffer = null;
        try {
          context.unconfigure();
        } catch {
          // Ignore teardown errors when device is already lost.
        }
      },
    };
  } catch {
    shared.lossListeners.delete(lostHandler);
    uniformBuffer?.dispose();
    return null;
  }
}

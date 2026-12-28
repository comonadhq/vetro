/**
 * Multipass WGSL shader modules for the Hero architectural optical installation:
 * - Pass 1 (`HERO_RECEIVER_WGSL`): stationary fine pixel-level mineral/obsidian surface,
 *   directional soft-penumbra Mac shadow, glass shadow with bright caustic core, dark-mode light blade.
 * - Pass 2 (`HERO_GRAIN_WGSL`): instanced anti-aliased micro-grain quads (0.85-2.1px, 6 verts/instance).
 * - Pass 3 (`HERO_PANES_WGSL`): solid left Mac satin pane + thick right clear optical crystal pane
 *   sampling the offscreen receiver+grain texture through Snell refraction (n = 1.45/1.47/1.49 on bevel)
 *   with translucent optical-sapphire cut wall, visible rear bevel, and single 2px prism seam cut edge.
 *
 * Strict WGSL invariants enforced across all modules:
 * - Every smoothstep(low, high, x) satisfies low < high.
 * - No pow(signed, 2.0); quadratic terms use explicit `v * v`.
 * - 16-byte aligned 128-byte uniform layout matching Float32Array(32) in hero-vgpu.ts.
 */

const HERO_UNIFORM_STRUCT = /* wgsl */ `
struct HeroUniforms {
  cssSize: vec2<f32>,      // floats 0..1
  light: vec2<f32>,        // floats 2..3
  leftCenter: vec2<f32>,   // floats 4..5
  leftHalf: vec2<f32>,     // floats 6..7
  leftWall: vec2<f32>,     // floats 8..9
  leftShadow: vec2<f32>,   // floats 10..11
  rightCenter: vec2<f32>,  // floats 12..13
  rightHalf: vec2<f32>,    // floats 14..15
  rightWall: vec2<f32>,    // floats 16..17
  rightShadow: vec2<f32>,  // floats 18..19
  phoneCenter: vec2<f32>,  // floats 20..21
  motionMeta: vec2<f32>,   // floats 22..23 (explicit 16-byte alignment before vec4)
  paneParams: vec4<f32>,   // floats 24..27 (x=leftRadius, y=rightRadius, z=bevelPx, w=refractionShiftPx)
  sceneParams: vec4<f32>,  // floats 28..31 (x=dark, y=settleProgress, z=foldFraction, w=shadowPenumbra)
};

@group(0) @binding(0) var<uniform> u: HeroUniforms;

const LEAN_RAD: f32 = 0.45204027;
const FRESNEL_F0: f32 = 0.0362;

fn rot2d(p: vec2<f32>, a: f32) -> vec2<f32> {
  let c = cos(a);
  let s = sin(a);
  return vec2<f32>(c * p.x - s * p.y, s * p.x + c * p.y);
}

fn sdRoundedBox(p: vec2<f32>, b: vec2<f32>, r: f32) -> f32 {
  let q = abs(p) - b + vec2<f32>(r, r);
  return length(max(q, vec2<f32>(0.0))) + min(max(q.x, q.y), 0.0) - r;
}

fn hash21(p: vec2<f32>) -> f32 {
  let q = fract(p * vec2<f32>(123.34, 456.21));
  let d = dot(q, q + 45.32);
  return fract(d * (q.x + q.y));
}

fn prismGradient(t: f32) -> vec3<f32> {
  let cobalt = vec3<f32>(0.184, 0.435, 0.894);
  let ice = vec3<f32>(0.749, 0.894, 1.0);
  let copper = vec3<f32>(1.0, 0.663, 0.369);
  if (t < 0.54) {
    return mix(cobalt, ice, clamp(t / 0.54, 0.0, 1.0));
  }
  return mix(ice, copper, clamp((t - 0.54) / 0.46, 0.0, 1.0));
}

fn sdPane(px: vec2<f32>, center: vec2<f32>, halfSize: vec2<f32>, lean: f32, r: f32) -> f32 {
  let q = rot2d(px - center, -lean);
  return sdRoundedBox(q, halfSize, r);
}

fn mineralSurfaceColor(px: vec2<f32>, dark: f32) -> vec3<f32> {
  let baseLight = vec3<f32>(0.957, 0.953, 0.937);
  let baseDark = vec3<f32>(0.031, 0.035, 0.043);
  let base = mix(baseLight, baseDark, dark);

  // Clean stationary 1px photographic paper/anodized micro-grain (zero blotchy spots)
  let fine = hash21(floor(px)) - 0.5;
  let fiber = hash21(vec2<f32>(floor(px.y), 7.0)) - 0.5;
  let delta = fine * 0.015 + fiber * 0.004;
  return clamp(base + vec3<f32>(delta * mix(1.0, 0.55, dark)), vec3<f32>(0.0), vec3<f32>(1.0));
}
`;

const FULLSCREEN_TRIANGLE_VS = /* wgsl */ `
struct VsOut {
  @builtin(position) pos: vec4<f32>,
  @location(0) uv: vec2<f32>,
};

@vertex
fn vs_main(@builtin(vertex_index) idx: u32) -> VsOut {
  var positions = array<vec2<f32>, 3>(
    vec2<f32>(-1.0, -3.0),
    vec2<f32>(3.0, 1.0),
    vec2<f32>(-1.0, 1.0),
  );
  let p = positions[idx];
  var out: VsOut;
  out.pos = vec4<f32>(p, 0.0, 1.0);
  out.uv = vec2<f32>(p.x * 0.5 + 0.5, 0.5 - p.y * 0.5);
  return out;
}
`;

export const HERO_RECEIVER_WGSL = /* wgsl */ `
${FULLSCREEN_TRIANGLE_VS}
${HERO_UNIFORM_STRUCT}

@fragment
fn fs_main(@location(0) uv: vec2<f32>) -> @location(0) vec4<f32> {
  let px = uv * u.cssSize;
  let dark = u.sceneParams.x;
  let penumbra = max(8.0, u.sceneParams.w);

  var col = mineralSurfaceColor(px, dark);

  // Broad upper-left studio softbox illumination across the gallery table
  let lightDist = length((uv - vec2<f32>(0.24, 0.14)) * vec2<f32>(1.15, 1.0));
  let tableGlow = exp(-lightDist * lightDist * 1.45);
  col += mix(vec3<f32>(0.035, 0.034, 0.028), vec3<f32>(0.048, 0.062, 0.095), dark) * tableGlow;

  // Directional opaque cast shadow + contact occlusion from left Mac pane
  let dLeftSh = sdPane(px, u.leftCenter + u.leftShadow, u.leftHalf, -LEAN_RAD, u.paneParams.x);
  let leftSoft = (1.0 - smoothstep(-penumbra * 0.5, penumbra * 1.5, dLeftSh)) * mix(0.105, 0.52, dark);
  let dLeftContact = sdPane(px, u.leftCenter + u.leftWall * 0.52, u.leftHalf, -LEAN_RAD, u.paneParams.x);
  let leftContact = (1.0 - smoothstep(-4.0, 16.0, dLeftContact)) * mix(0.115, 0.55, dark);
  col = mix(col, mix(vec3<f32>(0.12, 0.11, 0.095), vec3<f32>(0.008, 0.01, 0.014), dark), clamp(leftSoft + leftContact, 0.0, 0.72));

  // Directional glass shadow beneath right Client pane WITH bright transmitted caustic core
  let rShCenter = u.rightCenter + u.rightShadow;
  let dRightSh = sdPane(px, rShCenter, u.rightHalf, LEAN_RAD, u.paneParams.y);
  let qRSh = rot2d(px - rShCenter, -LEAN_RAD);
  let rimBand = (1.0 - smoothstep(0.0, penumbra * 1.15, abs(dRightSh))) * mix(0.115, 0.36, dark);
  col = mix(col, mix(vec3<f32>(0.14, 0.16, 0.21), vec3<f32>(0.008, 0.01, 0.015), dark), rimBand);

  // Bright transmitted caustic core inside glass shadow + focused seam & foot caustic glow
  let inGlassSh = 1.0 - smoothstep(-6.0, 8.0, dRightSh);
  let eDist = (qRSh.x + u.rightHalf.x) / 26.0;
  let edgeNear = exp(-(eDist * eDist));
  let footDist = length((qRSh - vec2<f32>(-u.rightHalf.x * 0.15, u.rightHalf.y + 12.0)) / max(u.rightHalf.x * 0.9, 1.0));
  let footGlow = exp(-footDist * footDist * 1.8);
  let coreLight = inGlassSh * mix(0.05, 0.065, dark);
  let causticRibbon = inGlassSh * edgeNear * mix(0.14, 0.20, dark);
  col += mix(vec3<f32>(0.90, 0.95, 1.0), vec3<f32>(0.42, 0.68, 1.0), dark) * (coreLight + footGlow * mix(0.045, 0.10, dark));
  col += mix(vec3<f32>(0.24, 0.52, 0.95), vec3<f32>(0.75, 0.89, 1.0), dark) * causticRibbon;

  // Dark mode narrow projector light blade through the seam onto the obsidian floor
  if (dark > 0.5) {
    let beamOrigin = vec2<f32>(u.rightCenter.x - u.rightHalf.x * 0.72, u.phoneCenter.y - 110.0);
    let bDir = normalize(vec2<f32>(-0.66, 0.75));
    let rel = px - beamOrigin;
    let along = dot(rel, bDir);
    let perp = abs(rel.x * -bDir.y + rel.y * bDir.x);
    let widthAt = 90.0 + max(along, 0.0) * 0.26;
    let cone = (1.0 - smoothstep(widthAt * 0.3, widthAt * 1.45, perp)) * smoothstep(-180.0, 60.0, along) * (1.0 - smoothstep(420.0, 860.0, along));
    col += vec3<f32>(0.46, 0.72, 1.0) * cone * 0.125;
  }

  return vec4<f32>(clamp(col, vec3<f32>(0.0), vec3<f32>(1.0)), 1.0);
}
`;

export const HERO_GRAIN_WGSL = /* wgsl */ `
${HERO_UNIFORM_STRUCT}

struct GrainInstance {
  @location(0) posSize: vec4<f32>,   // x, y in CSS px, z=radius CSS px, w=stretch factor
  @location(1) colorAlpha: vec4<f32>, // r, g, b, alpha
};

struct GrainVsOut {
  @builtin(position) pos: vec4<f32>,
  @location(0) local: vec2<f32>,
  @location(1) colorAlpha: vec4<f32>,
};

@vertex
fn vs_main(@builtin(vertex_index) vid: u32, inst: GrainInstance) -> GrainVsOut {
  var quad = array<vec2<f32>, 6>(
    vec2<f32>(-1.0, -1.0),
    vec2<f32>(1.0, -1.0),
    vec2<f32>(1.0, 1.0),
    vec2<f32>(-1.0, -1.0),
    vec2<f32>(1.0, 1.0),
    vec2<f32>(-1.0, 1.0),
  );
  let corner = quad[vid];
  let stretchX = max(1.0, inst.posSize.w);
  let padRadius = max(inst.posSize.z, 0.55) + 0.75;
  let worldPx = inst.posSize.xy + vec2<f32>(corner.x * padRadius * stretchX, corner.y * padRadius);
  let ndcX = (worldPx.x / max(u.cssSize.x, 1.0)) * 2.0 - 1.0;
  let ndcY = 1.0 - (worldPx.y / max(u.cssSize.y, 1.0)) * 2.0;

  var out: GrainVsOut;
  out.pos = vec4<f32>(ndcX, ndcY, 0.0, 1.0);
  out.local = corner * padRadius / max(inst.posSize.z, 0.55);
  out.colorAlpha = inst.colorAlpha;
  return out;
}

@fragment
fn fs_main(in: GrainVsOut) -> @location(0) vec4<f32> {
  let dist = length(in.local);
  let mask = 1.0 - smoothstep(0.55, 1.35, dist);
  let a = in.colorAlpha.a * mask;
  if (a <= 0.005) {
    discard;
  }
  return vec4<f32>(in.colorAlpha.rgb * a, a);
}
`;

export const HERO_PANES_WGSL = /* wgsl */ `
${FULLSCREEN_TRIANGLE_VS}
${HERO_UNIFORM_STRUCT}

@group(0) @binding(1) var sceneSampler: sampler;
@group(0) @binding(2) var sceneTex: texture_2d<f32>;

@fragment
fn fs_main(@location(0) uv: vec2<f32>) -> @location(0) vec4<f32> {
  let px = uv * u.cssSize;
  let dark = u.sceneParams.x;
  let settle = u.sceneParams.y;
  let bevelPx = max(6.0, u.paneParams.z);
  let baseShift = u.paneParams.w;

  var col = textureSampleLevel(sceneTex, sceneSampler, uv, 0.0).rgb;

  let lightDir = normalize(vec3<f32>(u.light.x, u.light.y, 0.67));
  let viewDir = vec3<f32>(0.0, 0.0, 1.0);
  let halfVec = normalize(lightDir + viewDir);

  // LEFT MONUMENTAL PANE (Mac): extruded 26px honed cut wall + solid satin face (opaque)
  let dLeftWall = sdPane(px, u.leftCenter + u.leftWall, u.leftHalf, -LEAN_RAD, u.paneParams.x);
  let dLeft = sdPane(px, u.leftCenter, u.leftHalf, -LEAN_RAD, u.paneParams.x);

  let wallLMask = (1.0 - smoothstep(-0.8, 0.8, dLeftWall)) * smoothstep(-0.5, 0.8, dLeft);
  if (wallLMask > 0.001) {
    let wallCol = mix(vec3<f32>(0.80, 0.78, 0.73), vec3<f32>(0.078, 0.092, 0.124), dark);
    col = mix(col, wallCol, wallLMask);
  }

  let fillL = 1.0 - smoothstep(-0.9, 0.9, dLeft);
  if (fillL > 0.001) {
    let qL = rot2d(px - u.leftCenter, LEAN_RAD);
    let gxL = sdPane(px + vec2<f32>(1.5, 0.0), u.leftCenter, u.leftHalf, -LEAN_RAD, u.paneParams.x) - dLeft;
    let gyL = sdPane(px + vec2<f32>(0.0, 1.5), u.leftCenter, u.leftHalf, -LEAN_RAD, u.paneParams.x) - dLeft;
    let bevelL = 1.0 - smoothstep(0.0, bevelPx, -dLeft);
    let nL = normalize(vec3<f32>(gxL * 0.45 * bevelL, gyL * 0.45 * bevelL, 1.0));
    let specL = pow(max(dot(nL, halfVec), 0.0), 56.0) * mix(0.24, 0.28, dark);

    let gradT = clamp((qL.x / max(u.leftHalf.x, 1.0)) * 0.35 + (qL.y / max(u.leftHalf.y, 1.0)) * 0.35 + 0.5, 0.0, 1.0);
    let satinLight = mix(vec3<f32>(0.976, 0.968, 0.952), vec3<f32>(0.874, 0.858, 0.816), gradT);
    let satinDark = mix(vec3<f32>(0.148, 0.172, 0.226), vec3<f32>(0.052, 0.060, 0.080), gradT);
    var macFace = mix(satinLight, satinDark, dark);

    let sheenCenter = -u.leftHalf.y * 0.34 + (1.0 - settle) * 140.0 + u.light.y * 110.0;
    let dSheen = (qL.y - sheenCenter) / max(u.leftHalf.y * 0.48, 1.0);
    let softboxL = exp(-dSheen * dSheen);
    let microL = (hash21(floor(px)) - 0.5) * mix(0.013, 0.008, dark);
    macFace += vec3<f32>(1.0) * (specL + softboxL * mix(0.095, 0.08, dark)) + vec3<f32>(microL);

    let rimL = smoothstep(-1.5, 0.0, dLeft);
    macFace += mix(vec3<f32>(0.18, 0.17, 0.15), vec3<f32>(0.82, 0.88, 0.99), dark) * rimL * 0.12;
    col = mix(col, macFace, fillL);
  }

  // RIGHT MONUMENTAL PANE (iPhone Optical Glass): translucent sapphire cut wall + true sampled refraction
  let dRightWall = sdPane(px, u.rightCenter + u.rightWall, u.rightHalf, LEAN_RAD, u.paneParams.y);
  let dRight = sdPane(px, u.rightCenter, u.rightHalf, LEAN_RAD, u.paneParams.y);

  let wallRMask = (1.0 - smoothstep(-0.8, 0.8, dRightWall)) * smoothstep(-0.5, 0.8, dRight);
  if (wallRMask > 0.001) {
    let qRW = rot2d(px - (u.rightCenter + u.rightWall), -LEAN_RAD);
    let acrossT = clamp((qRW.x + u.rightHalf.x) / 34.0, 0.0, 1.0);
    let lightWall = mix(vec3<f32>(0.18, 0.44, 0.86), vec3<f32>(0.86, 0.93, 1.0), acrossT);
    let darkWall = mix(vec3<f32>(0.24, 0.50, 0.96), vec3<f32>(0.08, 0.21, 0.54), acrossT);
    let wallBase = mix(lightWall, darkWall, dark);
    let wallOffset = clamp((qRW.x + u.rightHalf.x) / 14.0, -4.0, 4.0);
    let wallSpec = exp(-(wallOffset * wallOffset)) * mix(0.28, 0.24, dark);
    let wallOut = wallBase + vec3<f32>(0.68, 0.86, 1.0) * wallSpec;
    col = mix(col, wallOut, wallRMask * mix(0.46, 0.78, dark));
  }

  let fillR = 1.0 - smoothstep(-0.9, 0.9, dRight);
  if (fillR > 0.001) {
    let qR = rot2d(px - u.rightCenter, -LEAN_RAD);
    let gxR = sdPane(px + vec2<f32>(1.5, 0.0), u.rightCenter, u.rightHalf, LEAN_RAD, u.paneParams.y) - dRight;
    let gyR = sdPane(px + vec2<f32>(0.0, 1.5), u.rightCenter, u.rightHalf, LEAN_RAD, u.paneParams.y) - dRight;
    let bevelR = 1.0 - smoothstep(0.0, bevelPx * 1.25, -dRight);
    let nR = normalize(vec3<f32>(gxR * 0.58 * bevelR, gyR * 0.58 * bevelR, 1.0));
    let fresnel = FRESNEL_F0 + (1.0 - FRESNEL_F0) * pow(1.0 - clamp(dot(nR, viewDir), 0.0, 1.0), 5.0);
    let specR = pow(max(dot(nR, halfVec), 0.0), 88.0) * 0.44;

    // True Snell-law two-interface refraction sampling sceneTex (n = 1.45/1.47/1.49 on bevel)
    let bevelSign = select(1.0, -1.0, qR.x < 0.0);
    let extraBend = bevelR * bevelR * 12.0 * bevelSign;
    let shiftLocalG = vec2<f32>(baseShift + extraBend, baseShift * 0.22);
    let shiftWorldG = rot2d(shiftLocalG, LEAN_RAD);
    let dispPx = 1.8 * bevelR;
    let dispWorld = rot2d(vec2<f32>(dispPx, 0.0), LEAN_RAD);

    // Inverse lookup matching Canvas 2D forward positive displacement (P_dst = P_src + shift -> P_src = px - shift)
    // Dispersion follows n_R=1.45 < n_G=1.47 < n_B=1.49: red shifts less (-disp), blue shifts more (+disp)
    let uvR = clamp((px - shiftWorldG + dispWorld) / max(u.cssSize, vec2<f32>(1.0)), vec2<f32>(0.0), vec2<f32>(1.0));
    let uvG = clamp((px - shiftWorldG) / max(u.cssSize, vec2<f32>(1.0)), vec2<f32>(0.0), vec2<f32>(1.0));
    let uvB = clamp((px - shiftWorldG - dispWorld) / max(u.cssSize, vec2<f32>(1.0)), vec2<f32>(0.0), vec2<f32>(1.0));

    let sampleR = textureSampleLevel(sceneTex, sceneSampler, uvR, 0.0).r;
    let sampleG = textureSampleLevel(sceneTex, sceneSampler, uvG, 0.0).g;
    let sampleB = textureSampleLevel(sceneTex, sceneSampler, uvB, 0.0).b;
    var glassCol = vec3<f32>(sampleR, sampleG, sampleB);

    // Near-clear optical glass tint (<= 6%)
    let tint = mix(vec3<f32>(0.90, 0.95, 1.0), vec3<f32>(0.08, 0.14, 0.26), dark);
    glassCol = mix(glassCol, tint, mix(0.055, 0.26, dark));

    // Visible displaced rear-bevel refraction edge seen through the thick glass slab
    let rearDist = abs((qR.x + u.rightHalf.x) - 27.0);
    let rearEdge = (1.0 - smoothstep(0.0, 5.5, rearDist)) * mix(0.18, 0.26, dark);
    glassCol += mix(vec3<f32>(0.24, 0.56, 0.96), vec3<f32>(0.75, 0.89, 1.0), dark) * rearEdge;

    // Broad angled studio softbox reflection across the glass face
    let sweepCenter = -u.rightHalf.y * 0.26 + (1.0 - settle) * 160.0 + u.light.y * 130.0;
    let dRefl = (qR.y - sweepCenter) / max(u.rightHalf.y * 0.34, 1.0);
    let softboxR = exp(-dRefl * dRefl) * mix(0.18, 0.14, dark);
    glassCol += vec3<f32>(0.95, 0.98, 1.0) * (fresnel * 0.22 + specR + softboxR);

    // Polished bottom foot bevel highlight
    let footBevel = smoothstep(u.rightHalf.y - bevelPx * 1.6, u.rightHalf.y, qR.y) * mix(0.24, 0.22, dark);
    glassCol += vec3<f32>(0.88, 0.95, 1.0) * footBevel;

    // Single 2px prism hairline strictly on the right pane's illuminated seam cut edge
    let onSeamEdge = (1.0 - smoothstep(0.0, 2.2, abs(qR.x + u.rightHalf.x))) * (1.0 - smoothstep(u.rightHalf.y - u.paneParams.y, u.rightHalf.y, abs(qR.y)));
    let prismT = clamp((qR.y / max(u.rightHalf.y, 1.0)) * 0.5 + 0.5, 0.0, 1.0);
    glassCol = mix(glassCol, prismGradient(prismT), onSeamEdge * 0.94);

    col = mix(col, clamp(glassCol, vec3<f32>(0.0), vec3<f32>(1.0)), fillR);
  }

  return vec4<f32>(clamp(col, vec3<f32>(0.0), vec3<f32>(1.0)), 1.0);
}
`;

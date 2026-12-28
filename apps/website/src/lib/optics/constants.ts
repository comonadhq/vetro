export const VETRO_OPTICS = {
  leanDeg: 25.9,
  leanRad: (25.9 * Math.PI) / 180,
  seamRatio: 32 / 512,
  ior: {
    red: 1.45,
    green: 1.47,
    blue: 1.49,
  },
  refractionShift: {
    red: 0.15262,
    green: 0.15686,
    blue: 0.16097,
  },
  fresnelF0: 0.0362,
  approvalGrainCount: 32,
  maxDpr: 2,
  maxDecorativePixels: 1_500_000,
} as const;

export const OPTICAL_COLORS = {
  cobaltHex: "#2F6FE4",
  cobaltDarkHex: "#8AAEFF",
  iceHex: "#BFE4FF",
  copperHex: "#B9500F",
  copperDarkHex: "#FFA95E",
  mineralHex: "#F4F3EF",
  obsidian0Hex: "#08090B",
  obsidian1Hex: "#121317",
  obsidianMutedHex: "#A3A7B0",
} as const;

export const TRACKPAD_PHYSICS = {
  gridSpacing: 16,
  influenceRadius: 78,
  omega: 19,
  dampingRatio: 0.88,
  maxDisplacement: 6.72,
  pulseDurationMs: 280,
  pulseRadius: 112,
  pulseBandWidth: 28,
  maxSubstepSeconds: 1 / 120,
  maxFrameDtSeconds: 0.05,
  settlePositionEpsilon: 0.015,
  settleVelocityEpsilon: 0.08,
} as const;

/** Exact pinned Panes V paths from docs/assets/vetro-mark.svg on a 512×512 grid. */
export const VETRO_MARK_PATHS = {
  viewBox: "0 0 512 512",
  macPane:
    "M71 152.4A10 10 0 0 1 80 138L177.7 138A10 10 0 0 1 186.7 143.6L311.8 401.4A6 6 0 0 1 306.4 410L199.8 410A6 6 0 0 1 194.4 406.6Z",
  clientPane:
    "M334.3 138A10 10 0 0 0 325.3 143.6L274.6 248A4 4 0 0 0 274.6 251.4L330.2 366A4 4 0 0 0 337.4 366L441 152.4A10 10 0 0 0 432 138Z",
} as const;

export type OpticalRenderTier = "static" | "webgpu" | "canvas2d";

export function resolveOpticalTier(
  reducedMotion: boolean,
  requestedTier: OpticalRenderTier,
): OpticalRenderTier {
  return reducedMotion ? "static" : requestedTier;
}

export const HERO_OPTICS = {
  // Single directional studio key light (upper-left, aligned with <unfold-device>)
  lightDirX: -0.46,
  lightDirY: -0.58,
  lightDirZ: 0.67,
  refractionShiftPx: 31,
  chromaticSplitPx: 1.7,
  pointerWakeRadiusPx: 132,
  pointerMaxPushPx: 52,
  desktopParticleCount: 1800,
  mobileParticleCount: 0,
  signalGrainCount: 32,
  maxSubstepSeconds: 1 / 120,
  maxFrameDtSeconds: 0.05,
  settlePosEpsilon: 0.06,
  settleVelEpsilon: 0.22,
} as const;

export function clampedBackingSize(
  cssWidth: number,
  cssHeight: number,
  devicePixelRatio: number,
  maxPixels: number = VETRO_OPTICS.maxDecorativePixels,
): { readonly width: number; readonly height: number; readonly scale: number } {
  const safeW = Math.max(1, cssWidth);
  const safeH = Math.max(1, cssHeight);
  let scale = Math.min(Math.max(1, devicePixelRatio || 1), VETRO_OPTICS.maxDpr);
  const area = safeW * safeH * scale * scale;
  if (area > maxPixels) {
    scale *= Math.sqrt(maxPixels / area);
    const width = Math.max(1, Math.floor(safeW * scale));
    const height = Math.max(1, Math.floor(safeH * scale));
    return { width, height, scale: width / safeW };
  }
  const width = Math.max(1, Math.round(safeW * scale));
  const height = Math.max(1, Math.round(safeH * scale));
  if (width * height > maxPixels) {
    const clampedW = Math.max(1, Math.floor(safeW * scale));
    const clampedH = Math.max(1, Math.floor(safeH * scale));
    return { width: clampedW, height: clampedH, scale: clampedW / safeW };
  }
  return { width, height, scale };
}

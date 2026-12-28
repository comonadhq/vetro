import { HERO_OPTICS, VETRO_OPTICS } from "@/lib/optics/constants";

export type Vec2 = {
  readonly x: number;
  readonly y: number;
};

export type RectBounds = {
  readonly left: number;
  readonly top: number;
  readonly right: number;
  readonly bottom: number;
};

export type MonumentalPane = {
  readonly cx: number;
  readonly cy: number;
  readonly halfW: number;
  readonly halfH: number;
  readonly leanRad: number;
  readonly cornerRadius: number;
  readonly bevelPx: number;
  readonly thicknessPx: number;
  readonly wallShiftX: number;
  readonly wallShiftY: number;
  readonly shadowShiftX: number;
  readonly shadowShiftY: number;
  readonly shadowPenumbraPx: number;
};

export type HeroSceneGeometry = {
  readonly width: number;
  readonly height: number;
  readonly foldFraction: number;
  readonly pushPx: number;
  readonly seamCenterX: number;
  readonly seamVertexY: number;
  readonly seamWidthPx: number;
  readonly leftPane: MonumentalPane;
  readonly rightPane: MonumentalPane;
  readonly phoneCenterX: number;
  readonly phoneCenterY: number;
  readonly copyKeepOut: RectBounds;
  readonly dockKeepOut: RectBounds;
  readonly lightX: number;
  readonly lightY: number;
};

function clamp01(value: number): number {
  return Math.min(1, Math.max(0, value));
}

function smoothstep(edge0: number, edge1: number, x: number): number {
  const t = clamp01((x - edge0) / Math.max(1e-6, edge1 - edge0));
  return t * t * (3 - 2 * t);
}

/**
 * Shared architectural scene model in CSS pixels used identically by SSR SVG,
 * Canvas 2D compositor, WebGPU renderer, and CPU particle physics.
 *
 * Monumental V-shaped optical aperture derived from Vetro's 25.9 deg Panes mark:
 * - Left pane (Mac): solid honed mineral/obsidian satin, -25.9 deg lean.
 * - Right pane (iPhone): thick clear optical glass, +25.9 deg lean, translucent deep-sapphire cut wall.
 * - Both panes rise from the upper margins and terminate in sculpted 3D bevelled feet flanking the
 *   3D iPhone Duo's base — completely clear above the floating dock, fine print, and trust row.
 * - Unfolding the iPhone physically pushes both monumental panes smoothly outward.
 */
export function computeHeroScene({
  width,
  height,
  foldDeg = 0,
  yawDeg = -18,
  pitchDeg = 7,
  pointerX = 0.5,
  pointerY = 0.42,
}: {
  readonly width: number;
  readonly height: number;
  readonly foldDeg?: number;
  readonly yawDeg?: number;
  readonly pitchDeg?: number;
  readonly pointerX?: number;
  readonly pointerY?: number;
}): HeroSceneGeometry {
  const safeW = Math.max(320, width);
  const safeH = Math.max(640, height);
  const scale = Math.min(1.18, Math.max(0.54, safeW / 1440));
  const foldFraction = smoothstep(0, 174, foldDeg);

  // Unfolding pushes both monumental panes smoothly outward to clear the 550px unfolded device
  const pushPx = foldFraction * 148 * scale;
  const seamCenterX = safeW * 0.5;
  const phoneCenterX = seamCenterX;
  const phoneCenterY = Math.min(safeH * 0.62, Math.max(540, safeH * 0.57));
  const seamVertexY = phoneCenterY + 110 * scale;
  const seamWidthPx = (288 + foldFraction * 296) * scale;

  // Single upper-left area key light subtly modulated by pointer & device yaw/pitch
  const pOffX = pointerX - 0.5;
  const pOffY = pointerY - 0.5;
  const lightX = HERO_OPTICS.lightDirX + pOffX * 0.16 + ((yawDeg + 18) / 180) * 0.08;
  const lightY = HERO_OPTICS.lightDirY + pOffY * 0.12 + ((pitchDeg - 7) / 90) * 0.06;

  // Sculpted monumental slabs entering off the top margins and terminating cleanly beside the phone foot
  const leftHalfW = Math.round(168 * scale);
  const leftHalfH = Math.round(520 * scale);
  const rightHalfW = Math.round(180 * scale);
  const rightHalfH = Math.round(532 * scale);

  // At 1440x1357:
  // - Headline mouth (y~140): ~195px clearance on both sides
  // - Closed phone (y~770): inner cut edges cradle the phone at x~472 and x~964 (~120px seam corridor each side)
  // - Bottom bevelled feet terminate cleanly around y~850..995, strictly above dock (y~1030) & fine print (y~1095)
  const sideMargin = Math.max(92 * scale, (safeW - 1440) * 0.18 + 124 * scale);
  const leftCx = sideMargin - pushPx;
  const leftCy = Math.max(380 * scale, phoneCenterY - 325 * scale);

  const rightCx = safeW - sideMargin + 6 * scale + pushPx;
  const rightCy = Math.max(388 * scale, phoneCenterY - 318 * scale);

  // Cast shadow projection from upper-left key light onto the receiving mineral/obsidian table
  const leftElevation = 54 * scale;
  const rightElevation = 68 * scale;
  const invZ = 1 / HERO_OPTICS.lightDirZ;

  const leftPane: MonumentalPane = {
    cx: leftCx,
    cy: leftCy,
    halfW: leftHalfW,
    halfH: leftHalfH,
    leanRad: -VETRO_OPTICS.leanRad,
    cornerRadius: Math.round(22 * scale),
    bevelPx: Math.round(12 * scale),
    thicknessPx: Math.round(26 * scale),
    // Extruded cut side & lower foot thickness facing the encrypted seam
    wallShiftX: Math.round(22 * scale),
    wallShiftY: Math.round(13 * scale),
    shadowShiftX: Math.round(-leftElevation * lightX * invZ),
    shadowShiftY: Math.round(-leftElevation * lightY * invZ),
    shadowPenumbraPx: Math.round(28 * scale),
  };

  const rightPane: MonumentalPane = {
    cx: rightCx,
    cy: rightCy,
    halfW: rightHalfW,
    halfH: rightHalfH,
    leanRad: VETRO_OPTICS.leanRad,
    cornerRadius: Math.round(24 * scale),
    bevelPx: Math.round(16 * scale),
    thicknessPx: Math.round(38 * scale),
    // Tilted to expose a 34px translucent optical-sapphire cut wall & bevelled foot
    wallShiftX: Math.round(-30 * scale),
    wallShiftY: Math.round(16 * scale),
    shadowShiftX: Math.round(-rightElevation * lightX * invZ),
    shadowShiftY: Math.round(-rightElevation * lightY * invZ),
    shadowPenumbraPx: Math.round(34 * scale),
  };

  // Strict 24px content keep-out rectangles around copy/form/CTAs and the floating pill dock + fine print
  const copyHalfW = Math.min(safeW * 0.41, 386);
  const copyKeepOut: RectBounds = {
    left: seamCenterX - copyHalfW,
    top: 20,
    right: seamCenterX + copyHalfW,
    bottom: Math.min(safeH * 0.42, 478),
  };

  const dockHalfW = Math.min(safeW * 0.44, 344);
  const dockTop = Math.min(safeH - 180, phoneCenterY + 236 * scale);
  const dockKeepOut: RectBounds = {
    left: seamCenterX - dockHalfW,
    top: dockTop,
    right: seamCenterX + dockHalfW,
    bottom: Math.min(safeH - 12, dockTop + 210),
  };

  return {
    width: safeW,
    height: safeH,
    foldFraction,
    pushPx,
    seamCenterX,
    seamVertexY,
    seamWidthPx,
    leftPane,
    rightPane,
    phoneCenterX,
    phoneCenterY,
    copyKeepOut,
    dockKeepOut,
    lightX,
    lightY,
  };
}

/** Transform world CSS pixel point into a pane's local coordinates (unrotated around pane center). */
export function worldToPaneLocal(x: number, y: number, pane: MonumentalPane): Vec2 {
  const dx = x - pane.cx;
  const dy = y - pane.cy;
  const c = Math.cos(-pane.leanRad);
  const s = Math.sin(-pane.leanRad);
  return {
    x: dx * c - dy * s,
    y: dx * s + dy * c,
  };
}

/** Transform pane-local coordinates back into world CSS pixels. */
export function paneLocalToWorld(lx: number, ly: number, pane: MonumentalPane): Vec2 {
  const c = Math.cos(pane.leanRad);
  const s = Math.sin(pane.leanRad);
  return {
    x: pane.cx + lx * c - ly * s,
    y: pane.cy + lx * s + ly * c,
  };
}

/** Signed distance to a rounded rectangle in pane-local coordinates (negative = inside). */
export function sdRoundedRect(lx: number, ly: number, halfW: number, halfH: number, r: number): number {
  const qx = Math.abs(lx) - halfW + r;
  const qy = Math.abs(ly) - halfH + r;
  return Math.hypot(Math.max(qx, 0), Math.max(qy, 0)) + Math.min(Math.max(qx, qy), 0) - r;
}

/** Compute the x coordinate of a pane's inner seam cut edge at a given world y. */
export function paneSeamEdgeX(pane: MonumentalPane, worldY: number, isRight: boolean): number {
  const c = Math.cos(pane.leanRad);
  const s = Math.sin(pane.leanRad);
  const edgeLocalX = isRight ? -pane.halfW : pane.halfW;
  const ly = (worldY - pane.cy - edgeLocalX * s) / Math.max(0.2, c);
  return pane.cx + edgeLocalX * c - ly * s;
}

/**
 * Physical two-interface Snell refraction shift for any point seen through the clear right glass pane.
 * Shifts interior content laterally (~31px at desktop scale) plus extra bevel bend near the 16px cut edges.
 */
export function refractBehindRightPane(
  x: number,
  y: number,
  pane: MonumentalPane,
): { readonly inside: boolean; readonly rx: number; readonly ry: number; readonly bevelFactor: number } {
  const local = worldToPaneLocal(x, y, pane);
  const d = sdRoundedRect(local.x, local.y, pane.halfW, pane.halfH, pane.cornerRadius);
  if (d > 0) {
    return { inside: false, rx: x, ry: y, bevelFactor: 0 };
  }
  const scale = pane.thicknessPx / 38;
  const baseShift = HERO_OPTICS.refractionShiftPx * scale;
  const bevelT = 1 - clamp01(-d / Math.max(1, pane.bevelPx));
  const bevelSign = local.x < 0 ? -1 : 1;
  const extraShift = bevelT * bevelT * 12 * scale * bevelSign;
  const shiftedLocalX = local.x + baseShift + extraShift;
  const shiftedLocalY = local.y + baseShift * 0.22;
  const world = paneLocalToWorld(shiftedLocalX, shiftedLocalY, pane);
  return {
    inside: true,
    rx: world.x,
    ry: world.y,
    bevelFactor: bevelT,
  };
}

/** Check whether a world point sits inside the copy or dock keep-out zones (with 24px buffer). */
export function keepOutMask(x: number, y: number, scene: HeroSceneGeometry): number {
  const pad = 24;
  const distToRect = (r: RectBounds): number => {
    const dx = Math.max(r.left - x, 0, x - r.right);
    const dy = Math.max(r.top - y, 0, y - r.bottom);
    return Math.hypot(dx, dy);
  };
  const d = Math.min(distToRect(scene.copyKeepOut), distToRect(scene.dockKeepOut));
  return smoothstep(0, pad, d);
}

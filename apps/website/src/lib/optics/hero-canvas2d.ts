import { HERO_OPTICS } from "@/lib/optics/constants";
import { GRAIN_KIND_SIGNAL, type GrainField } from "@/lib/optics/hero-particles";
import {
  keepOutMask,
  paneLocalToWorld,
  refractBehindRightPane,
  sdRoundedRect,
  worldToPaneLocal,
  type HeroSceneGeometry,
  type MonumentalPane,
} from "@/lib/optics/hero-scene";

export type HeroCanvas2DCompositor = {
  render(params: {
    readonly ctx: CanvasRenderingContext2D;
    readonly scene: HeroSceneGeometry;
    readonly field: GrainField;
    readonly dark: boolean;
    readonly showParticles: boolean;
    readonly settleProgress: number;
  }): void;
  dispose(): void;
};

function mulberry32(seed: number): () => number {
  let a = seed >>> 0;
  return () => {
    a = (a + 0x6d2b79f5) >>> 0;
    let t = Math.imul(a ^ (a >>> 15), 1 | a);
    t = (t + Math.imul(t ^ (t >>> 7), 61 | t)) ^ t;
    return ((t ^ (t >>> 14)) >>> 0) / 4294967296;
  };
}

function clamp01(v: number): number {
  return Math.min(1, Math.max(0, v));
}

function smoothstep(edge0: number, edge1: number, x: number): number {
  const t = clamp01((x - edge0) / Math.max(1e-6, edge1 - edge0));
  return t * t * (3 - 2 * t);
}

function makeOffscreen(w: number, h: number): HTMLCanvasElement | null {
  if (typeof document === "undefined") {
    return null;
  }
  const el = document.createElement("canvas");
  el.width = w;
  el.height = h;
  return el;
}

/**
 * Pre-bake stationary fine photographic mineral paper / matte anodized grain tile.
 * Strictly fine 1px pixel-level micro-grain (ZERO blotchy circular blobs or repeating spots!)
 * so the background feels like honed cotton mineral paper / anodized obsidian and gives clean
 * visual grip when refracted +31px behind the thick right glass pane.
 */
function buildMineralTile(dark: boolean): HTMLCanvasElement | null {
  const size = 192;
  const tile = makeOffscreen(size, size);
  const ctx = tile?.getContext("2d");
  if (!tile || !ctx) {
    return null;
  }

  const rand = mulberry32(dark ? 918273 : 372819);
  const img = ctx.createImageData(size, size);
  const data = img.data;
  for (let y = 0; y < size; y += 1) {
    // Subtle ultra-fine horizontal paper/anodized fiber bias
    const rowTone = (rand() - 0.5) * (dark ? 3.5 : 4.5);
    for (let x = 0; x < size; x += 1) {
      const idx = (y * size + x) * 4;
      const n = (rand() - 0.5) * 2;
      if (dark) {
        const bright = n > 0;
        data[idx] = bright ? 210 : 0;
        data[idx + 1] = bright ? 224 : 0;
        data[idx + 2] = bright ? 248 : 0;
        data[idx + 3] = Math.round(Math.min(14, Math.abs(n) * 9.5 + Math.abs(rowTone) * 0.7));
      } else {
        const warm = n > 0;
        data[idx] = warm ? 255 : 48;
        data[idx + 1] = warm ? 254 : 46;
        data[idx + 2] = warm ? 248 : 42;
        data[idx + 3] = Math.round(Math.min(18, Math.abs(n) * 12 + Math.abs(rowTone) * 0.9));
      }
    }
  }
  ctx.putImageData(img, 0, 0);
  return tile;
}

function drawRoundedRectPath(ctx: CanvasRenderingContext2D, p: MonumentalPane): void {
  ctx.beginPath();
  ctx.roundRect(-p.halfW, -p.halfH, p.halfW * 2, p.halfH * 2, p.cornerRadius);
}

/**
 * Dark-mode projector light blade illumination factor at world point (x, y).
 * Cuts diagonally down-left out of the thick sapphire glass seam across the obsidian floor under the phone,
 * illuminating fine suspended silver-ice dust motes strictly inside the beam.
 */
function darkBeamIllumination(x: number, y: number, scene: HeroSceneGeometry): number {
  const { rightPane, seamCenterX, phoneCenterY } = scene;
  const originX = rightPane.cx - rightPane.halfW * 0.75;
  const originY = phoneCenterY - 110;
  const bx = -0.66;
  const by = 0.75;
  const dx = x - originX;
  const dy = y - originY;
  const along = dx * bx + dy * by;
  const perp = Math.abs(dx * -by + dy * bx);
  const beamWidth = 94 + Math.max(0, along) * 0.28;
  const inCone =
    (1 - smoothstep(beamWidth * 0.3, beamWidth * 1.45, perp)) *
    smoothstep(-180, 60, along) *
    (1 - smoothstep(420, 860, along));
  const seamNear = 1 - smoothstep(60, 340, Math.abs(x - seamCenterX));
  const heightGate = 1 - smoothstep(phoneCenterY + 250, phoneCenterY + 380, y);
  return clamp01((inCone * 0.96 + seamNear * 0.28) * heightGate);
}

function traceRoundedRectWorld(ctx: CanvasRenderingContext2D, pane: MonumentalPane, offsetX = 0, offsetY = 0): void {
  const cx = pane.cx + offsetX;
  const cy = pane.cy + offsetY;
  const hw = pane.halfW;
  const hh = pane.halfH;
  const r = Math.min(pane.cornerRadius, hw, hh);
  const c = Math.cos(pane.leanRad);
  const s = Math.sin(pane.leanRad);
  const pt = (lx: number, ly: number): [number, number] => [cx + lx * c - ly * s, cy + lx * s + ly * c];

  // Trace rounded rectangle directly in world space using quadratic corner curves
  const [p0x, p0y] = pt(-hw + r, -hh);
  ctx.moveTo(p0x, p0y);
  const [p1x, p1y] = pt(hw - r, -hh);
  ctx.lineTo(p1x, p1y);
  const [c1x, c1y] = pt(hw, -hh);
  const [p2x, p2y] = pt(hw, -hh + r);
  ctx.quadraticCurveTo(c1x, c1y, p2x, p2y);
  const [p3x, p3y] = pt(hw, hh - r);
  ctx.lineTo(p3x, p3y);
  const [c2x, c2y] = pt(hw, hh);
  const [p4x, p4y] = pt(hw - r, hh);
  ctx.quadraticCurveTo(c2x, c2y, p4x, p4y);
  const [p5x, p5y] = pt(-hw + r, hh);
  ctx.lineTo(p5x, p5y);
  const [c3x, c3y] = pt(-hw, hh);
  const [p6x, p6y] = pt(-hw, hh - r);
  ctx.quadraticCurveTo(c3x, c3y, p6x, p6y);
  const [p7x, p7y] = pt(-hw, -hh + r);
  ctx.lineTo(p7x, p7y);
  const [c4x, c4y] = pt(-hw, -hh);
  ctx.quadraticCurveTo(c4x, c4y, p0x, p0y);
  ctx.closePath();
}

/**
 * Draw crisp non-overlapping 3D extruded glass/stone side + bottom wall strictly OUTSIDE the front face.
 * Using an even-odd clip around the front face eliminates double-compositing on translucent glass walls
 * and keeps the crystal front face purely clear (<= 5% tint).
 */
function fillExtrudedVolume(
  ctx: CanvasRenderingContext2D,
  scene: HeroSceneGeometry,
  pane: MonumentalPane,
  isRight: boolean,
  fillStyle: string | CanvasGradient,
): { readonly topFront: { x: number; y: number }; readonly botFront: { x: number; y: number } } {
  const edgeX = isRight ? -pane.halfW : pane.halfW;
  const outerX = isRight ? pane.halfW : -pane.halfW;
  const topY = -pane.halfH + pane.cornerRadius * 0.45;
  const botY = pane.halfH - pane.cornerRadius * 0.45;

  const topFront = paneLocalToWorld(edgeX, topY, pane);
  const botFront = paneLocalToWorld(edgeX, botY, pane);
  const outerBotFront = paneLocalToWorld(outerX, botY, pane);

  const topBack = { x: topFront.x + pane.wallShiftX, y: topFront.y + pane.wallShiftY };
  const botBack = { x: botFront.x + pane.wallShiftX, y: botFront.y + pane.wallShiftY };
  const outerBotBack = { x: outerBotFront.x + pane.wallShiftX, y: outerBotFront.y + pane.wallShiftY };

  ctx.save();
  // Clip strictly outside the front rounded rect using even-odd fill rule so the extruded wall never tints the front face
  ctx.beginPath();
  ctx.rect(-200, -200, scene.width + 400, scene.height + 400);
  traceRoundedRectWorld(ctx, pane, 0, 0);
  ctx.clip("evenodd");

  // Paint the extruded volume in ONE single unified fill (rear contour + side/bottom silhouette) with zero internal overlap
  ctx.fillStyle = fillStyle;
  ctx.beginPath();
  traceRoundedRectWorld(ctx, pane, pane.wallShiftX, pane.wallShiftY);
  ctx.fill();

  // Fill only the thin triangular corner bridges outside BOTH front and rear rounded rects
  ctx.beginPath();
  ctx.rect(-200, -200, scene.width + 400, scene.height + 400);
  traceRoundedRectWorld(ctx, pane, pane.wallShiftX, pane.wallShiftY);
  ctx.clip("evenodd");

  ctx.beginPath();
  ctx.moveTo(topFront.x, topFront.y);
  ctx.lineTo(topBack.x, topBack.y);
  ctx.lineTo(botBack.x, botBack.y);
  ctx.lineTo(outerBotBack.x, outerBotBack.y);
  ctx.lineTo(outerBotFront.x, outerBotFront.y);
  ctx.lineTo(botFront.x, botFront.y);
  ctx.closePath();
  ctx.fill();

  ctx.restore();
  return { topFront, botFront };
}

export function createHeroCanvas2DCompositor(): HeroCanvas2DCompositor {
  let cachedTheme: boolean | null = null;
  let mineralTile: HTMLCanvasElement | null = null;
  let mineralPattern: CanvasPattern | null = null;

  const ensureResources = (ctx: CanvasRenderingContext2D, dark: boolean) => {
    if (cachedTheme === dark && mineralTile) {
      return;
    }
    cachedTheme = dark;
    mineralTile = buildMineralTile(dark);
    mineralPattern =
      mineralTile && typeof ctx.createPattern === "function"
        ? ctx.createPattern(mineralTile, "repeat")
        : null;
  };

  const drawReceivingSurface = (
    ctx: CanvasRenderingContext2D,
    scene: HeroSceneGeometry,
    dark: boolean,
  ) => {
    const { width, height, leftPane, rightPane } = scene;

    // 1. Broad architectural studio key light across the gallery paper / matte obsidian table
    const tableLight = ctx.createRadialGradient(
      width * 0.24,
      height * 0.14,
      20,
      width * 0.48,
      height * 0.44,
      Math.max(width, height) * 0.9,
    );
    if (dark) {
      tableLight.addColorStop(0, "rgba(38, 48, 72, 0.24)");
      tableLight.addColorStop(0.42, "rgba(14, 18, 26, 0.08)");
      tableLight.addColorStop(1, "rgba(6, 7, 9, 0)");
    } else {
      tableLight.addColorStop(0, "rgba(255, 255, 252, 0.72)");
      tableLight.addColorStop(0.55, "rgba(244, 243, 239, 0)");
      tableLight.addColorStop(1, "rgba(218, 214, 204, 0.24)");
    }
    ctx.fillStyle = tableLight;
    ctx.fillRect(0, 0, width, height);

    // 2. Stationary fine 1px mineral roughness (zero circular blobs)
    if (mineralPattern) {
      ctx.save();
      ctx.fillStyle = mineralPattern;
      ctx.fillRect(0, 0, width, height);
      ctx.restore();
    }

    // 3. Monumental Left Mac Pane: directional cast shadow + tight contact occlusion at the foot
    ctx.save();
    ctx.translate(leftPane.cx + leftPane.shadowShiftX, leftPane.cy + leftPane.shadowShiftY);
    ctx.rotate(leftPane.leanRad);
    ctx.shadowColor = dark ? "rgba(0, 0, 0, 0.72)" : "rgba(24, 22, 18, 0.145)";
    ctx.shadowBlur = leftPane.shadowPenumbraPx * 1.45;
    ctx.fillStyle = dark ? "rgba(0, 0, 0, 0.48)" : "rgba(32, 30, 26, 0.082)";
    drawRoundedRectPath(ctx, leftPane);
    ctx.fill();
    ctx.restore();

    ctx.save();
    ctx.translate(leftPane.cx + leftPane.wallShiftX * 0.52, leftPane.cy + leftPane.wallShiftY * 0.52);
    ctx.rotate(leftPane.leanRad);
    ctx.shadowColor = dark ? "rgba(0, 0, 0, 0.76)" : "rgba(20, 18, 15, 0.18)";
    ctx.shadowBlur = 14;
    ctx.fillStyle = dark ? "rgba(0, 0, 0, 0.54)" : "rgba(24, 22, 18, 0.11)";
    drawRoundedRectPath(ctx, leftPane);
    ctx.fill();
    ctx.restore();

    // 4. Monumental Right Glass Pane: glass shadow rim WITH BRIGHT TRANSMITTED CAUSTIC CORE
    const rShX = rightPane.cx + rightPane.shadowShiftX;
    const rShY = rightPane.cy + rightPane.shadowShiftY;
    ctx.save();
    ctx.translate(rShX, rShY);
    ctx.rotate(rightPane.leanRad);
    ctx.shadowColor = dark ? "rgba(0, 0, 0, 0.46)" : "rgba(26, 32, 42, 0.115)";
    ctx.shadowBlur = rightPane.shadowPenumbraPx * 1.25;
    ctx.strokeStyle = dark ? "rgba(0, 0, 0, 0.36)" : "rgba(34, 40, 52, 0.12)";
    ctx.lineWidth = Math.max(12, rightPane.bevelPx * 1.2);
    drawRoundedRectPath(ctx, rightPane);
    ctx.stroke();

    // Bright transmitted caustic interior inside the glass shadow
    const coreGrad = ctx.createLinearGradient(-rightPane.halfW, 0, rightPane.halfW, 0);
    if (dark) {
      coreGrad.addColorStop(0, "rgba(191, 228, 255, 0.13)");
      coreGrad.addColorStop(0.24, "rgba(47, 111, 228, 0.07)");
      coreGrad.addColorStop(1, "rgba(47, 111, 228, 0)");
    } else {
      coreGrad.addColorStop(0, "rgba(191, 228, 255, 0.38)");
      coreGrad.addColorStop(0.16, "rgba(255, 255, 255, 0.52)");
      coreGrad.addColorStop(0.62, "rgba(255, 255, 255, 0.20)");
      coreGrad.addColorStop(1, "rgba(232, 240, 252, 0.04)");
    }
    ctx.shadowColor = "transparent";
    ctx.fillStyle = coreGrad;
    drawRoundedRectPath(ctx, rightPane);
    ctx.fill();

    // Focused caustic ribbon projected off the illuminated seam cut & chamfered bottom foot
    const causticRibbon = ctx.createLinearGradient(-rightPane.halfW - 14, 0, -rightPane.halfW + 34, 0);
    causticRibbon.addColorStop(0, "rgba(47, 111, 228, 0)");
    causticRibbon.addColorStop(0.36, dark ? "rgba(191, 228, 255, 0.28)" : "rgba(47, 111, 228, 0.14)");
    causticRibbon.addColorStop(0.68, dark ? "rgba(138, 174, 255, 0.16)" : "rgba(191, 228, 255, 0.34)");
    causticRibbon.addColorStop(1, "rgba(191, 228, 255, 0)");
    ctx.fillStyle = causticRibbon;
    ctx.fillRect(-rightPane.halfW - 14, -rightPane.halfH + 18, 48, rightPane.halfH * 2 - 36);

    // Subtle caustic light pool cast off the bottom bevelled glass foot onto the table
    const footCaustic = ctx.createRadialGradient(
      -rightPane.halfW * 0.2,
      rightPane.halfH + 8,
      6,
      -rightPane.halfW * 0.1,
      rightPane.halfH + 18,
      rightPane.halfW * 1.1,
    );
    footCaustic.addColorStop(0, dark ? "rgba(191, 228, 255, 0.18)" : "rgba(255, 255, 255, 0.55)");
    footCaustic.addColorStop(0.45, dark ? "rgba(47, 111, 228, 0.09)" : "rgba(191, 228, 255, 0.22)");
    footCaustic.addColorStop(1, "rgba(191, 228, 255, 0)");
    ctx.fillStyle = footCaustic;
    ctx.fillRect(-rightPane.halfW - 40, rightPane.halfH - 50, rightPane.halfW * 2 + 80, 140);
    ctx.restore();

    // 5. Dark mode: crisp projector light blade cutting from the glass seam across the obsidian floor
    if (dark) {
      ctx.save();
      const beamX = rightPane.cx - rightPane.halfW * 0.72;
      const beamY = scene.phoneCenterY - 110;
      const blade = ctx.createLinearGradient(beamX, beamY, beamX - 480, beamY + 520);
      blade.addColorStop(0, "rgba(191, 228, 255, 0.14)");
      blade.addColorStop(0.38, "rgba(47, 111, 228, 0.075)");
      blade.addColorStop(0.75, "rgba(47, 111, 228, 0.025)");
      blade.addColorStop(1, "rgba(8, 9, 11, 0)");
      ctx.fillStyle = blade;
      ctx.beginPath();
      ctx.moveTo(beamX + 24, beamY - 210);
      ctx.lineTo(beamX - 28, beamY + 180);
      ctx.lineTo(beamX - 520, beamY + 540);
      ctx.lineTo(beamX - 310, beamY + 170);
      ctx.closePath();
      ctx.fill();
      ctx.restore();
    }
  };

  /**
   * Draw ~1,800 crisp architectural micro-grains (0.85-2.1px, zero cartoon glowing balls):
   * - `openSeam`: sculpted seam current + 32 ADR 0020 signal glints crossing Mac -> iPhone
   * - `behindGlass`: particles sitting physically behind the thick right glass slab, drawn
   *   shifted +31px via exact Snell refraction with +-1.7px R/B chromatic bevel dispersion.
   */
  const drawParticles = (
    ctx: CanvasRenderingContext2D,
    scene: HeroSceneGeometry,
    field: GrainField,
    dark: boolean,
    layer: "openSeam" | "behindGlass",
  ) => {
    const { leftPane, rightPane } = scene;
    const isBehindGlassPass = layer === "behindGlass";

    for (let i = 0; i < field.count; i += 1) {
      const wx = field.x[i] ?? 0;
      const wy = field.y[i] ?? 0;

      // Solid Mac pane is 100% opaque — never draw particles on top of it
      const lLocal = worldToPaneLocal(wx, wy, leftPane);
      if (sdRoundedRect(lLocal.x, lLocal.y, leftPane.halfW, leftPane.halfH, leftPane.cornerRadius) <= 0) {
        continue;
      }

      const refr = refractBehindRightPane(wx, wy, rightPane);
      if (isBehindGlassPass && !refr.inside) {
        continue;
      }
      if (!isBehindGlassPass && refr.inside) {
        continue;
      }

      const drawX = isBehindGlassPass ? refr.rx : wx;
      const drawY = isBehindGlassPass ? refr.ry : wy;

      const clear = keepOutMask(drawX, drawY, scene);
      if (clear <= 0.02) {
        continue;
      }

      const dia = field.diameter[i] ?? 1.05;
      const depth = field.depth[i] ?? 0.65;
      const isSignal = (field.kind[i] ?? 0) === GRAIN_KIND_SIGNAL;
      const copper = field.copperEnergy[i] ?? 0;
      const vx = field.vx[i] ?? 0;
      const vy = field.vy[i] ?? 0;
      const speed = Math.hypot(vx, vy);

      let alpha: number;
      if (dark) {
        const beam = isBehindGlassPass
          ? 0.64 + refr.bevelFactor * 0.36
          : darkBeamIllumination(drawX, drawY, scene);
        if (beam <= 0.03 && !isSignal) {
          continue;
        }
        alpha = (0.32 + depth * 0.56) * Math.max(beam, isSignal ? 0.62 : 0) * clear;
      } else {
        alpha = (0.28 + depth * 0.50) * clear * (isBehindGlassPass ? 0.88 : 0.94);
        if (isSignal) {
          alpha = Math.min(0.92, alpha * 1.25);
        }
      }

      if (alpha <= 0.02) {
        continue;
      }

      const radius = Math.max(0.5, dia * 0.5);

      // Authentic R/B chromatic bevel dispersion matching n_R=1.45 < n_G=1.47 < n_B=1.49 (red -split, blue +split)
      if (isBehindGlassPass && refr.bevelFactor > 0.2 && dia >= 1.0) {
        const split = HERO_OPTICS.chromaticSplitPx * 1.15 * refr.bevelFactor;
        ctx.fillStyle = `rgba(218, 122, 46, ${(alpha * 0.48).toFixed(3)})`;
        ctx.fillRect(drawX - split - radius, drawY - radius, dia, dia);
        ctx.fillStyle = `rgba(47, 111, 228, ${(alpha * 0.62).toFixed(3)})`;
        ctx.fillRect(drawX + split - radius, drawY - radius, dia, dia);
      }

      if (copper > 0.04 && isSignal) {
        ctx.fillStyle = dark
          ? `rgba(255, 169, 94, ${Math.min(0.96, alpha * 1.25).toFixed(3)})`
          : `rgba(185, 80, 15, ${Math.min(0.92, alpha * 1.15).toFixed(3)})`;
      } else if (isSignal) {
        ctx.fillStyle = dark
          ? `rgba(191, 228, 255, ${Math.min(0.95, alpha * 1.18).toFixed(3)})`
          : `rgba(38, 96, 214, ${Math.min(0.86, alpha * 1.1).toFixed(3)})`;
      } else if (isBehindGlassPass && !dark && (i & 5) === 0) {
        // Crisp specular white/ice internal reflection glints inside the clear optical slab
        ctx.fillStyle = `rgba(255, 255, 255, ${Math.min(0.88, alpha * 1.25).toFixed(3)})`;
      } else if (isBehindGlassPass) {
        ctx.fillStyle = dark
          ? `rgba(176, 214, 255, ${alpha.toFixed(3)})`
          : `rgba(34, 62, 118, ${(alpha * 0.85).toFixed(3)})`;
      } else if (dark) {
        ctx.fillStyle = `rgba(212, 230, 255, ${alpha.toFixed(3)})`;
      } else {
        // Tactile graphite & optical-slate micro-grains on clean mineral paper
        ctx.fillStyle = (i & 7) === 0
          ? `rgba(47, 111, 228, ${(alpha * 0.68).toFixed(3)})`
          : `rgba(34, 38, 46, ${(alpha * 0.92).toFixed(3)})`;
      }

      // 32 ADR 0020 signal grains elongate slightly along velocity while crossing the seam
      if (isSignal && (speed > 18 || !isBehindGlassPass)) {
        const stretch = Math.min(4.2, 2.0 + speed * 0.015);
        const angle = speed > 18 ? Math.atan2(vy, vx) : 0;
        ctx.save();
        ctx.translate(drawX, drawY);
        if (angle !== 0) {
          ctx.rotate(angle);
        }
        ctx.fillRect(-stretch * 0.5, -radius * 0.72, stretch, Math.max(1.2, dia * 0.72));
        ctx.restore();
      } else if (dia <= 1.35) {
        ctx.fillRect(drawX - radius, drawY - radius, dia, dia);
      } else {
        ctx.beginPath();
        ctx.arc(drawX, drawY, radius, 0, Math.PI * 2);
        ctx.fill();
      }
    }
  };

  const drawLeftMacPane = (
    ctx: CanvasRenderingContext2D,
    scene: HeroSceneGeometry,
    dark: boolean,
    settleProgress: number,
  ) => {
    const { leftPane, lightX, lightY } = scene;

    // 1. Complete 3D extruded solid honed cut wall + bottom foot thickness
    const wallStart = paneLocalToWorld(leftPane.halfW, -leftPane.halfH, leftPane);
    const wallEnd = paneLocalToWorld(leftPane.halfW, leftPane.halfH, leftPane);
    const wallGrad = ctx.createLinearGradient(wallStart.x, wallStart.y, wallEnd.x, wallEnd.y);
    if (dark) {
      wallGrad.addColorStop(0, "#1D2230");
      wallGrad.addColorStop(0.55, "#12151E");
      wallGrad.addColorStop(1, "#090B10");
    } else {
      wallGrad.addColorStop(0, "#DDD9CE");
      wallGrad.addColorStop(0.55, "#CCC7BA");
      wallGrad.addColorStop(1, "#BAB4A6");
    }
    fillExtrudedVolume(ctx, scene, leftPane, false, wallGrad);

    // 2. Solid honed mineral/obsidian satin front face (opaque — reflects key light, never refracts)
    ctx.save();
    ctx.translate(leftPane.cx, leftPane.cy);
    ctx.rotate(leftPane.leanRad);

    drawRoundedRectPath(ctx, leftPane);
    const faceGrad = ctx.createLinearGradient(
      -leftPane.halfW + lightX * 90,
      -leftPane.halfH + lightY * 120,
      leftPane.halfW,
      leftPane.halfH,
    );
    if (dark) {
      faceGrad.addColorStop(0, "#262C3A");
      faceGrad.addColorStop(0.34, "#1A1E28");
      faceGrad.addColorStop(0.72, "#12151D");
      faceGrad.addColorStop(1, "#0D0F15");
    } else {
      faceGrad.addColorStop(0, "#FAF8F4");
      faceGrad.addColorStop(0.45, "#ECEAE2");
      faceGrad.addColorStop(1, "#DFDBD0");
    }
    ctx.fillStyle = faceGrad;
    ctx.fill();

    ctx.save();
    ctx.clip();

    if (mineralPattern) {
      ctx.globalAlpha = dark ? 0.5 : 0.72;
      ctx.fillStyle = mineralPattern;
      ctx.fillRect(-leftPane.halfW, -leftPane.halfH, leftPane.halfW * 2, leftPane.halfH * 2);
      ctx.globalAlpha = 1;
    }

    // Broad upper-left studio softbox satin reflection
    const sheenY = -leftPane.halfH * 0.34 + (1 - settleProgress) * 140 + lightY * 110;
    const sheen = ctx.createLinearGradient(
      -leftPane.halfW,
      sheenY - leftPane.halfH * 0.52,
      leftPane.halfW,
      sheenY + leftPane.halfH * 0.52,
    );
    sheen.addColorStop(0, "rgba(255, 255, 255, 0)");
    sheen.addColorStop(0.48, dark ? "rgba(218, 232, 255, 0.095)" : "rgba(255, 255, 255, 0.56)");
    sheen.addColorStop(1, "rgba(255, 255, 255, 0)");
    ctx.fillStyle = sheen;
    ctx.fillRect(-leftPane.halfW, -leftPane.halfH, leftPane.halfW * 2, leftPane.halfH * 2);

    // Subtle machined chamfer highlight along the right seam edge & bottom foot
    const chamfer = ctx.createLinearGradient(leftPane.halfW - leftPane.bevelPx, 0, leftPane.halfW, 0);
    chamfer.addColorStop(0, "rgba(255, 255, 255, 0)");
    chamfer.addColorStop(1, dark ? "rgba(220, 232, 255, 0.16)" : "rgba(255, 255, 255, 0.68)");
    ctx.fillStyle = chamfer;
    ctx.fillRect(leftPane.halfW - leftPane.bevelPx, -leftPane.halfH, leftPane.bevelPx, leftPane.halfH * 2);

    const botChamfer = ctx.createLinearGradient(0, leftPane.halfH - leftPane.bevelPx, 0, leftPane.halfH);
    botChamfer.addColorStop(0, "rgba(255, 255, 255, 0)");
    botChamfer.addColorStop(1, dark ? "rgba(255, 255, 255, 0.08)" : "rgba(40, 38, 34, 0.06)");
    ctx.fillStyle = botChamfer;
    ctx.fillRect(-leftPane.halfW, leftPane.halfH - leftPane.bevelPx, leftPane.halfW * 2, leftPane.bevelPx);
    ctx.restore();

    ctx.strokeStyle = dark ? "rgba(255, 255, 255, 0.11)" : "rgba(24, 24, 28, 0.10)";
    ctx.lineWidth = 1;
    drawRoundedRectPath(ctx, leftPane);
    ctx.stroke();

    ctx.restore();
  };

  const drawRightGlassPane = (
    ctx: CanvasRenderingContext2D,
    scene: HeroSceneGeometry,
    field: GrainField,
    dark: boolean,
    showParticles: boolean,
    settleProgress: number,
  ) => {
    const { rightPane, lightX, lightY } = scene;

    // 1. Translucent optical-sapphire 3D extruded glass thickness (luminous crystal, NEVER opaque flat paint!)
    const wallTop = paneLocalToWorld(-rightPane.halfW, -rightPane.halfH, rightPane);
    const wallBot = paneLocalToWorld(-rightPane.halfW, rightPane.halfH, rightPane);
    const glassWall = ctx.createLinearGradient(
      wallTop.x,
      wallTop.y,
      wallTop.x + rightPane.wallShiftX * 1.2,
      wallBot.y * 0.25 + wallTop.y * 0.75,
    );
    if (dark) {
      glassWall.addColorStop(0, "rgba(72, 138, 255, 0.56)");
      glassWall.addColorStop(0.28, "rgba(32, 78, 178, 0.72)");
      glassWall.addColorStop(0.68, "rgba(18, 46, 118, 0.64)");
      glassWall.addColorStop(1, "rgba(148, 206, 255, 0.34)");
    } else {
      // Museum borosilicate crown glass edge: crisp sapphire total-internal-reflection fading into luminous crystal ice
      glassWall.addColorStop(0, "rgba(30, 82, 192, 0.54)");
      glassWall.addColorStop(0.26, "rgba(74, 134, 236, 0.34)");
      glassWall.addColorStop(0.58, "rgba(180, 220, 255, 0.34)");
      glassWall.addColorStop(0.86, "rgba(248, 252, 255, 0.62)");
      glassWall.addColorStop(1, "rgba(47, 111, 228, 0.36)");
    }
    const { topFront, botFront } = fillExtrudedVolume(ctx, scene, rightPane, true, glassWall);

    // Sharp outer grazing edge line on the rear contour of the thick glass slab
    ctx.save();
    ctx.strokeStyle = dark ? "rgba(191, 228, 255, 0.32)" : "rgba(38, 92, 204, 0.26)";
    ctx.lineWidth = 1;
    ctx.beginPath();
    ctx.moveTo(topFront.x + rightPane.wallShiftX, topFront.y + rightPane.wallShiftY);
    ctx.lineTo(botFront.x + rightPane.wallShiftX, botFront.y + rightPane.wallShiftY);
    ctx.stroke();
    ctx.restore();

    // 2. Clipped refractive optical glass front face
    ctx.save();
    ctx.translate(rightPane.cx, rightPane.cy);
    ctx.rotate(rightPane.leanRad);
    drawRoundedRectPath(ctx, rightPane);
    ctx.save();
    ctx.clip();

    // High-transmission crystal body (<= 6% tint; thickness reads from edges, rear refraction, and reflections)
    const glassBase = ctx.createLinearGradient(
      -rightPane.halfW + lightX * 70,
      -rightPane.halfH + lightY * 90,
      rightPane.halfW,
      rightPane.halfH,
    );
    if (dark) {
      glassBase.addColorStop(0, "rgba(191, 228, 255, 0.13)");
      glassBase.addColorStop(0.4, "rgba(22, 32, 54, 0.34)");
      glassBase.addColorStop(1, "rgba(12, 17, 28, 0.50)");
    } else {
      glassBase.addColorStop(0, "rgba(255, 255, 255, 0.34)");
      glassBase.addColorStop(0.42, "rgba(232, 242, 255, 0.08)");
      glassBase.addColorStop(1, "rgba(218, 234, 252, 0.14)");
    }
    ctx.fillStyle = glassBase;
    ctx.fillRect(-rightPane.halfW, -rightPane.halfH, rightPane.halfW * 2, rightPane.halfH * 2);

    // Real displaced mineral surface shifted +31px inside the glass
    if (mineralPattern) {
      ctx.save();
      ctx.translate(HERO_OPTICS.refractionShiftPx, HERO_OPTICS.refractionShiftPx * 0.22);
      ctx.globalAlpha = dark ? 0.6 : 0.85;
      ctx.fillStyle = mineralPattern;
      ctx.fillRect(
        -rightPane.halfW - 60,
        -rightPane.halfH - 60,
        rightPane.halfW * 2 + 120,
        rightPane.halfH * 2 + 120,
      );
      ctx.restore();
    }

    // Refracted behind-glass micro-grains (shifted +31px + bevel chromatic dispersion)
    if (showParticles) {
      ctx.save();
      ctx.rotate(-rightPane.leanRad);
      ctx.translate(-rightPane.cx, -rightPane.cy);
      drawParticles(ctx, scene, field, dark, "behindGlass");
      ctx.restore();
    }

    // Visible internal double-refraction line (displaced rear bevel seen through thick n=1.47 glass)
    const rearOffsetX = Math.max(24, rightPane.thicknessPx * 0.72);
    const rearGrad = ctx.createLinearGradient(
      -rightPane.halfW + rearOffsetX - 7,
      0,
      -rightPane.halfW + rearOffsetX + 11,
      0,
    );
    rearGrad.addColorStop(0, "rgba(47, 111, 228, 0)");
    rearGrad.addColorStop(0.42, dark ? "rgba(191, 228, 255, 0.26)" : "rgba(42, 98, 212, 0.16)");
    rearGrad.addColorStop(0.62, dark ? "rgba(255, 255, 255, 0.18)" : "rgba(255, 255, 255, 0.62)");
    rearGrad.addColorStop(1, "rgba(191, 228, 255, 0)");
    ctx.fillStyle = rearGrad;
    ctx.fillRect(-rightPane.halfW + rearOffsetX - 7, -rightPane.halfH, 18, rightPane.halfH * 2);

    // Polished 16px front seam bevel catching sharp studio specular reflection
    const bevelBand = ctx.createLinearGradient(-rightPane.halfW, 0, -rightPane.halfW + rightPane.bevelPx * 1.4, 0);
    bevelBand.addColorStop(0, dark ? "rgba(255, 255, 255, 0.42)" : "rgba(255, 255, 255, 0.92)");
    bevelBand.addColorStop(0.28, dark ? "rgba(191, 228, 255, 0.24)" : "rgba(191, 228, 255, 0.46)");
    bevelBand.addColorStop(0.68, dark ? "rgba(47, 111, 228, 0.08)" : "rgba(47, 111, 228, 0.06)");
    bevelBand.addColorStop(1, "rgba(255, 255, 255, 0)");
    ctx.fillStyle = bevelBand;
    ctx.fillRect(-rightPane.halfW, -rightPane.halfH, rightPane.bevelPx * 1.4, rightPane.halfH * 2);

    // Polished bottom foot bevel reflection (catches light where the glass terminates!)
    const footBevel = ctx.createLinearGradient(0, rightPane.halfH - rightPane.bevelPx * 1.6, 0, rightPane.halfH);
    footBevel.addColorStop(0, "rgba(255, 255, 255, 0)");
    footBevel.addColorStop(0.6, dark ? "rgba(191, 228, 255, 0.14)" : "rgba(191, 228, 255, 0.28)");
    footBevel.addColorStop(1, dark ? "rgba(255, 255, 255, 0.34)" : "rgba(255, 255, 255, 0.85)");
    ctx.fillStyle = footBevel;
    ctx.fillRect(-rightPane.halfW, rightPane.halfH - rightPane.bevelPx * 1.6, rightPane.halfW * 2, rightPane.bevelPx * 1.6);

    // Broad angled studio softbox reflection across the crystal face
    const sweepY = -rightPane.halfH * 0.26 + (1 - settleProgress) * 160 + lightY * 130;
    const refl = ctx.createLinearGradient(
      -rightPane.halfW,
      sweepY - rightPane.halfH * 0.32,
      rightPane.halfW * 0.7,
      sweepY + rightPane.halfH * 0.32,
    );
    refl.addColorStop(0, "rgba(255, 255, 255, 0)");
    refl.addColorStop(0.46, dark ? "rgba(218, 238, 255, 0.15)" : "rgba(255, 255, 255, 0.62)");
    refl.addColorStop(0.56, dark ? "rgba(191, 228, 255, 0.06)" : "rgba(255, 255, 255, 0.20)");
    refl.addColorStop(1, "rgba(255, 255, 255, 0)");
    ctx.fillStyle = refl;
    ctx.fillRect(-rightPane.halfW, -rightPane.halfH, rightPane.halfW * 2, rightPane.halfH * 2);

    ctx.restore();

    // Crisp crystal perimeter outline
    ctx.strokeStyle = dark ? "rgba(191, 228, 255, 0.28)" : "rgba(38, 88, 192, 0.20)";
    ctx.lineWidth = 1;
    drawRoundedRectPath(ctx, rightPane);
    ctx.stroke();

    // ONE SINGLE 2px prism hairline in the entire Hero — strictly on the glass pane's illuminated seam cut!
    const prism = ctx.createLinearGradient(0, -rightPane.halfH * 0.85, 0, rightPane.halfH * 0.85);
    prism.addColorStop(0, "#2F6FE4");
    prism.addColorStop(0.54, "#BFE4FF");
    prism.addColorStop(1, "#FFA95E");
    ctx.strokeStyle = prism;
    ctx.lineWidth = 2.1;
    ctx.beginPath();
    ctx.moveTo(-rightPane.halfW + 1, -rightPane.halfH + rightPane.cornerRadius);
    ctx.lineTo(-rightPane.halfW + 1, rightPane.halfH - rightPane.cornerRadius);
    ctx.stroke();

    ctx.restore();
  };

  return {
    render({ ctx, scene, field, dark, showParticles, settleProgress }) {
      ensureResources(ctx, dark);
      ctx.clearRect(0, 0, scene.width, scene.height);

      // Layer 1: Clean mineral/obsidian table + directional cast shadows + caustic pool / dark light blade
      drawReceivingSurface(ctx, scene, dark);

      // Layer 2: Sculpted encrypted-seam & peripheral micro-grains (behind panes & outside keep-out zones)
      if (showParticles) {
        drawParticles(ctx, scene, field, dark, "openSeam");
      }

      // Layer 3: Monumental solid Left Mac Pane (honed satin + 3D extruded volume & bottom foot)
      drawLeftMacPane(ctx, scene, dark, settleProgress);

      // Layer 4: Monumental thick Right Client Glass Pane (translucent sapphire volume + 31px refraction + single prism edge)
      drawRightGlassPane(ctx, scene, field, dark, showParticles, settleProgress);
    },
    dispose() {
      mineralTile = null;
      mineralPattern = null;
      cachedTheme = null;
    },
  };
}

"use client";

import { useEffect, useRef, useState } from "react";

import { canvasCoordinator, computeViewportShare } from "@/lib/canvas-coordinator";
import {
  clampedBackingSize,
  resolveOpticalTier,
  VETRO_OPTICS,
  type OpticalRenderTier,
} from "@/lib/optics/constants";
import type { VgpuSurfaceRenderer } from "@/lib/optics/vgpu-engine";
import { useReducedMotion } from "@/lib/use-reduced-motion";

const HERO_CANVAS_ID = "hero-optical-slabs";

type CrystalPrism = {
  readonly uX: number;
  readonly uY: number;
  readonly halfW: number;
  readonly halfH: number;
  readonly depth: number;
};

// 6 faceted optical crystal diamond prisms framing the open stage cavity (never overlapping outer slabs)
const OPTICAL_CRYSTALS: readonly CrystalPrism[] = [
  { uX: 0.21, uY: 0.53, halfW: 26, halfH: 52, depth: 0.9 },
  { uX: 0.29, uY: 0.75, halfW: 20, halfH: 42, depth: 0.72 },
  { uX: 0.34, uY: 0.49, halfW: 14, halfH: 28, depth: 0.52 },
  { uX: 0.66, uY: 0.5, halfW: 15, halfH: 30, depth: 0.56 },
  { uX: 0.72, uY: 0.74, halfW: 22, halfH: 46, depth: 0.78 },
  { uX: 0.79, uY: 0.54, halfW: 28, halfH: 56, depth: 0.94 },
];

type GlassBead = {
  readonly uX: number;
  readonly uY: number;
  readonly r: number;
  readonly depth: number;
  readonly copper: boolean;
};

// 32 domed optical glass lens beads matching ADR 0020's literal 32-byte protocol grains
const OPTICAL_BEADS: readonly GlassBead[] = Array.from({ length: 32 }, (_, i) => {
  const frac = (n: number) => n - Math.floor(n);
  return {
    uX: 0.13 + frac(i * 0.6180339 + 0.05) * 0.74,
    uY: 0.42 + frac(i * 0.381966 + 0.19) * 0.46,
    r: 1.9 + frac(i * 0.53) * 3.6,
    depth: 0.35 + frac(i * 0.29) * 0.65,
    copper: i % 7 === 0,
  };
});

function drawHeroSlabs2D(
  ctx: CanvasRenderingContext2D,
  width: number,
  height: number,
  timeSec: number,
  progress: number,
  sweep: number,
  pointerX: number,
  pointerY: number,
  dark: boolean,
) {
  ctx.clearRect(0, 0, width, height);

  const ease = progress * progress * (3 - 2 * progress);
  const rise = (1 - ease) * 24;
  const pOffX = pointerX - 0.5;
  const pOffY = pointerY - 0.5;
  const lean = VETRO_OPTICS.leanRad;
  const scaleW = Math.min(1.05, Math.max(0.74, width / 1440));

  // Soft studio caustic bloom behind the floating 3D iPhone Duo
  const centerX = width * 0.5;
  const centerY = height * 0.635;
  const halo = ctx.createRadialGradient(centerX, centerY, 12, centerX, centerY, width * 0.35);
  if (dark) {
    halo.addColorStop(0, "rgba(79, 143, 255, 0.16)");
    halo.addColorStop(0.5, "rgba(191, 228, 255, 0.06)");
    halo.addColorStop(1, "rgba(8, 9, 11, 0)");
  } else {
    halo.addColorStop(0, "rgba(191, 228, 255, 0.32)");
    halo.addColorStop(0.52, "rgba(47, 111, 228, 0.06)");
    halo.addColorStop(1, "rgba(244, 243, 239, 0)");
  }
  ctx.fillStyle = halo;
  ctx.fillRect(0, height * 0.36, width, height * 0.64);

  // Subtle calibrated optical reticle arcs behind the floating 3D phone
  const ringCx = centerX - pOffX * 14;
  const ringCy = centerY - pOffY * 10;
  const ringR1 = Math.min(width, height) * 0.24;
  const ringR2 = Math.min(width, height) * 0.34;
  ctx.save();
  ctx.strokeStyle = dark ? "rgba(191, 228, 255, 0.14)" : "rgba(47, 111, 228, 0.12)";
  ctx.lineWidth = 1;
  ctx.beginPath();
  ctx.arc(ringCx, ringCy, ringR1, 0, Math.PI * 2);
  ctx.stroke();
  ctx.strokeStyle = dark ? "rgba(191, 228, 255, 0.08)" : "rgba(47, 111, 228, 0.07)";
  ctx.beginPath();
  ctx.arc(ringCx, ringCy, ringR2, 0, Math.PI * 2);
  ctx.stroke();
  ctx.restore();

  // Optical 18px dot lattice across the lower optical bench zone
  const grid = 18;
  ctx.fillStyle = dark ? "rgba(184, 206, 244, 0.22)" : "rgba(62, 72, 92, 0.15)";
  for (let y = Math.floor((height * 0.37) / grid) * grid; y < height - grid * 2; y += grid) {
    const v = y / height;
    const vFade = Math.min(1, Math.max(0, (v - 0.36) / 0.14), Math.max(0, (0.96 - v) / 0.12));
    if (vFade <= 0.04) {
      continue;
    }
    for (let x = grid; x < width; x += grid) {
      const u = x / width;
      const gMask = u < 0.24 ? 1 - u / 0.24 : u > 0.76 ? (u - 0.76) / 0.24 : 0;
      const centerMask = Math.max(0, 1 - Math.abs(u - 0.5) / 0.42) * 0.45;
      const mask = Math.min(1, gMask * 0.85 + centerMask);
      if (mask <= 0.05) {
        continue;
      }
      ctx.globalAlpha = mask * vFade;
      ctx.beginPath();
      ctx.arc(x, y, 1.1, 0, Math.PI * 2);
      ctx.fill();
    }
  }
  ctx.globalAlpha = 1;

  // 6 sharp-faceted optical crystal diamond prisms cut at +-25.9 deg (split spine refraction + single prism bevel)
  for (let i = 0; i < OPTICAL_CRYSTALS.length; i += 1) {
    const item = OPTICAL_CRYSTALS[i];
    if (!item) {
      continue;
    }
    const side = item.uX < 0.5 ? -1 : 1;
    const driftX = Math.sin(timeSec * (0.45 + item.depth * 0.22) + i * 1.9) * 5 * item.depth;
    const driftY = Math.cos(timeSec * (0.55 + item.depth * 0.22) + i * 2.3) * 7 * item.depth;
    const cx = item.uX * width + driftX - pOffX * 26 * item.depth;
    const cy = item.uY * height + rise * item.depth + driftY - pOffY * 18 * item.depth;
    const hw = item.halfW * scaleW;
    const hh = item.halfH * scaleW;

    ctx.save();
    ctx.translate(cx, cy);
    ctx.rotate(side * lean);

    // Subtle spectral floor caustic around the diamond crystal
    const glow = ctx.createRadialGradient(0, 0, 2, 0, 0, hh * 1.15);
    glow.addColorStop(0, dark ? "rgba(191, 228, 255, 0.14)" : "rgba(191, 228, 255, 0.26)");
    glow.addColorStop(1, "rgba(47, 111, 228, 0)");
    ctx.fillStyle = glow;
    ctx.beginPath();
    ctx.arc(0, 0, hh * 1.15, 0, Math.PI * 2);
    ctx.fill();

    // Left illuminated crystal facet
    const leftFacet = ctx.createLinearGradient(-hw + pOffX * 18, -hh, 0, hh);
    if (dark) {
      leftFacet.addColorStop(0, "rgba(218, 236, 255, 0.34)");
      leftFacet.addColorStop(0.52, "rgba(48, 70, 112, 0.42)");
      leftFacet.addColorStop(1, "rgba(22, 30, 48, 0.56)");
    } else {
      leftFacet.addColorStop(0, "rgba(255, 255, 255, 0.88)");
      leftFacet.addColorStop(0.52, "rgba(222, 236, 254, 0.56)");
      leftFacet.addColorStop(1, "rgba(238, 242, 250, 0.42)");
    }
    ctx.beginPath();
    ctx.moveTo(0, -hh);
    ctx.lineTo(-hw, 0);
    ctx.lineTo(0, hh);
    ctx.closePath();
    ctx.fillStyle = leftFacet;
    ctx.fill();

    // Right shaded crystal facet (distinct Fresnel angle contrast)
    const rightFacet = ctx.createLinearGradient(0, -hh, hw, hh + pOffY * 18);
    if (dark) {
      rightFacet.addColorStop(0, "rgba(148, 184, 240, 0.20)");
      rightFacet.addColorStop(0.5, "rgba(26, 36, 56, 0.48)");
      rightFacet.addColorStop(1, "rgba(14, 18, 28, 0.62)");
    } else {
      rightFacet.addColorStop(0, "rgba(228, 239, 252, 0.68)");
      rightFacet.addColorStop(0.55, "rgba(194, 214, 242, 0.34)");
      rightFacet.addColorStop(1, "rgba(244, 243, 239, 0.52)");
    }
    ctx.beginPath();
    ctx.moveTo(0, -hh);
    ctx.lineTo(hw, 0);
    ctx.lineTo(0, hh);
    ctx.closePath();
    ctx.fillStyle = rightFacet;
    ctx.fill();

    // Crisp outer diamond rim + luminous central crystal ridge
    ctx.strokeStyle = dark ? "rgba(191, 228, 255, 0.28)" : "rgba(47, 111, 228, 0.22)";
    ctx.lineWidth = 1;
    ctx.beginPath();
    ctx.moveTo(0, -hh);
    ctx.lineTo(hw, 0);
    ctx.lineTo(0, hh);
    ctx.lineTo(-hw, 0);
    ctx.closePath();
    ctx.stroke();

    ctx.strokeStyle = dark ? "rgba(255, 255, 255, 0.38)" : "rgba(255, 255, 255, 0.9)";
    ctx.lineWidth = 1.1;
    ctx.beginPath();
    ctx.moveTo(0, -hh + 3);
    ctx.lineTo(0, hh - 3);
    ctx.stroke();

    // Single lit prismatic bevel on the inner seam facet edge
    const pGrad = ctx.createLinearGradient(0, -hh, 0, hh);
    pGrad.addColorStop(0, "#2F6FE4");
    pGrad.addColorStop(0.52, "#BFE4FF");
    pGrad.addColorStop(1, "#FFA95E");
    ctx.strokeStyle = pGrad;
    ctx.lineWidth = 1.9;
    ctx.beginPath();
    ctx.moveTo(0, -hh);
    ctx.lineTo(side < 0 ? hw : -hw, 0);
    ctx.lineTo(0, hh);
    ctx.stroke();

    ctx.restore();
  }

  // 12 razor-thin encrypted total-internal-reflection light streaks angled at +-25.9 deg
  for (let s = 0; s < 12; s += 1) {
    const side = s < 6 ? -1 : 1;
    const lane = (s * 0.293 + 0.14) % 1;
    const travel = (timeSec * (0.09 + ((s * 0.19) % 1) * 0.06) + s * 0.17) % 1;
    const baseX = (s < 6 ? 0.13 + lane * 0.31 : 0.56 + lane * 0.31) * width - pOffX * 16;
    const baseY = (0.43 + travel * 0.46) * height;
    const fade = Math.sin(travel * Math.PI);
    const len = 18 + ((s * 0.43) % 1) * 20;
    const dx = Math.sin(side * lean) * len * 0.5;
    const dy = Math.cos(side * lean) * len * 0.5;

    ctx.save();
    ctx.lineCap = "round";
    ctx.lineWidth = 1.8;
    const sGrad = ctx.createLinearGradient(baseX - dx, baseY - dy, baseX + dx, baseY + dy);
    const rgb = s % 2 === 0 ? "47, 111, 228" : "191, 228, 255";
    const peak = fade * (dark ? 0.86 : 0.66);
    sGrad.addColorStop(0, `rgba(${rgb}, 0)`);
    sGrad.addColorStop(0.5, `rgba(${rgb}, ${peak.toFixed(3)})`);
    sGrad.addColorStop(1, `rgba(${rgb}, 0)`);
    ctx.strokeStyle = sGrad;
    ctx.beginPath();
    ctx.moveTo(baseX - dx, baseY - dy);
    ctx.lineTo(baseX + dx, baseY + dy);
    ctx.stroke();
    ctx.restore();
  }

  // 32 domed optical glass lens beads (ADR 0020 32-byte protocol grains shimmering in depth)
  for (let b = 0; b < OPTICAL_BEADS.length; b += 1) {
    const bead = OPTICAL_BEADS[b];
    if (!bead) {
      continue;
    }
    const bx =
      bead.uX * width +
      Math.sin(timeSec * (0.55 + bead.depth * 0.3) + b * 1.7) * 6.5 * bead.depth -
      pOffX * 24 * bead.depth;
    const by =
      bead.uY * height +
      Math.cos(timeSec * (0.48 + bead.depth * 0.3) + b * 2.1) * 7.5 * bead.depth -
      pOffY * 15 * bead.depth;
    const r = bead.r * (0.8 + bead.depth * 0.3);

    // Outer optical halo
    const g = ctx.createRadialGradient(bx - r * 0.32, by - r * 0.32, r * 0.1, bx, by, r * 1.55);
    if (bead.copper) {
      g.addColorStop(0, "rgba(255, 255, 255, 0.96)");
      g.addColorStop(0.42, dark ? "rgba(255, 169, 94, 0.88)" : "rgba(202, 102, 34, 0.72)");
      g.addColorStop(1, "rgba(255, 169, 94, 0)");
    } else {
      g.addColorStop(0, "rgba(255, 255, 255, 0.98)");
      g.addColorStop(0.44, dark ? "rgba(191, 228, 255, 0.84)" : "rgba(47, 111, 228, 0.56)");
      g.addColorStop(1, "rgba(47, 111, 228, 0)");
    }
    ctx.fillStyle = g;
    ctx.beginPath();
    ctx.arc(bx, by, r * 1.55, 0, Math.PI * 2);
    ctx.fill();
  }

  // Twin flanking 25.9 deg architectural slabs (unobstructed outer flanks)
  const slabH = Math.min(Math.max(height * 0.24, 150), height * 0.27);
  const slabW = Math.min(58, Math.max(34, width * 0.042));
  const leftCx = width * 0.052;
  const rightCx = width * 0.948;
  const cy = height * 0.62 + rise;

  // LEFT SLAB: Solid satin Mac pane (reflects, never refracts)
  ctx.save();
  ctx.translate(leftCx, cy);
  ctx.rotate(-lean);
  ctx.shadowColor = dark ? "rgba(0, 0, 0, 0.45)" : "rgba(22, 23, 26, 0.12)";
  ctx.shadowBlur = 22;
  ctx.shadowOffsetX = 4;
  ctx.shadowOffsetY = 8;

  const leftGrad = ctx.createLinearGradient(-slabW + pOffX * 32, -slabH + pOffY * 36, slabW, slabH);
  if (dark) {
    leftGrad.addColorStop(0, "#242730");
    leftGrad.addColorStop(0.45, "#191b22");
    leftGrad.addColorStop(1, "#12141a");
  } else {
    leftGrad.addColorStop(0, "#fbfaf7");
    leftGrad.addColorStop(0.5, "#eae8e2");
    leftGrad.addColorStop(1, "#dfddd5");
  }
  ctx.beginPath();
  ctx.roundRect(-slabW, -slabH, slabW * 2, slabH * 2, 10);
  ctx.fillStyle = leftGrad;
  ctx.fill();
  ctx.shadowColor = "transparent";

  const sweepY = -slabH + sweep * slabH * 2;
  const sweepGrad = ctx.createLinearGradient(0, sweepY - slabH * 0.4, 0, sweepY + slabH * 0.4);
  sweepGrad.addColorStop(0, "rgba(255,255,255,0)");
  sweepGrad.addColorStop(0.5, dark ? "rgba(255,255,255,0.08)" : "rgba(255,255,255,0.45)");
  sweepGrad.addColorStop(1, "rgba(255,255,255,0)");
  ctx.fillStyle = sweepGrad;
  ctx.fill();

  const leftPrism = ctx.createLinearGradient(0, -slabH, 0, slabH);
  leftPrism.addColorStop(0, "#2F6FE4");
  leftPrism.addColorStop(0.52, "#BFE4FF");
  leftPrism.addColorStop(1, "#FFA95E");
  ctx.strokeStyle = leftPrism;
  ctx.lineWidth = 2;
  ctx.beginPath();
  ctx.moveTo(slabW - 1, -slabH + 10);
  ctx.lineTo(slabW - 1, slabH - 10);
  ctx.stroke();
  ctx.restore();

  // RIGHT SLAB: Clear refractive iPhone pane (n=1.47, laterally shifted lattice, Fresnel highlight)
  ctx.save();
  ctx.translate(rightCx, cy);
  ctx.rotate(lean);

  const caustic = ctx.createRadialGradient(-10, slabH + 8, 2, -10, slabH + 8, slabW * 1.4);
  caustic.addColorStop(0, "rgba(191, 228, 255, 0.06)");
  caustic.addColorStop(0.5, "rgba(255, 169, 94, 0.045)");
  caustic.addColorStop(1, "rgba(47, 111, 228, 0)");
  ctx.fillStyle = caustic;
  ctx.beginPath();
  ctx.ellipse(-10, slabH + 8, slabW * 1.4, 18, 0, 0, Math.PI * 2);
  ctx.fill();

  ctx.beginPath();
  ctx.roundRect(-slabW, -slabH, slabW * 2, slabH * 2, 10);
  const glassGrad = ctx.createLinearGradient(-slabW + pOffX * 44, -slabH + pOffY * 40, slabW, slabH);
  if (dark) {
    glassGrad.addColorStop(0, "rgba(204, 224, 255, 0.16)");
    glassGrad.addColorStop(0.45, "rgba(24, 30, 42, 0.52)");
    glassGrad.addColorStop(1, "rgba(18, 22, 32, 0.68)");
  } else {
    glassGrad.addColorStop(0, "rgba(255, 255, 255, 0.72)");
    glassGrad.addColorStop(0.5, "rgba(232, 238, 248, 0.44)");
    glassGrad.addColorStop(1, "rgba(244, 243, 239, 0.58)");
  }
  ctx.fillStyle = glassGrad;
  ctx.fill();

  ctx.save();
  ctx.clip();
  const shiftPx = VETRO_OPTICS.refractionShift.green * 46;
  ctx.fillStyle = dark ? "rgba(191, 228, 255, 0.42)" : "rgba(47, 111, 228, 0.24)";
  for (let ly = -slabH + 10; ly < slabH - 8; ly += 16) {
    for (let lx = -slabW + 8; lx < slabW - 8; lx += 16) {
      ctx.beginPath();
      ctx.arc(lx + shiftPx, ly, 1.45, 0, Math.PI * 2);
      ctx.fill();
    }
  }
  const rightSweep = ctx.createLinearGradient(-slabW, sweepY - slabH * 0.35, slabW, sweepY + slabH * 0.35);
  rightSweep.addColorStop(0, "rgba(255,255,255,0)");
  rightSweep.addColorStop(0.5, dark ? "rgba(191,228,255,0.22)" : "rgba(255,255,255,0.62)");
  rightSweep.addColorStop(1, "rgba(255,255,255,0)");
  ctx.fillStyle = rightSweep;
  ctx.fillRect(-slabW, -slabH, slabW * 2, slabH * 2);
  ctx.restore();

  ctx.strokeStyle = dark ? "rgba(191, 228, 255, 0.22)" : "rgba(47, 111, 228, 0.18)";
  ctx.lineWidth = 1;
  ctx.beginPath();
  ctx.roundRect(-slabW, -slabH, slabW * 2, slabH * 2, 10);
  ctx.stroke();

  const rightPrism = ctx.createLinearGradient(0, -slabH, 0, slabH);
  rightPrism.addColorStop(0, "#2F6FE4");
  rightPrism.addColorStop(0.52, "#BFE4FF");
  rightPrism.addColorStop(1, "#FFA95E");
  ctx.strokeStyle = rightPrism;
  ctx.lineWidth = 2.2;
  ctx.beginPath();
  ctx.moveTo(-slabW + 1, -slabH + 10);
  ctx.lineTo(-slabW + 1, slabH - 10);
  ctx.stroke();
  ctx.restore();
}

export function HeroOpticalSlabs() {
  const containerRef = useRef<HTMLDivElement>(null);
  const canvasRef = useRef<HTMLCanvasElement>(null);
  const reducedMotion = useReducedMotion();
  const [requestedTier, setRequestedTier] = useState<OpticalRenderTier>("static");
  const [canvasReady, setCanvasReady] = useState(false);

  const effectiveTier = resolveOpticalTier(reducedMotion, requestedTier);
  const showCanvas = effectiveTier !== "static" && canvasReady;

  const pointerTargetRef = useRef({ x: 0.5, y: 0.38 });
  const pointerSmoothRef = useRef({ x: 0.5, y: 0.38 });
  const visibleRef = useRef(true);
  const shareRef = useRef(0.35);
  const rendererRef = useRef<VgpuSurfaceRenderer | null>(null);

  useEffect(() => {
    if (reducedMotion || typeof window === "undefined") {
      return;
    }
    const media = window.matchMedia("(min-width: 768px)");
    const syncTier = () => {
      if (!media.matches) {
        setRequestedTier("static");
        setCanvasReady(false);
        return;
      }
      setRequestedTier("gpu" in navigator ? "webgpu" : "canvas2d");
    };
    const timer = window.setTimeout(syncTier, 60);
    media.addEventListener("change", syncTier);
    return () => {
      window.clearTimeout(timer);
      media.removeEventListener("change", syncTier);
    };
  }, [reducedMotion]);

  // Renderer lifetime depends strictly on effectiveTier; coordinator ownership is observed via subscription
  useEffect(() => {
    if (effectiveTier === "static") {
      canvasCoordinator.remove(HERO_CANVAS_ID);
      return;
    }
    const canvas = canvasRef.current;
    const container = containerRef.current;
    if (!canvas || !container) {
      return;
    }

    let cancelled = false;
    let rafId = 0;
    let startedAt = performance.now();
    let needsAnim = false;
    const SETTLE_MS = 2200;
    let scrollPhase = 0;
    let scrollSmooth = 0;
    let width = 1440;
    let height = 960;
    let ctx2d: CanvasRenderingContext2D | null = null;

    const isDark = () => document.documentElement.classList.contains("dark");

    const syncSize = () => {
      const rect = container.getBoundingClientRect();
      width = Math.max(1, Math.round(rect.width || 1440));
      height = Math.max(1, Math.round(rect.height || 960));
      const backing = clampedBackingSize(width, height, window.devicePixelRatio || 1);
      canvas.width = backing.width;
      canvas.height = backing.height;
      if (ctx2d) {
        ctx2d.setTransform(backing.scale, 0, 0, backing.scale, 0, 0);
      }
    };

    const paint = (now: number): boolean => {
      const elapsed = Math.max(0, now - startedAt);
      const progress = Math.min(1, elapsed / SETTLE_MS);
      const sweep = Math.min(1, elapsed / 1400);
      const sm = pointerSmoothRef.current;
      const tg = pointerTargetRef.current;
      sm.x += (tg.x - sm.x) * 0.14;
      sm.y += (tg.y - sm.y) * 0.14;
      scrollSmooth += (scrollPhase - scrollSmooth) * 0.16;

      // Combine initial 2.2s settle glide with scroll-driven optical drift (stops at 0% CPU once settled)
      const visualTime = Math.min(elapsed / 1000, SETTLE_MS / 1000) + scrollSmooth * 2.4;

      const dark = isDark();
      let rendered = false;
      if (effectiveTier === "webgpu" && rendererRef.current) {
        rendered = rendererRef.current.render({
          width: canvas.width,
          height: canvas.height,
          time: visualTime,
          progress,
          pointerX: sm.x,
          pointerY: sm.y,
          dark: dark ? 1 : 0,
          sweep,
        });
      } else if (effectiveTier === "canvas2d" && ctx2d) {
        drawHeroSlabs2D(ctx2d, width, height, visualTime, progress, sweep, sm.x, sm.y, dark);
        rendered = true;
      }

      if (rendered) {
        setCanvasReady(true);
      }

      const pointerDelta = Math.hypot(tg.x - sm.x, tg.y - sm.y);
      const scrollDelta = Math.abs(scrollPhase - scrollSmooth);
      return progress < 1 || pointerDelta > 0.0025 || scrollDelta > 0.0025;
    };

    const drawLoop = (now: number) => {
      rafId = 0;
      if (cancelled || !visibleRef.current || document.hidden) {
        canvasCoordinator.remove(HERO_CANVAS_ID);
        return;
      }
      if (canvasCoordinator.activeId() !== HERO_CANVAS_ID) {
        return;
      }
      const needsMore = paint(now);
      if (needsMore) {
        rafId = requestAnimationFrame(drawLoop);
      } else {
        needsAnim = false;
        canvasCoordinator.remove(HERO_CANVAS_ID);
      }
    };

    const scheduleIfOwned = () => {
      if (cancelled || !visibleRef.current || document.hidden || !needsAnim) {
        return;
      }
      if (canvasCoordinator.activeId() !== HERO_CANVAS_ID) {
        return;
      }
      if (rafId === 0) {
        rafId = requestAnimationFrame(drawLoop);
      }
    };

    const kick = () => {
      if (cancelled || !visibleRef.current || document.hidden) {
        return;
      }
      needsAnim = true;
      canvasCoordinator.reportVisibility(HERO_CANVAS_ID, Math.max(0.25, shareRef.current), {
        viewportShare: Math.max(0.25, shareRef.current),
      });
      scheduleIfOwned();
    };

    const unsubscribeCoordinator = canvasCoordinator.subscribe(() => {
      if (canvasCoordinator.activeId() === HERO_CANVAS_ID) {
        scheduleIfOwned();
      } else if (rafId !== 0) {
        cancelAnimationFrame(rafId);
        rafId = 0;
      }
    });

    const observer = new IntersectionObserver(
      (entries) => {
        const share = entries.reduce((max, entry) => Math.max(max, computeViewportShare(entry)), 0);
        shareRef.current = share;
        visibleRef.current = share > 0;
        if (share > 0) {
          kick();
        } else {
          if (rafId !== 0) {
            cancelAnimationFrame(rafId);
            rafId = 0;
          }
          canvasCoordinator.remove(HERO_CANVAS_ID);
        }
      },
      { threshold: [0, 0.1, 0.35, 0.7] },
    );
    observer.observe(container);

    const onPointerMove = (event: PointerEvent) => {
      const rect = container.getBoundingClientRect();
      if (rect.width <= 0 || rect.height <= 0) {
        return;
      }
      if (event.clientY < rect.top || event.clientY > rect.bottom) {
        return;
      }
      pointerTargetRef.current = {
        x: Math.min(1, Math.max(0, (event.clientX - rect.left) / rect.width)),
        y: Math.min(1, Math.max(0, (event.clientY - rect.top) / rect.height)),
      };
      kick();
    };

    const onScroll = () => {
      if (!visibleRef.current) {
        return;
      }
      scrollPhase = Math.min(1.5, Math.max(0, window.scrollY / 420));
      kick();
    };

    const onVisibilityChange = () => {
      if (document.hidden) {
        if (rafId !== 0) {
          cancelAnimationFrame(rafId);
          rafId = 0;
        }
        canvasCoordinator.remove(HERO_CANVAS_ID);
      } else if (visibleRef.current && needsAnim) {
        kick();
      }
    };

    const resizeObserver =
      typeof ResizeObserver !== "undefined"
        ? new ResizeObserver(() => {
            syncSize();
            if (visibleRef.current) {
              kick();
            }
          })
        : null;
    resizeObserver?.observe(container);

    const themeObserver = new MutationObserver(() => {
      if (visibleRef.current) {
        kick();
      }
    });
    themeObserver.observe(document.documentElement, { attributes: true, attributeFilter: ["class"] });

    window.addEventListener("pointermove", onPointerMove, { passive: true });
    window.addEventListener("scroll", onScroll, { passive: true });
    document.addEventListener("visibilitychange", onVisibilityChange);

    if (effectiveTier === "webgpu") {
      syncSize();
      void import("@/lib/optics/vgpu-engine").then(async ({ createVgpuOpticalSurface, HERO_SLABS_WGSL }) => {
        if (cancelled) {
          return;
        }
        const surface = await createVgpuOpticalSurface({
          canvas,
          wgsl: HERO_SLABS_WGSL,
          label: "vetro-hero-slabs",
          onLost: () => {
            if (!cancelled) {
              setCanvasReady(false);
              setRequestedTier("canvas2d");
            }
          },
        });
        if (cancelled) {
          surface?.dispose();
          return;
        }
        if (!surface) {
          setRequestedTier("canvas2d");
          return;
        }
        rendererRef.current = surface;
        startedAt = performance.now();
        kick();
      });
    } else if (effectiveTier === "canvas2d") {
      ctx2d = canvas.getContext("2d");
      if (ctx2d) {
        syncSize();
        startedAt = performance.now();
        kick();
      }
    }

    return () => {
      cancelled = true;
      if (rafId !== 0) {
        cancelAnimationFrame(rafId);
      }
      unsubscribeCoordinator();
      observer.disconnect();
      resizeObserver?.disconnect();
      themeObserver.disconnect();
      window.removeEventListener("pointermove", onPointerMove);
      window.removeEventListener("scroll", onScroll);
      document.removeEventListener("visibilitychange", onVisibilityChange);
      rendererRef.current?.dispose();
      rendererRef.current = null;
      canvasCoordinator.remove(HERO_CANVAS_ID);
    };
  }, [effectiveTier]);

  return (
    <div
      aria-hidden="true"
      className="pointer-events-none absolute inset-0 hidden overflow-hidden md:block"
      ref={containerRef}
    >
      {/* Permanent SSR static SVG optical slabs + faceted crystal prisms — restored when reducedMotion activates */}
      <svg
        className={`size-full transition-opacity duration-300 ${showCanvas ? "opacity-0" : "opacity-100"}`}
        preserveAspectRatio="none"
        viewBox="0 0 1440 960"
      >
        <defs>
          <linearGradient id="vetro-hero-prism" x1="0%" x2="0%" y1="0%" y2="100%">
            <stop offset="0%" stopColor="#2F6FE4" />
            <stop offset="52%" stopColor="#BFE4FF" />
            <stop offset="100%" stopColor="#FFA95E" />
          </linearGradient>
          <linearGradient id="vetro-hero-mac" x1="0%" x2="100%" y1="0%" y2="100%">
            <stop offset="0%" stopColor="currentColor" stopOpacity="0.09" />
            <stop offset="100%" stopColor="currentColor" stopOpacity="0.03" />
          </linearGradient>
          <linearGradient id="vetro-hero-glass" x1="0%" x2="100%" y1="0%" y2="100%">
            <stop offset="0%" stopColor="#BFE4FF" stopOpacity="0.22" />
            <stop offset="55%" stopColor="#2F6FE4" stopOpacity="0.06" />
            <stop offset="100%" stopColor="#FFA95E" stopOpacity="0.10" />
          </linearGradient>
        </defs>

        <circle
          cx="720"
          cy="610"
          fill="none"
          r="230"
          stroke="#2F6FE4"
          strokeOpacity="0.12"
          strokeWidth="1"
        />
        <circle
          cx="720"
          cy="610"
          fill="none"
          r="326"
          stroke="#2F6FE4"
          strokeOpacity="0.07"
          strokeWidth="1"
        />

        {OPTICAL_CRYSTALS.map((c, idx) => {
          const deg = c.uX < 0.5 ? -25.9 : 25.9;
          const edgePts =
            c.uX < 0.5
              ? `0,${-c.halfH} ${c.halfW},0 0,${c.halfH}`
              : `0,${-c.halfH} ${-c.halfW},0 0,${c.halfH}`;
          return (
            <g
              key={idx}
              transform={`translate(${Math.round(c.uX * 1440)} ${Math.round(c.uY * 960)}) rotate(${deg})`}
            >
              <polygon
                fill="url(#vetro-hero-glass)"
                points={`0,${-c.halfH} ${c.halfW},0 0,${c.halfH} ${-c.halfW},0`}
                stroke="#8AAEFF"
                strokeOpacity="0.28"
                strokeWidth="1"
              />
              <polyline fill="none" points={edgePts} stroke="url(#vetro-hero-prism)" strokeWidth="1.8" />
            </g>
          );
        })}

        {OPTICAL_BEADS.map((b, idx) => (
          <circle
            cx={Math.round(b.uX * 1440)}
            cy={Math.round(b.uY * 960)}
            fill={b.copper ? "#FFA95E" : "#BFE4FF"}
            fillOpacity={b.copper ? 0.58 : 0.65}
            key={idx}
            r={b.r}
          />
        ))}

        <g transform="translate(75 595) rotate(-25.9)">
          <rect
            fill="url(#vetro-hero-mac)"
            height="460"
            rx="10"
            stroke="currentColor"
            strokeOpacity="0.12"
            strokeWidth="1"
            width="104"
            x="-52"
            y="-230"
          />
          <line stroke="url(#vetro-hero-prism)" strokeWidth="2" x1="51" x2="51" y1="-220" y2="220" />
        </g>

        <g transform="translate(1365 595) rotate(25.9)">
          <rect
            fill="url(#vetro-hero-glass)"
            height="460"
            rx="10"
            stroke="#8AAEFF"
            strokeOpacity="0.26"
            strokeWidth="1"
            width="104"
            x="-52"
            y="-230"
          />
          <line stroke="url(#vetro-hero-prism)" strokeWidth="2.2" x1="-51" x2="-51" y1="-220" y2="220" />
        </g>
      </svg>

      {effectiveTier !== "static" ? (
        <canvas
          className={`absolute inset-0 size-full transition-opacity duration-300 ${showCanvas ? "opacity-100" : "opacity-0"}`}
          data-optical-tier={effectiveTier}
          key={effectiveTier}
          ref={canvasRef}
        />
      ) : null}
    </div>
  );
}

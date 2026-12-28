"use client";

import { useEffect, useId, useRef, useState } from "react";

import { canvasCoordinator, computeViewportShare } from "@/lib/canvas-coordinator";
import {
  clampedBackingSize,
  resolveOpticalTier,
  VETRO_MARK_PATHS,
  VETRO_OPTICS,
  type OpticalRenderTier,
} from "@/lib/optics/constants";
import type { VgpuSurfaceRenderer } from "@/lib/optics/vgpu-engine";
import { useReducedMotion } from "@/lib/use-reduced-motion";

const MARK_CANVAS_ID = "download-glass-mark";
const INV_512 = 1 / 512;

function drawGlassMark2D(
  ctx: CanvasRenderingContext2D,
  size: number,
  progress: number,
  sweep: number,
  pointerX: number,
  pointerY: number,
) {
  ctx.clearRect(0, 0, size, size);
  const scale = size / 512;
  const settle = progress * progress * (3 - 2 * progress);
  const extraSep = (1 - settle) * 28;

  ctx.save();
  ctx.scale(scale, scale);

  // Subtle obsidian dot lattice behind the V mark
  ctx.fillStyle = "rgba(138, 174, 255, 0.2)";
  for (let y = 96; y <= 440; y += 24) {
    for (let x = 56; x <= 456; x += 24) {
      const dist = Math.hypot(x - 256, y - 268);
      if (dist > 230) {
        continue;
      }
      const fade = 1 - Math.max(0, (dist - 120) / 110);
      ctx.globalAlpha = fade * 0.25;
      ctx.beginPath();
      ctx.arc(x, y, 2, 0, Math.PI * 2);
      ctx.fill();
    }
  }
  ctx.globalAlpha = 1;

  const macPath = new Path2D(VETRO_MARK_PATHS.macPane);
  const clientPath = new Path2D(VETRO_MARK_PATHS.clientPane);

  // Left (Mac) pane: solid satin mineral white
  ctx.save();
  ctx.translate(-extraSep, 0);
  const macGrad = ctx.createLinearGradient(
    70 + (pointerX - 0.5) * 90,
    130 + (pointerY - 0.5) * 90,
    312,
    410,
  );
  macGrad.addColorStop(0, "#FFFFFF");
  macGrad.addColorStop(0.55, "#ECEAE4");
  macGrad.addColorStop(1, "#D8D5CD");
  ctx.fillStyle = macGrad;
  ctx.fill(macPath);
  ctx.restore();

  // Right (iPhone/iPad) pane: clear refractive glass with shifted dot lattice + prismatic inner bevel
  ctx.save();
  ctx.translate(extraSep, 0);
  const glassGrad = ctx.createLinearGradient(
    274 + (pointerX - 0.5) * 110,
    138 + (pointerY - 0.5) * 90,
    442,
    370,
  );
  glassGrad.addColorStop(0, "rgba(218, 234, 255, 0.55)");
  glassGrad.addColorStop(0.45, "rgba(42, 54, 76, 0.58)");
  glassGrad.addColorStop(1, "rgba(28, 34, 48, 0.72)");
  ctx.fillStyle = glassGrad;
  ctx.fill(clientPath);

  ctx.save();
  ctx.clip(clientPath);
  const shift = VETRO_OPTICS.refractionShift.green * 88;
  ctx.fillStyle = "rgba(191, 228, 255, 0.56)";
  for (let y = 120; y <= 390; y += 24) {
    for (let x = 250; x <= 450; x += 24) {
      ctx.beginPath();
      ctx.arc(x + shift, y, 2.5, 0, Math.PI * 2);
      ctx.fill();
    }
  }
  const sweepY = 110 + sweep * 310;
  const sweepGrad = ctx.createLinearGradient(260, sweepY - 52, 440, sweepY + 52);
  sweepGrad.addColorStop(0, "rgba(255,255,255,0)");
  sweepGrad.addColorStop(0.5, "rgba(255,255,255,0.42)");
  sweepGrad.addColorStop(1, "rgba(255,255,255,0)");
  ctx.fillStyle = sweepGrad;
  ctx.fillRect(260, 120, 200, 260);
  ctx.restore();

  ctx.strokeStyle = "rgba(191, 228, 255, 0.42)";
  ctx.lineWidth = 2.5;
  ctx.stroke(clientPath);

  const prismGrad = ctx.createLinearGradient(325, 144, 275, 251);
  prismGrad.addColorStop(0, "#2F6FE4");
  prismGrad.addColorStop(0.52, "#BFE4FF");
  prismGrad.addColorStop(1, "#FFA95E");
  ctx.strokeStyle = prismGrad;
  ctx.lineWidth = 5;
  ctx.lineCap = "round";
  ctx.beginPath();
  ctx.moveTo(327, 145);
  ctx.lineTo(276, 249);
  ctx.lineTo(331, 362);
  ctx.stroke();

  ctx.restore();
  ctx.restore();
}

export function DownloadGlassMark() {
  const clipId = useId();
  const containerRef = useRef<HTMLDivElement>(null);
  const canvasRef = useRef<HTMLCanvasElement>(null);
  const macClipRef = useRef<SVGPathElement>(null);
  const clientClipRef = useRef<SVGPathElement>(null);
  const reducedMotion = useReducedMotion();
  const [requestedTier, setRequestedTier] = useState<OpticalRenderTier>("static");
  const [canvasReady, setCanvasReady] = useState(false);

  const effectiveTier = resolveOpticalTier(reducedMotion, requestedTier);
  const showCanvas = effectiveTier !== "static" && canvasReady;

  const pointerTargetRef = useRef({ x: 0.5, y: 0.36 });
  const pointerSmoothRef = useRef({ x: 0.5, y: 0.36 });
  const visibleRef = useRef(false);
  const shareRef = useRef(0.3);
  const hasEnteredRef = useRef(false);
  const rendererRef = useRef<VgpuSurfaceRenderer | null>(null);

  useEffect(() => {
    if (reducedMotion || typeof window === "undefined") {
      return;
    }
    const timer = window.setTimeout(() => {
      setRequestedTier("gpu" in navigator ? "webgpu" : "canvas2d");
    }, 120);
    return () => window.clearTimeout(timer);
  }, [reducedMotion]);

  // Renderer lifetime depends strictly on effectiveTier; coordinator ownership is observed via subscription
  useEffect(() => {
    if (effectiveTier === "static") {
      canvasCoordinator.remove(MARK_CANVAS_ID);
      return;
    }
    const canvas = canvasRef.current;
    const container = containerRef.current;
    if (!canvas || !container) {
      return;
    }

    let cancelled = false;
    let rafId = 0;
    let startedAt = 0;
    let needsAnim = false;
    const SETTLE_MS = 1100;
    let size = 180;
    let ctx2d: CanvasRenderingContext2D | null = null;

    const syncClipPaths = (progress: number) => {
      const settle = progress * progress * (3 - 2 * progress);
      const extraSep = (1 - settle) * 28;
      macClipRef.current?.setAttribute("transform", `scale(${INV_512} ${INV_512}) translate(${-extraSep} 0)`);
      clientClipRef.current?.setAttribute("transform", `scale(${INV_512} ${INV_512}) translate(${extraSep} 0)`);
    };

    const syncSize = () => {
      const rect = container.getBoundingClientRect();
      size = Math.max(120, Math.round(rect.width || 180));
      const backing = clampedBackingSize(size, size, window.devicePixelRatio || 1);
      canvas.width = backing.width;
      canvas.height = backing.height;
      if (ctx2d) {
        ctx2d.setTransform(backing.scale, 0, 0, backing.scale, 0, 0);
      }
    };

    const paint = (now: number): boolean => {
      if (startedAt === 0) {
        startedAt = now;
      }
      const elapsed = Math.max(0, now - startedAt);
      const progress = Math.min(1, elapsed / SETTLE_MS);
      const sweep = Math.min(1, elapsed / SETTLE_MS);
      const sm = pointerSmoothRef.current;
      const tg = pointerTargetRef.current;
      sm.x += (tg.x - sm.x) * 0.14;
      sm.y += (tg.y - sm.y) * 0.14;

      if (effectiveTier === "webgpu") {
        syncClipPaths(progress);
      }

      let rendered = false;
      if (effectiveTier === "webgpu" && rendererRef.current) {
        rendered = rendererRef.current.render({
          width: canvas.width,
          height: canvas.height,
          time: elapsed / 1000,
          progress,
          pointerX: sm.x,
          pointerY: sm.y,
          dark: 1,
          sweep,
        });
      } else if (effectiveTier === "canvas2d" && ctx2d) {
        drawGlassMark2D(ctx2d, size, progress, sweep, sm.x, sm.y);
        rendered = true;
      }

      if (rendered) {
        setCanvasReady(true);
      }

      const pointerDelta = Math.hypot(tg.x - sm.x, tg.y - sm.y);
      return progress < 1 || pointerDelta > 0.0025;
    };

    const drawLoop = (now: number) => {
      rafId = 0;
      if (cancelled || !visibleRef.current || document.hidden) {
        canvasCoordinator.remove(MARK_CANVAS_ID);
        return;
      }
      if (canvasCoordinator.activeId() !== MARK_CANVAS_ID) {
        return;
      }
      const needsMore = paint(now);
      if (needsMore) {
        rafId = requestAnimationFrame(drawLoop);
      } else {
        needsAnim = false;
        canvasCoordinator.remove(MARK_CANVAS_ID);
      }
    };

    const scheduleIfOwned = () => {
      if (cancelled || !visibleRef.current || document.hidden || !needsAnim) {
        return;
      }
      if (canvasCoordinator.activeId() !== MARK_CANVAS_ID) {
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
      canvasCoordinator.reportVisibility(MARK_CANVAS_ID, Math.max(0.3, shareRef.current), {
        viewportShare: Math.max(0.3, shareRef.current),
      });
      scheduleIfOwned();
    };

    const unsubscribeCoordinator = canvasCoordinator.subscribe(() => {
      if (canvasCoordinator.activeId() === MARK_CANVAS_ID) {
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
          if (!hasEnteredRef.current) {
            hasEnteredRef.current = true;
            startedAt = performance.now();
          }
          kick();
        } else {
          if (rafId !== 0) {
            cancelAnimationFrame(rafId);
            rafId = 0;
          }
          canvasCoordinator.remove(MARK_CANVAS_ID);
        }
      },
      { threshold: [0, 0.25, 0.6] },
    );
    observer.observe(container);

    const onPointerMove = (event: PointerEvent) => {
      const rect = container.getBoundingClientRect();
      pointerTargetRef.current = {
        x: Math.min(1, Math.max(0, (event.clientX - rect.left) / Math.max(1, rect.width))),
        y: Math.min(1, Math.max(0, (event.clientY - rect.top) / Math.max(1, rect.height))),
      };
      kick();
    };
    const onPointerLeave = () => {
      pointerTargetRef.current = { x: 0.5, y: 0.36 };
      kick();
    };
    const onVisibilityChange = () => {
      if (document.hidden) {
        if (rafId !== 0) {
          cancelAnimationFrame(rafId);
          rafId = 0;
        }
        canvasCoordinator.remove(MARK_CANVAS_ID);
      } else if (visibleRef.current && needsAnim) {
        kick();
      }
    };
    container.addEventListener("pointermove", onPointerMove, { passive: true });
    container.addEventListener("pointerleave", onPointerLeave, { passive: true });
    document.addEventListener("visibilitychange", onVisibilityChange);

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

    if (effectiveTier === "webgpu") {
      syncSize();
      void import("@/lib/optics/vgpu-engine").then(async ({ createVgpuOpticalSurface, GLASS_MARK_WGSL }) => {
        if (cancelled) {
          return;
        }
        const surface = await createVgpuOpticalSurface({
          canvas,
          wgsl: GLASS_MARK_WGSL,
          label: "vetro-download-glass-mark",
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
        if (visibleRef.current) {
          kick();
        }
      });
    } else if (effectiveTier === "canvas2d") {
      ctx2d = canvas.getContext("2d");
      if (ctx2d) {
        syncSize();
        if (visibleRef.current) {
          kick();
        }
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
      container.removeEventListener("pointermove", onPointerMove);
      container.removeEventListener("pointerleave", onPointerLeave);
      document.removeEventListener("visibilitychange", onVisibilityChange);
      rendererRef.current?.dispose();
      rendererRef.current = null;
      canvasCoordinator.remove(MARK_CANVAS_ID);
    };
  }, [effectiveTier]);

  return (
    <div
      aria-hidden="true"
      className="relative mx-auto mb-5 size-[156px] sm:size-[180px]"
      ref={containerRef}
    >
      {/* Sole silhouette mask pinned directly to docs/assets/vetro-mark.svg */}
      <svg className="pointer-events-none absolute size-0" viewBox={VETRO_MARK_PATHS.viewBox}>
        <defs>
          <clipPath clipPathUnits="objectBoundingBox" id={clipId}>
            <path
              d={VETRO_MARK_PATHS.macPane}
              ref={macClipRef}
              transform={`scale(${INV_512} ${INV_512})`}
            />
            <path
              d={VETRO_MARK_PATHS.clientPane}
              ref={clientClipRef}
              transform={`scale(${INV_512} ${INV_512})`}
            />
          </clipPath>
        </defs>
      </svg>

      {/* Permanent pinned-path SVG V mark (solid Mac left pane + 55% refractive Client right pane) */}
      <svg
        className={`size-full transition-opacity duration-300 ${showCanvas ? "opacity-0" : "opacity-100"}`}
        viewBox={VETRO_MARK_PATHS.viewBox}
      >
        <defs>
          <linearGradient id="vetro-dl-prism" x1="0%" x2="0%" y1="0%" y2="100%">
            <stop offset="0%" stopColor="#2F6FE4" />
            <stop offset="52%" stopColor="#BFE4FF" />
            <stop offset="100%" stopColor="#FFA95E" />
          </linearGradient>
          <linearGradient id="vetro-dl-glass" x1="0%" x2="100%" y1="0%" y2="100%">
            <stop offset="0%" stopColor="#FFFFFF" stopOpacity="0.58" />
            <stop offset="100%" stopColor="#8AAEFF" stopOpacity="0.28" />
          </linearGradient>
        </defs>
        <path d={VETRO_MARK_PATHS.macPane} fill="#F5F4F1" />
        <path
          d={VETRO_MARK_PATHS.clientPane}
          fill="url(#vetro-dl-glass)"
          stroke="url(#vetro-dl-prism)"
          strokeOpacity="0.85"
          strokeWidth="3.5"
        />
      </svg>

      {effectiveTier !== "static" ? (
        <canvas
          className={`absolute inset-0 size-full transition-opacity duration-300 ${showCanvas ? "opacity-100" : "opacity-0"}`}
          data-optical-tier={effectiveTier}
          key={effectiveTier}
          ref={canvasRef}
          style={effectiveTier === "webgpu" ? { clipPath: `url(#${clipId})` } : undefined}
        />
      ) : null}
    </div>
  );
}

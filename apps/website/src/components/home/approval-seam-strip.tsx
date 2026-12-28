"use client";

import { useEffect, useRef, useSyncExternalStore } from "react";

import { canvasCoordinator, computeViewportShare } from "@/lib/canvas-coordinator";
import { clampedBackingSize, VETRO_OPTICS } from "@/lib/optics/constants";
import { useReducedMotion } from "@/lib/use-reduced-motion";

export type ApprovalSeamState = "pending" | "approved" | "denied" | "lapsed";

const SEAM_CANVAS_ID = "approval-32-grain-seam";
const GRAIN_COUNT = VETRO_OPTICS.approvalGrainCount; // 32 literal bytes (ADR 0020 D1)
const COLS = 8;
const ROWS = 4;
const APPROVE_CROSS_MS = 620;
const DENY_CROSS_MS = 420;
const ARRIVE_DURATION_MS = 520;
const LAPSE_DURATION_MS = 260;

function easeOutCubic(t: number): number {
  const u = Math.min(1, Math.max(0, t));
  return 1 - (1 - u) * (1 - u) * (1 - u);
}

function drawSeamFrame(
  ctx: CanvasRenderingContext2D,
  width: number,
  height: number,
  state: ApprovalSeamState,
  readEnd: boolean,
  scrollPct: number,
  progress: number,
) {
  ctx.clearRect(0, 0, width, height);

  const padX = 16;
  const macX = padX + 32;
  const phoneX = width - padX - 36;
  const midY = height / 2;
  const seamX = width * 0.44;
  const leanOffset = Math.tan(VETRO_OPTICS.leanRad) * (height * 0.42);

  // Subtle seam guide line tilted at 25.9 deg
  ctx.save();
  ctx.strokeStyle =
    state === "approved"
      ? `rgba(255, 169, 94, ${0.28 + 0.45 * Math.sin(Math.min(1, progress) * Math.PI)})`
      : readEnd && state === "pending"
        ? "rgba(191, 228, 255, 0.34)"
        : "rgba(138, 174, 255, 0.16)";
  ctx.lineWidth = 1;
  ctx.beginPath();
  ctx.moveTo(seamX + leanOffset * 0.45, 7);
  ctx.lineTo(seamX - leanOffset * 0.45, height - 7);
  ctx.stroke();
  ctx.restore();

  // Left solid Mac optical bevel bar (glints Copper ONLY on approved)
  const macGlint =
    state === "approved" && progress > 0.72 ? Math.sin(((progress - 0.72) / 0.28) * Math.PI) : 0;
  ctx.save();
  ctx.beginPath();
  ctx.moveTo(macX - 18, 12);
  ctx.lineTo(macX + 12, 12);
  ctx.lineTo(macX + 2, height - 12);
  ctx.lineTo(macX - 28, height - 12);
  ctx.closePath();
  ctx.fillStyle = "#1E2027";
  ctx.fill();
  ctx.strokeStyle =
    macGlint > 0.02
      ? `rgba(255, 169, 94, ${0.4 + macGlint * 0.6})`
      : "rgba(244, 243, 240, 0.16)";
  ctx.lineWidth = macGlint > 0.02 ? 1.8 : 1;
  ctx.stroke();

  if (macGlint > 0.02 || (state === "approved" && progress >= 1)) {
    ctx.strokeStyle = `rgba(255, 169, 94, ${state === "approved" && progress >= 1 ? 0.85 : 0.4 + macGlint * 0.6})`;
    ctx.lineWidth = 2;
    ctx.beginPath();
    ctx.moveTo(macX + 12, 13);
    ctx.lineTo(macX + 2, height - 13);
    ctx.stroke();
  }
  ctx.restore();

  // Right clear iPhone glass bevel bar (illuminates with scroll progress, prism edge when unlocked)
  ctx.save();
  ctx.beginPath();
  ctx.moveTo(phoneX - 10, 12);
  ctx.lineTo(phoneX + 22, 12);
  ctx.lineTo(phoneX + 12, height - 12);
  ctx.lineTo(phoneX - 20, height - 12);
  ctx.closePath();
  const glassFill = ctx.createLinearGradient(phoneX - 20, 12, phoneX + 22, height - 12);
  glassFill.addColorStop(0, "rgba(191, 228, 255, 0.16)");
  glassFill.addColorStop(1, "rgba(47, 111, 228, 0.06)");
  ctx.fillStyle = glassFill;
  ctx.fill();
  ctx.strokeStyle = "rgba(138, 174, 255, 0.28)";
  ctx.lineWidth = 1;
  ctx.stroke();

  const edgeSpan = Math.max(0.18, readEnd ? 1 : scrollPct / 100);
  const edgeTopY = 13;
  const edgeBotY = 13 + (height - 26) * edgeSpan;
  const edgeBotX = phoneX - 10 - 10 * edgeSpan;
  const prismGrad = ctx.createLinearGradient(phoneX - 10, 12, phoneX - 20, height - 12);
  prismGrad.addColorStop(0, "#2F6FE4");
  prismGrad.addColorStop(0.52, "#BFE4FF");
  prismGrad.addColorStop(1, "#FFA95E");
  ctx.strokeStyle = state === "denied" || state === "lapsed" ? "rgba(163, 167, 176, 0.25)" : prismGrad;
  ctx.lineWidth = readEnd && state === "pending" ? 2.2 : 1.5;
  ctx.beginPath();
  ctx.moveTo(phoneX - 10, edgeTopY);
  ctx.lineTo(edgeBotX, edgeBotY);
  ctx.stroke();
  ctx.restore();

  // 32 countable ADR 0020 D1 grains (4 rows x 8 cols):
  // - pending: arrive Mac -> iPhone and wait hollow
  // - approved: return 32 Copper grains iPhone -> Mac
  // - denied: return 32 neutral/dimmed grains iPhone -> Mac (ADR 0020 D1 returns same 32 bytes for both answers)
  // - lapsed: 0 bytes returned; grains fade in place
  const gridLeft = Math.max(seamX + 18, phoneX - 126);
  const gridRight = phoneX - 28;
  const targetLeft = macX + 22;
  const targetRight = Math.min(seamX - 16, macX + 112);

  for (let i = 0; i < GRAIN_COUNT; i += 1) {
    const row = Math.floor(i / COLS);
    const col = i % COLS;
    const uCol = COLS > 1 ? col / (COLS - 1) : 0.5;
    const uRow = ROWS > 1 ? row / (ROWS - 1) : 0.5;

    const restX = gridLeft + uCol * Math.max(24, gridRight - gridLeft);
    const restY = 15 + uRow * (height - 30);
    const macRestX = targetLeft + uCol * Math.max(24, targetRight - targetLeft);

    const stagger = col * 0.035 + row * 0.015;
    const localT = easeOutCubic((progress - stagger) / Math.max(0.25, 1 - stagger));

    if (state === "pending") {
      const gx = macRestX + (restX - macRestX) * localT;
      if (localT < 0.99) {
        ctx.fillStyle = "rgba(138, 174, 255, 0.85)";
        ctx.beginPath();
        ctx.arc(gx, restY, 2.2, 0, Math.PI * 2);
        ctx.fill();
      } else {
        ctx.strokeStyle = readEnd ? "rgba(255, 169, 94, 0.92)" : "rgba(191, 228, 255, 0.72)";
        ctx.lineWidth = 1.25;
        ctx.beginPath();
        ctx.arc(gx, restY, 2.4, 0, Math.PI * 2);
        ctx.stroke();
      }
    } else if (state === "approved") {
      const gx = restX + (macRestX - restX) * localT;
      if (localT > 0.02 && localT < 0.96) {
        const trailLen = 12 * Math.sin(localT * Math.PI);
        const trailGrad = ctx.createLinearGradient(gx, restY, gx + trailLen, restY);
        trailGrad.addColorStop(0, "rgba(255, 169, 94, 0.95)");
        trailGrad.addColorStop(1, "rgba(255, 169, 94, 0)");
        ctx.strokeStyle = trailGrad;
        ctx.lineWidth = 2;
        ctx.beginPath();
        ctx.moveTo(gx, restY);
        ctx.lineTo(gx + trailLen, restY);
        ctx.stroke();
      }
      ctx.fillStyle = "#FFA95E";
      ctx.beginPath();
      ctx.arc(gx, restY, 2.35, 0, Math.PI * 2);
      ctx.fill();
    } else if (state === "denied") {
      // Neutral grains return the same 32-byte challenge with a Deny answer (never Copper)
      const gx = restX + (macRestX - restX) * localT;
      if (localT > 0.02 && localT < 0.96) {
        const trailLen = 8 * Math.sin(localT * Math.PI);
        ctx.strokeStyle = "rgba(163, 167, 176, 0.45)";
        ctx.lineWidth = 1.4;
        ctx.beginPath();
        ctx.moveTo(gx, restY);
        ctx.lineTo(gx + trailLen, restY);
        ctx.stroke();
      }
      ctx.fillStyle = "rgba(163, 167, 176, 0.72)";
      ctx.beginPath();
      ctx.arc(gx, restY, 2.1, 0, Math.PI * 2);
      ctx.fill();
    } else {
      // Lapsed: timeout sends no answer (0 bytes returned)
      const fade = Math.max(0.1, 1 - progress * 0.9);
      ctx.strokeStyle = `rgba(163, 167, 176, ${fade * 0.4})`;
      ctx.lineWidth = 1;
      ctx.beginPath();
      ctx.arc(restX, restY, 2, 0, Math.PI * 2);
      ctx.stroke();
    }
  }

  ctx.font = "500 10px ui-monospace, SFMono-Regular, Menlo, monospace";
  ctx.textBaseline = "middle";
  ctx.fillStyle = state === "approved" && progress >= 0.8 ? "#FFA95E" : "#A3A7B0";
  ctx.textAlign = "left";
  ctx.fillText("Mac", padX + 10, midY);
  ctx.fillStyle = "#A3A7B0";
  ctx.textAlign = "right";
  ctx.fillText("iPhone", width - padX - 4, midY);
}

export function ApprovalSeamStrip({
  state,
  readEnd,
  scrollPct,
}: {
  readonly state: ApprovalSeamState;
  readonly readEnd: boolean;
  readonly scrollPct: number;
}) {
  const canvasRef = useRef<HTMLCanvasElement>(null);
  const reducedMotion = useReducedMotion();
  const prevStateRef = useRef<ApprovalSeamState | null>(null);
  const animStartRef = useRef<number>(0);
  const hasArrivedRef = useRef(false);
  const visibleRef = useRef(false);
  const shareRef = useRef(0);

  const activeCanvas = useSyncExternalStore(
    canvasCoordinator.subscribe,
    canvasCoordinator.activeId,
    () => null,
  );
  const ownsPlayback = activeCanvas === SEAM_CANVAS_ID;

  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) {
      return;
    }
    const ctx = canvas.getContext("2d");
    if (!ctx) {
      return;
    }

    let width = 460;
    const height = 64;
    let rafId = 0;

    const syncSize = () => {
      const rect = canvas.getBoundingClientRect();
      width = Math.max(200, Math.round(rect.width || 460));
      const backing = clampedBackingSize(width, height, window.devicePixelRatio || 1);
      canvas.width = backing.width;
      canvas.height = backing.height;
      ctx.setTransform(backing.scale, 0, 0, backing.scale, 0, 0);
    };

    const duration =
      state === "approved"
        ? APPROVE_CROSS_MS
        : state === "denied"
          ? DENY_CROSS_MS
          : state === "pending"
            ? ARRIVE_DURATION_MS
            : LAPSE_DURATION_MS;

    const stateChanged = prevStateRef.current !== state;
    if (stateChanged) {
      prevStateRef.current = state;
      if (state !== "pending" || hasArrivedRef.current) {
        animStartRef.current = performance.now();
      }
    }

    const startOrSettle = () => {
      if (reducedMotion || !visibleRef.current) {
        drawSeamFrame(ctx, width, height, state, readEnd, scrollPct, 1);
        canvasCoordinator.remove(SEAM_CANVAS_ID);
        return;
      }

      if (animStartRef.current === 0) {
        animStartRef.current = performance.now();
      }
      const elapsed = Math.max(0, performance.now() - animStartRef.current);
      if (elapsed >= duration) {
        drawSeamFrame(ctx, width, height, state, readEnd, scrollPct, 1);
        canvasCoordinator.remove(SEAM_CANVAS_ID);
        return;
      }

      canvasCoordinator.reportVisibility(SEAM_CANVAS_ID, Math.max(0.3, shareRef.current), {
        viewportShare: Math.max(0.3, shareRef.current),
        interactive: state !== "pending",
      });

      if (canvasCoordinator.activeId() !== SEAM_CANVAS_ID) {
        drawSeamFrame(ctx, width, height, state, readEnd, scrollPct, Math.min(1, elapsed / duration));
        return;
      }

      if (rafId === 0) {
        const tick = (now: number) => {
          if (document.hidden || !visibleRef.current || canvasCoordinator.activeId() !== SEAM_CANVAS_ID) {
            rafId = 0;
            return;
          }
          const nextElapsed = Math.max(0, now - animStartRef.current);
          const progress = Math.min(1, nextElapsed / duration);
          drawSeamFrame(ctx, width, height, state, readEnd, scrollPct, progress);
          if (progress < 1) {
            rafId = requestAnimationFrame(tick);
          } else {
            rafId = 0;
            canvasCoordinator.remove(SEAM_CANVAS_ID);
          }
        };
        rafId = requestAnimationFrame(tick);
      }
    };

    syncSize();
    drawSeamFrame(ctx, width, height, state, readEnd, scrollPct, hasArrivedRef.current ? 1 : 0);

    const observer = new IntersectionObserver(
      (entries) => {
        const share = entries.reduce((max, entry) => Math.max(max, computeViewportShare(entry)), 0);
        shareRef.current = share;
        const nowVisible = share > 0;
        visibleRef.current = nowVisible;
        if (nowVisible) {
          if (!hasArrivedRef.current) {
            hasArrivedRef.current = true;
            animStartRef.current = performance.now();
          }
          startOrSettle();
        } else {
          if (rafId !== 0) {
            cancelAnimationFrame(rafId);
            rafId = 0;
          }
          canvasCoordinator.remove(SEAM_CANVAS_ID);
        }
      },
      { threshold: [0, 0.2, 0.5] },
    );
    observer.observe(canvas);

    if (visibleRef.current) {
      startOrSettle();
    }

    const ro = typeof ResizeObserver !== "undefined"
      ? new ResizeObserver(() => {
          syncSize();
          const progress =
            reducedMotion || animStartRef.current === 0
              ? 1
              : Math.min(1, Math.max(0, performance.now() - animStartRef.current) / duration);
          drawSeamFrame(ctx, width, height, state, readEnd, scrollPct, progress);
        })
      : null;
    ro?.observe(canvas);

    return () => {
      if (rafId !== 0) {
        cancelAnimationFrame(rafId);
      }
      observer.disconnect();
      ro?.disconnect();
      canvasCoordinator.remove(SEAM_CANVAS_ID);
    };
  }, [ownsPlayback, readEnd, reducedMotion, scrollPct, state]);

  const statusText =
    state === "approved"
      ? "32 bytes returned · copper confirmed"
      : state === "denied"
        ? "32 bytes returned · denied"
        : state === "lapsed"
          ? "0 bytes returned · expired"
          : readEnd
            ? "32-byte nonce · ready to sign"
            : "32-byte nonce · waiting";

  return (
    <div className="mt-4 overflow-hidden rounded-xl border border-obsidian-border bg-[#0a0c10]">
      <div className="flex items-center justify-between gap-2 border-b border-obsidian-border/80 px-3.5 py-1.5 font-mono text-[10px] text-obsidian-muted">
        <span>Encrypted seam · 32 random bytes</span>
        <span className={state === "approved" || (readEnd && state === "pending") ? "text-obsidian-copper" : ""}>
          {statusText}
        </span>
      </div>
      <canvas
        aria-hidden="true"
        className="block h-16 w-full"
        ref={canvasRef}
      />
    </div>
  );
}

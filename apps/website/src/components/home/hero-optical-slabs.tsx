"use client";

import { useEffect, useRef, useState } from "react";

import { HeroOpticalStill } from "@/components/home/hero-optical-still";
import { useHeroSceneController } from "@/components/home/hero-scene-provider";
import { canvasCoordinator, computeViewportShare } from "@/lib/canvas-coordinator";
import {
  clampedBackingSize,
  HERO_OPTICS,
  resolveOpticalTier,
  type OpticalRenderTier,
} from "@/lib/optics/constants";
import { createHeroCanvas2DCompositor } from "@/lib/optics/hero-canvas2d";
import {
  applyPostureImpulse,
  computeRestAnchors,
  createGrainField,
  stepGrainField,
  type GrainField,
} from "@/lib/optics/hero-particles";
import { computeHeroScene } from "@/lib/optics/hero-scene";
import type { HeroVgpuRenderer } from "@/lib/optics/hero-vgpu";
import { useReducedMotion } from "@/lib/use-reduced-motion";

const HERO_CANVAS_ID = "hero-optical-slabs";

export function HeroOpticalSlabs() {
  const containerRef = useRef<HTMLDivElement>(null);
  const canvasRef = useRef<HTMLCanvasElement>(null);
  const reducedMotion = useReducedMotion();
  const controller = useHeroSceneController();
  const [requestedTier, setRequestedTier] = useState<OpticalRenderTier>("static");
  const [canvasReady, setCanvasReady] = useState(false);

  const effectiveTier = resolveOpticalTier(reducedMotion, requestedTier);
  const showCanvas = effectiveTier !== "static" && canvasReady;

  const visibleRef = useRef(true);
  const shareRef = useRef(0);
  const vgpuRef = useRef<HeroVgpuRenderer | null>(null);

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

  // Renderer lifetime depends strictly on effectiveTier; coordinator ownership & Duo poses observed via subscriptions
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
    let needsAnim = false;
    let hasPainted = false;
    let lastFrameAt = 0;
    let settleStartedAt = performance.now();
    const SETTLE_MS = 1350;

    let cssWidth = 1440;
    let cssHeight = 1120;
    let backingW = 1440;
    let backingH = 1120;
    let backingScale = 1;
    let ctx2d: CanvasRenderingContext2D | null = null;
    let compositor2d = effectiveTier === "canvas2d" ? createHeroCanvas2DCompositor() : null;

    // Velocity-tracked pointer state (a still cursor applies zero force)
    let pointerActive = false;
    let ptrX = cssWidth * 0.5;
    let ptrY = cssHeight * 0.42;
    let prevPtrX = ptrX;
    let prevPtrY = ptrY;
    let ptrVelX = 0;
    let ptrVelY = 0;
    let lastPtrAt = 0;
    let smoothPtrNormX = 0.5;
    let smoothPtrNormY = 0.42;

    const isDark = () => document.documentElement.classList.contains("dark");

    const buildScene = () =>
      computeHeroScene({
        width: cssWidth,
        height: cssHeight,
        foldDeg: controller.pose.fold,
        yawDeg: controller.pose.yaw,
        pitchDeg: controller.pose.pitch,
        pointerX: smoothPtrNormX,
        pointerY: smoothPtrNormY,
      });

    let field: GrainField = createGrainField(buildScene(), HERO_OPTICS.desktopParticleCount);
    applyPostureImpulse(field, buildScene(), controller.pose.posture, "load");

    const syncSize = () => {
      const rect = container.getBoundingClientRect();
      const nextW = Math.max(320, Math.round(rect.width || 1440));
      const nextH = Math.max(640, Math.round(rect.height || 1120));
      const resized = Math.abs(nextW - cssWidth) > 2 || Math.abs(nextH - cssHeight) > 2;
      cssWidth = nextW;
      cssHeight = nextH;

      const backing = clampedBackingSize(cssWidth, cssHeight, window.devicePixelRatio || 1);
      backingW = backing.width;
      backingH = backing.height;
      backingScale = backing.scale;
      canvas.width = backingW;
      canvas.height = backingH;
      if (ctx2d) {
        ctx2d.setTransform(backingScale, 0, 0, backingScale, 0, 0);
      }
      if (resized) {
        computeRestAnchors(field, buildScene(), controller.pose.posture);
      }
    };

    const canRunMotion = () =>
      !cancelled &&
      visibleRef.current &&
      !document.hidden &&
      !controller.getPaused() &&
      controller.getStageMode() === "duo";

    const renderFrame = (now: number, allowStep: boolean): boolean => {
      const dtSec = lastFrameAt > 0 ? Math.min(HERO_OPTICS.maxFrameDtSeconds, Math.max(0, (now - lastFrameAt) / 1000)) : 0.016;
      lastFrameAt = now;

      const settleProgress = Math.min(1, Math.max(0, (now - settleStartedAt) / SETTLE_MS));
      const targetNormX = pointerActive ? Math.min(1, Math.max(0, ptrX / Math.max(1, cssWidth))) : 0.5;
      const targetNormY = pointerActive ? Math.min(1, Math.max(0, ptrY / Math.max(1, cssHeight))) : 0.42;
      smoothPtrNormX += (targetNormX - smoothPtrNormX) * 0.12;
      smoothPtrNormY += (targetNormY - smoothPtrNormY) * 0.12;

      // Decay pointer velocity when cursor stops moving so resting cursor exerts 0 force
      if (now - lastPtrAt > 90) {
        ptrVelX *= 0.65;
        ptrVelY *= 0.65;
        if (Math.hypot(ptrVelX, ptrVelY) < 4) {
          ptrVelX = 0;
          ptrVelY = 0;
        }
      }

      // Decay pose angular velocities once device stops moving
      if (now - controller.pose.timestamp > 120) {
        controller.pose.foldVelocity *= 0.7;
        controller.pose.yawVelocity *= 0.7;
        if (Math.abs(controller.pose.foldVelocity) < 0.8) controller.pose.foldVelocity = 0;
        if (Math.abs(controller.pose.yawVelocity) < 0.8) controller.pose.yawVelocity = 0;
      }

      const scene = buildScene();
      let particlesActive = false;
      if (allowStep) {
        // One moving idea at a time: attenuate pointer wake while device is actively unfolding
        const motionFactor = Math.abs(controller.pose.foldVelocity) > 6 ? 0.3 : 1;
        particlesActive = stepGrainField(field, {
          dtSec,
          scene,
          posture: controller.pose.posture,
          pointerActive,
          prevPointerX: prevPtrX,
          prevPointerY: prevPtrY,
          pointerX: ptrX,
          pointerY: ptrY,
          pointerVelX: ptrVelX,
          pointerVelY: ptrVelY,
          foldVelocity: controller.pose.foldVelocity,
          yawVelocity: controller.pose.yawVelocity,
          motionFactor,
        });
        prevPtrX = ptrX;
        prevPtrY = ptrY;
      }

      const dark = isDark();
      let rendered = false;
      if (effectiveTier === "webgpu" && vgpuRef.current) {
        rendered = vgpuRef.current.render({
          scene,
          field,
          dark,
          showParticles: true,
          settleProgress,
          backingWidth: backingW,
          backingHeight: backingH,
        });
      } else if (effectiveTier === "canvas2d" && ctx2d && compositor2d) {
        ctx2d.setTransform(backingScale, 0, 0, backingScale, 0, 0);
        compositor2d.render({
          ctx: ctx2d,
          scene,
          field,
          dark,
          showParticles: true,
          settleProgress,
        });
        rendered = true;
      }

      if (rendered) {
        hasPainted = true;
        setCanvasReady(true);
      }

      const lightDelta = Math.hypot(targetNormX - smoothPtrNormX, targetNormY - smoothPtrNormY);
      return allowStep && (particlesActive || settleProgress < 1 || lightDelta > 0.0025);
    };

    const drawLoop = (now: number) => {
      rafId = 0;
      if (!canRunMotion()) {
        lastFrameAt = 0;
        canvasCoordinator.remove(HERO_CANVAS_ID);
        return;
      }
      if (canvasCoordinator.activeId() !== HERO_CANVAS_ID) {
        lastFrameAt = 0;
        return;
      }
      const needsMore = renderFrame(now, true);
      if (needsMore) {
        rafId = requestAnimationFrame(drawLoop);
      } else {
        needsAnim = false;
        lastFrameAt = 0;
        canvasCoordinator.remove(HERO_CANVAS_ID);
      }
    };

    const scheduleIfOwned = () => {
      if (!canRunMotion() || !needsAnim) {
        return;
      }
      if (canvasCoordinator.activeId() !== HERO_CANVAS_ID) {
        return;
      }
      if (rafId === 0) {
        lastFrameAt = 0;
        rafId = requestAnimationFrame(drawLoop);
      }
    };

    const kick = (interactive = false) => {
      if (!canRunMotion()) {
        return;
      }
      const share = shareRef.current;
      if (share <= 0) {
        return;
      }
      needsAnim = true;
      canvasCoordinator.reportVisibility(HERO_CANVAS_ID, share, {
        viewportShare: share,
        interactive,
      });
      scheduleIfOwned();
    };

    const stopPlayback = () => {
      if (rafId !== 0) {
        cancelAnimationFrame(rafId);
        rafId = 0;
      }
      lastFrameAt = 0;
      canvasCoordinator.remove(HERO_CANVAS_ID);
    };

    const unsubscribeCoordinator = canvasCoordinator.subscribe(() => {
      if (canvasCoordinator.activeId() === HERO_CANVAS_ID) {
        scheduleIfOwned();
      } else if (rafId !== 0) {
        cancelAnimationFrame(rafId);
        rafId = 0;
        lastFrameAt = 0;
      }
    });

    const paintFrozenFrame = () => {
      if (!cancelled && hasPainted && visibleRef.current && !document.hidden) {
        renderFrame(performance.now(), false);
      }
    };

    const unsubscribeScene = controller.subscribeWake((reason) => {
      if (reason === "pause") {
        if (controller.getPaused()) {
          needsAnim = false;
          stopPlayback();
        } else if (visibleRef.current && controller.getStageMode() === "duo") {
          kick();
        }
        return;
      }
      if (reason === "mode") {
        if (controller.getStageMode() !== "duo") {
          needsAnim = false;
          stopPlayback();
        } else {
          // Returning from 19s tour: snap cleanly to current pose without replaying stale impulses
          const scene = buildScene();
          computeRestAnchors(field, scene, controller.pose.posture);
          field.x.set(field.restX);
          field.y.set(field.restY);
          field.vx.fill(0);
          field.vy.fill(0);
          if (canRunMotion()) {
            kick();
          } else {
            paintFrozenFrame();
          }
        }
        return;
      }
      if (reason === "preset") {
        const scene = buildScene();
        computeRestAnchors(field, scene, controller.pose.posture);
        applyPostureImpulse(field, scene, controller.pose.posture, "user");
        kick(true);
        return;
      }
      // Live pose sample from <unfold-device> `change` event
      kick();
    });

    const observer = new IntersectionObserver(
      (entries) => {
        const share = entries.reduce((max, entry) => Math.max(max, computeViewportShare(entry)), 0);
        shareRef.current = share;
        visibleRef.current = share > 0;
        if (share > 0) {
          if (canRunMotion()) {
            kick();
          } else {
            paintFrozenFrame();
          }
        } else {
          stopPlayback();
        }
      },
      { threshold: [0, 0.1, 0.35, 0.7] },
    );
    observer.observe(container);

    const onPointerMove = (event: PointerEvent) => {
      if (!canRunMotion()) {
        return;
      }
      const rect = container.getBoundingClientRect();
      if (rect.width <= 0 || rect.height <= 0) {
        return;
      }
      if (event.clientY < rect.top || event.clientY > rect.bottom) {
        return;
      }
      const now = performance.now();
      const nextX = event.clientX - rect.left;
      const nextY = event.clientY - rect.top;
      if (pointerActive && lastPtrAt > 0) {
        const dt = Math.max(0.008, Math.min(0.1, (now - lastPtrAt) / 1000));
        ptrVelX = Math.max(-1400, Math.min(1400, (nextX - ptrX) / dt));
        ptrVelY = Math.max(-1400, Math.min(1400, (nextY - ptrY) / dt));
      } else {
        prevPtrX = nextX;
        prevPtrY = nextY;
        ptrVelX = 0;
        ptrVelY = 0;
      }
      ptrX = nextX;
      ptrY = nextY;
      pointerActive = true;
      lastPtrAt = now;
      if (Math.hypot(ptrVelX, ptrVelY) > 10) {
        kick();
      }
    };

    const onPointerLeave = () => {
      pointerActive = false;
      ptrVelX = 0;
      ptrVelY = 0;
    };

    const onVisibilityChange = () => {
      if (document.hidden) {
        stopPlayback();
      } else if (visibleRef.current) {
        if (canRunMotion()) {
          if (needsAnim) {
            kick();
          }
        } else {
          paintFrozenFrame();
        }
      }
    };

    const resizeObserver =
      typeof ResizeObserver !== "undefined"
        ? new ResizeObserver(() => {
            syncSize();
            if (visibleRef.current) {
              if (canRunMotion()) {
                kick();
              } else {
                paintFrozenFrame();
              }
            }
          })
        : null;
    resizeObserver?.observe(container);

    const themeObserver = new MutationObserver(() => {
      if (visibleRef.current) {
        if (canRunMotion()) {
          kick();
        } else {
          paintFrozenFrame();
        }
      }
    });
    themeObserver.observe(document.documentElement, { attributes: true, attributeFilter: ["class"] });

    window.addEventListener("pointermove", onPointerMove, { passive: true });
    window.addEventListener("pointerleave", onPointerLeave, { passive: true });
    document.addEventListener("visibilitychange", onVisibilityChange);

    if (effectiveTier === "webgpu") {
      syncSize();
      void import("@/lib/optics/hero-vgpu").then(async ({ createHeroVgpuRenderer }) => {
        if (cancelled) {
          return;
        }
        const surface = await createHeroVgpuRenderer({
          canvas,
          maxInstances: HERO_OPTICS.desktopParticleCount,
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
        vgpuRef.current = surface;
        settleStartedAt = performance.now();
        kick();
      });
    } else if (effectiveTier === "canvas2d") {
      ctx2d = canvas.getContext("2d");
      if (ctx2d) {
        syncSize();
        settleStartedAt = performance.now();
        kick();
      }
    }

    return () => {
      cancelled = true;
      setCanvasReady(false);
      stopPlayback();
      unsubscribeCoordinator();
      unsubscribeScene();
      observer.disconnect();
      resizeObserver?.disconnect();
      themeObserver.disconnect();
      window.removeEventListener("pointermove", onPointerMove);
      window.removeEventListener("pointerleave", onPointerLeave);
      document.removeEventListener("visibilitychange", onVisibilityChange);
      vgpuRef.current?.dispose();
      vgpuRef.current = null;
      compositor2d?.dispose();
      compositor2d = null;
    };
  }, [effectiveTier, controller]);

  return (
    <div aria-hidden="true" className="pointer-events-none absolute inset-0 overflow-hidden" ref={containerRef}>
      {/* Permanent aspect-preserving SSR / Mobile / Reduced-Motion architectural still */}
      <HeroOpticalStill hiddenByCanvas={showCanvas} reducedMotion={reducedMotion} />

      {effectiveTier !== "static" ? (
        <canvas
          className={`absolute inset-0 hidden size-full md:block ${
            reducedMotion ? "" : "transition-opacity duration-300"
          } ${showCanvas ? "opacity-100" : "opacity-0"}`}
          data-optical-tier={effectiveTier}
          key={effectiveTier}
          ref={canvasRef}
        />
      ) : null}
    </div>
  );
}

"use client";

import { Tabs, TabsIndicator, TabsList, TabsPanel, TabsTab } from "@ui-sdk/react/tabs";
import { Gamepad2, Hand, Keyboard, MousePointer2, Pause, PenTool, Play, Tablet } from "lucide-react";
import { useEffect, useRef, useState, useSyncExternalStore } from "react";

import { IpadFrame, PhoneFrame, ThemeScreen } from "@/components/theme-screen";
import { Button } from "@/components/ui/button";
import { Reveal } from "@/components/ui/reveal";
import {
  canvasCoordinator,
  computeViewportShare,
  resolveCanvasPlayback,
  type CanvasPlayPreference,
} from "@/lib/canvas-coordinator";
import { landingScreens } from "@/lib/landing-screens";
import { clampedBackingSize, TRACKPAD_PHYSICS } from "@/lib/optics/constants";
import { useReducedMotionState } from "@/lib/use-reduced-motion";
import { cn } from "@/lib/utils";

type TouchTarget = {
  readonly id: string;
  readonly label: string;
  readonly gesture: string;
  readonly detail: string;
};

const DEFAULT_TOUCH_TARGET: TouchTarget = {
  id: "page",
  label: "Scrollable document or feed",
  gesture: "One-finger drag scrolls",
  detail: "Vetro checks what kind of control sits under your finger without reading text, URLs, or window titles.",
};

const TOUCH_TARGETS: readonly [TouchTarget, ...TouchTarget[]] = [
  DEFAULT_TOUCH_TARGET,
  {
    id: "handle",
    label: "Window title bar or split divider",
    gesture: "One-finger drag moves the window",
    detail: "Slide a macOS window or resize a pane directly with one finger without switching back to Pointer mode.",
  },
  {
    id: "text",
    label: "Text field or code editor",
    gesture: "Tap places cursor · hold selects word",
    detail: "In recognized text fields, a half-second hold reveals a clear selection ring so selecting text stays steady over remote links.",
  },
];

type Dot = {
  readonly ox: number;
  readonly oy: number;
  x: number;
  y: number;
  vx: number;
  vy: number;
};

type ControlMode = "pointer" | "touch" | "ipad" | "gamepad";

const CANVAS_ID = "pointer-trackpad";

function makeBeadSprite(kind: "neutral" | "copper"): HTMLCanvasElement | null {
  if (typeof document === "undefined") {
    return null;
  }
  const size = 24;
  const sprite = document.createElement("canvas");
  sprite.width = size;
  sprite.height = size;
  const sctx = sprite.getContext("2d");
  if (!sctx) {
    return null;
  }

  const c = size / 2;
  const r = size * 0.42;
  // Domed optical bead body with upper-left specular pinpoint
  const grad = sctx.createRadialGradient(c - r * 0.34, c - r * 0.34, r * 0.08, c, c, r);
  if (kind === "copper") {
    grad.addColorStop(0, "#FFF2E2");
    grad.addColorStop(0.38, "#FFA95E");
    grad.addColorStop(0.85, "#B9500F");
    grad.addColorStop(1, "rgba(185, 80, 15, 0)");
  } else {
    grad.addColorStop(0, "#FFFFFF");
    grad.addColorStop(0.45, "#ECEAE4");
    grad.addColorStop(0.85, "rgba(196, 200, 210, 0.72)");
    grad.addColorStop(1, "rgba(196, 200, 210, 0)");
  }

  sctx.fillStyle = grad;
  sctx.beginPath();
  sctx.arc(c, c, r, 0, Math.PI * 2);
  sctx.fill();
  return sprite;
}

export function PointerTouchBand() {
  const [mode, setMode] = useState<ControlMode>("pointer");
  const [pointerShot, setPointerShot] = useState<"spaceClick" | "fan">("spaceClick");
  const [ipadView, setIpadView] = useState<"pencil" | "keyboard">("pencil");
  const [spacePressed, setSpacePressed] = useState(false);
  const [clickCount, setClickCount] = useState(0);
  const [touchTarget, setTouchTarget] = useState<TouchTarget>(DEFAULT_TOUCH_TARGET);
  const { reduced: reducedMotion, epoch: motionEpoch } = useReducedMotionState();
  const [playPref, setPlayPref] = useState<CanvasPlayPreference | null>(null);
  const playAllowed = resolveCanvasPlayback(reducedMotion, motionEpoch, playPref);

  const activeCanvas = useSyncExternalStore(
    canvasCoordinator.subscribe,
    canvasCoordinator.activeId,
    () => null,
  );
  const canvasOwnsPlayback = activeCanvas === CANVAS_ID;

  const canvasRef = useRef<HTMLCanvasElement>(null);
  const pointerRef = useRef({ x: -1000, y: -1000, active: false });
  const pulseRef = useRef({ x: 0, y: 0, startedAt: 0 });
  const viewportShareRef = useRef(0);
  const wakeLoopRef = useRef<() => void>(() => undefined);
  const clickTriggerRef = useRef<(x?: number, y?: number) => void>(() => undefined);
  const clickTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null);

  useEffect(() => {
    return () => {
      if (clickTimerRef.current !== null) {
        clearTimeout(clickTimerRef.current);
      }
    };
  }, []);

  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas || mode !== "pointer" || !playAllowed) {
      canvasCoordinator.remove(CANVAS_ID);
      return;
    }
    const observer = new IntersectionObserver(
      (entries) => {
        const share = entries.reduce((max, entry) => Math.max(max, computeViewportShare(entry)), 0);
        viewportShareRef.current = share;
        canvasCoordinator.reportVisibility(CANVAS_ID, share, {
          viewportShare: share,
          interactive: pointerRef.current.active,
        });
      },
      { threshold: [0, 0.1, 0.25, 0.5, 0.75, 1] },
    );
    observer.observe(canvas);
    return () => {
      observer.disconnect();
      canvasCoordinator.remove(CANVAS_ID);
    };
  }, [mode, playAllowed]);

  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas || mode !== "pointer") {
      return;
    }
    const ctx = canvas.getContext("2d");
    if (!ctx) {
      return;
    }

    const {
      gridSpacing,
      influenceRadius,
      omega,
      dampingRatio,
      maxDisplacement,
      pulseDurationMs,
      pulseRadius,
      pulseBandWidth,
      maxSubstepSeconds,
      maxFrameDtSeconds,
      settlePositionEpsilon,
      settleVelocityEpsilon,
    } = TRACKPAD_PHYSICS;

    const neutralBead = makeBeadSprite("neutral");
    const copperBead = makeBeadSprite("copper");

    let width = 520;
    let height = 220;
    let dots: Dot[] = [];
    let rafId = 0;
    let lastTimestamp = 0;

    const syncSize = () => {
      width = Math.max(1, Math.round(canvas.clientWidth || 520));
      height = Math.max(1, Math.round(canvas.clientHeight || 220));
      const backing = clampedBackingSize(width, height, window.devicePixelRatio || 1);
      canvas.width = backing.width;
      canvas.height = backing.height;
      ctx.setTransform(backing.scale, 0, 0, backing.scale, 0, 0);

      dots = [];
      for (let y = gridSpacing; y < height - gridSpacing / 2; y += gridSpacing) {
        for (let x = gridSpacing; x < width - gridSpacing / 2; x += gridSpacing) {
          dots.push({ ox: x, oy: y, x, y, vx: 0, vy: 0 });
        }
      }
    };

    // Refresh-rate-independent damped harmonic oscillator matching native TrackpadDotField+Simulation.swift
    const stepAndDraw = (now: number, rawDt: number): boolean => {
      const clampedDt = Math.min(maxFrameDtSeconds, Math.max(0, rawDt));
      const substeps = Math.max(1, Math.ceil(clampedDt / maxSubstepSeconds));
      const dt = clampedDt / substeps;
      const p = pointerRef.current;
      const pulseAge = now - pulseRef.current.startedAt;
      const pulseActive = pulseRef.current.startedAt > 0 && pulseAge >= 0 && pulseAge <= pulseDurationMs;
      const pulseFrac = pulseActive ? pulseAge / pulseDurationMs : -1;

      ctx.clearRect(0, 0, width, height);

      let anyMoving = pulseActive;
      const twoZetaOmega = 2 * dampingRatio * omega;
      const omegaSq = omega * omega;

      for (const dot of dots) {
        let tx = dot.ox;
        let ty = dot.oy;
        let intensity = 0;

        if (p.active) {
          const dx = dot.ox - p.x;
          const dy = dot.oy - p.y;
          const dist = Math.hypot(dx, dy);
          if (dist < influenceRadius && dist > 0.001) {
            const norm = dist / influenceRadius;
            const falloff = (1 - norm * norm) * (1 - norm * norm);
            const push = falloff * maxDisplacement;
            tx = dot.ox + (dx / dist) * push;
            ty = dot.oy + (dy / dist) * push;
            intensity = falloff;
          }
        }

        if (dt > 0) {
          for (let s = 0; s < substeps; s += 1) {
            const ax = omegaSq * (tx - dot.x) - twoZetaOmega * dot.vx;
            const ay = omegaSq * (ty - dot.y) - twoZetaOmega * dot.vy;
            dot.vx += ax * dt;
            dot.vy += ay * dt;
            dot.x += dot.vx * dt;
            dot.y += dot.vy * dt;
          }
        }

        const posErr = Math.hypot(tx - dot.x, ty - dot.y);
        const speed = Math.hypot(dot.vx, dot.vy);
        if (posErr > settlePositionEpsilon || speed > settleVelocityEpsilon) {
          anyMoving = true;
        } else {
          dot.x = tx;
          dot.y = ty;
          dot.vx = 0;
          dot.vy = 0;
        }

        let pulseHit = 0;
        if (pulseFrac >= 0) {
          const waveR = pulseFrac * pulseRadius;
          const pd = Math.hypot(dot.x - pulseRef.current.x, dot.y - pulseRef.current.y);
          const ringDist = Math.abs(pd - waveR);
          if (ringDist < pulseBandWidth) {
            const band = 1 - ringDist / pulseBandWidth;
            pulseHit = band * band * Math.sin(Math.PI * pulseFrac);
          }
        }

        const radius = 1.65 + intensity * 1.45 + pulseHit * 1.7;
        const drawSize = radius * 2.55;
        if (pulseHit > 0.06 && copperBead) {
          ctx.globalAlpha = Math.min(1, 0.42 + pulseHit * 0.58);
          ctx.drawImage(copperBead, dot.x - drawSize / 2, dot.y - drawSize / 2, drawSize, drawSize);
        } else if (neutralBead) {
          ctx.globalAlpha = 0.22 + intensity * 0.74;
          ctx.drawImage(neutralBead, dot.x - drawSize / 2, dot.y - drawSize / 2, drawSize, drawSize);
        } else {
          ctx.globalAlpha = 1;
          ctx.fillStyle =
            pulseHit > 0.06
              ? `rgba(255, 169, 94, ${Math.min(1, 0.45 + pulseHit * 0.55)})`
              : `rgba(244, 243, 240, ${0.2 + intensity * 0.74})`;
          ctx.beginPath();
          ctx.arc(dot.x, dot.y, radius, 0, Math.PI * 2);
          ctx.fill();
        }
      }

      ctx.globalAlpha = 1;
      if (pulseFrac >= 0) {
        ctx.strokeStyle = `rgba(255, 169, 94, ${Math.sin(Math.PI * pulseFrac) * 0.72})`;
        ctx.lineWidth = 1.5;
        ctx.beginPath();
        ctx.arc(pulseRef.current.x, pulseRef.current.y, pulseFrac * pulseRadius, 0, Math.PI * 2);
        ctx.stroke();
      }

      return anyMoving;
    };

    const tick = (now: number) => {
      if (document.hidden) {
        rafId = 0;
        return;
      }
      const dt = lastTimestamp === 0 ? 1 / 60 : (now - lastTimestamp) / 1000;
      lastTimestamp = now;
      const keepGoing = stepAndDraw(now, dt);
      if (keepGoing && playAllowed && canvasOwnsPlayback) {
        rafId = requestAnimationFrame(tick);
      } else {
        rafId = 0;
        lastTimestamp = 0;
      }
    };

    const wakeLoop = () => {
      if (!playAllowed || !canvasOwnsPlayback) {
        stepAndDraw(performance.now(), 0);
        return;
      }
      if (rafId === 0) {
        lastTimestamp = 0;
        rafId = requestAnimationFrame(tick);
      }
    };

    wakeLoopRef.current = wakeLoop;

    clickTriggerRef.current = (cx?: number, cy?: number) => {
      const px = cx ?? (pointerRef.current.active ? pointerRef.current.x : width * 0.56);
      const py = cy ?? (pointerRef.current.active ? pointerRef.current.y : height * 0.48);
      pulseRef.current = { x: px, y: py, startedAt: performance.now() };
      wakeLoop();
    };

    const drawSettledPreview = () => {
      if (!pointerRef.current.active) {
        pointerRef.current = { x: width * 0.56, y: height * 0.48, active: true };
      }
      // Step directly to settled preview pose with zero ongoing loop
      for (let i = 0; i < 24; i += 1) {
        stepAndDraw(performance.now(), 1 / 60);
      }
      pointerRef.current = { ...pointerRef.current, active: false };
    };

    syncSize();
    drawSettledPreview();

    const handleResize = () => {
      syncSize();
      drawSettledPreview();
    };

    const resizeObserver = typeof ResizeObserver !== "undefined" ? new ResizeObserver(handleResize) : null;
    resizeObserver?.observe(canvas);
    window.addEventListener("resize", handleResize);

    return () => {
      if (rafId !== 0) {
        cancelAnimationFrame(rafId);
      }
      wakeLoopRef.current = () => undefined;
      resizeObserver?.disconnect();
      window.removeEventListener("resize", handleResize);
    };
  }, [canvasOwnsPlayback, mode, playAllowed]);

  function pulseSpaceButton() {
    setSpacePressed(true);
    if (clickTimerRef.current !== null) {
      clearTimeout(clickTimerRef.current);
    }
    clickTimerRef.current = setTimeout(() => {
      setSpacePressed(false);
      clickTimerRef.current = null;
    }, 180);
  }

  function fireClick(x?: number, y?: number) {
    pulseSpaceButton();
    setClickCount((count) => count + 1);
    if (playAllowed) {
      canvasCoordinator.reportVisibility(CANVAS_ID, Math.max(0.25, viewportShareRef.current), {
        viewportShare: Math.max(0.25, viewportShareRef.current),
        interactive: true,
      });
    }
    clickTriggerRef.current(x, y);
  }

  return (
    <section className="vetro-obsidian border-b border-obsidian-border py-14 md:py-20" id="models">
      <div className="mx-auto max-w-[1200px] px-4 md:px-6">
        <Reveal>
          <div className="max-w-2xl">
            <p className="font-mono text-xs font-medium text-obsidian-cobalt">Full control</p>
            <h2 className="mt-2.5 font-display text-[clamp(1.9rem,3.8vw,3.15rem)] leading-[0.98] font-semibold tracking-[-0.04em] text-balance">
              When yes or no isn&apos;t enough, take over.
            </h2>
            <p className="mt-3 max-w-[58ch] text-base leading-7 text-obsidian-muted">
              Use a trackpad under your thumb, touch the Mac screen directly, draw on iPad, or play with a gamepad.
            </p>
          </div>
        </Reveal>

        <Tabs
          className="mt-8"
          onValueChange={(value) => {
            if (value === "pointer" || value === "touch" || value === "ipad" || value === "gamepad") {
              setMode(value);
            }
          }}
          value={mode}
        >
          <div className="flex flex-wrap items-center justify-between gap-3">
            <TabsList
              aria-label="Choose control view"
              className="no-scrollbar relative inline-flex max-w-full flex-nowrap items-center gap-1 overflow-x-auto rounded-xl border border-obsidian-border bg-obsidian-1 p-1"
            >
              <TabsIndicator className="rounded-[9px] bg-white" />
              <TabsTab
                className="relative z-10 inline-flex h-9 shrink-0 cursor-pointer items-center gap-2 rounded-[9px] px-3.5 text-sm font-medium whitespace-nowrap text-obsidian-muted transition-colors data-selected:text-[#16171a]"
                value="pointer"
              >
                <MousePointer2 aria-hidden className="size-4" />
                Pointer trackpad
              </TabsTab>
              <TabsTab
                className="relative z-10 inline-flex h-9 shrink-0 cursor-pointer items-center gap-2 rounded-[9px] px-3.5 text-sm font-medium whitespace-nowrap text-obsidian-muted transition-colors data-selected:text-[#16171a]"
                value="touch"
              >
                <Hand aria-hidden className="size-4" />
                Direct Touch
              </TabsTab>
              <TabsTab
                className="relative z-10 inline-flex h-9 shrink-0 cursor-pointer items-center gap-2 rounded-[9px] px-3.5 text-sm font-medium whitespace-nowrap text-obsidian-muted transition-colors data-selected:text-[#16171a]"
                value="ipad"
              >
                <Tablet aria-hidden className="size-4" />
                iPad &amp; Pencil
              </TabsTab>
              <TabsTab
                className="relative z-10 inline-flex h-9 shrink-0 cursor-pointer items-center gap-2 rounded-[9px] px-3.5 text-sm font-medium whitespace-nowrap text-obsidian-muted transition-colors data-selected:text-[#16171a]"
                value="gamepad"
              >
                <Gamepad2 aria-hidden className="size-4" />
                Gamepad &amp; keys
              </TabsTab>
            </TabsList>

            <Button
              className="h-9 border-obsidian-border bg-obsidian-1 text-xs text-obsidian-muted hover:bg-obsidian-2 hover:text-obsidian-foreground"
              onClick={() => setPlayPref({ epochSnapshot: motionEpoch, playing: !playAllowed })}
              size="sm"
              type="button"
              variant="outline"
            >
              {playAllowed ? <Pause aria-hidden className="size-3.5" /> : <Play aria-hidden className="size-3.5" />}
              <span>{playAllowed ? "Pause physics" : "Play physics"}</span>
            </Button>
          </div>

          {/* Tab 1: Real iPhone Trackpad + V button fan + Interactive Spring Glass-Bead Pad */}
          <TabsPanel className="mt-6" value="pointer">
            <div className="grid gap-px overflow-hidden rounded-[20px] border border-obsidian-border bg-obsidian-border lg:grid-cols-[0.82fr_1.18fr]">
              <div className="flex flex-col items-center justify-center gap-4 bg-obsidian-1 p-6 sm:p-8">
                <div className="inline-flex gap-1.5 rounded-lg border border-obsidian-border bg-obsidian-0 p-1">
                  <button
                    aria-pressed={pointerShot === "spaceClick"}
                    className={cn(
                      "cursor-pointer rounded-md px-3 py-1 text-xs font-medium transition-colors",
                      pointerShot === "spaceClick"
                        ? "bg-white text-[#16171a]"
                        : "text-obsidian-muted hover:text-obsidian-foreground",
                    )}
                    onClick={() => setPointerShot("spaceClick")}
                    type="button"
                  >
                    Space · Click
                  </button>
                  <button
                    aria-pressed={pointerShot === "fan"}
                    className={cn(
                      "cursor-pointer rounded-md px-3 py-1 text-xs font-medium transition-colors",
                      pointerShot === "fan"
                        ? "bg-white text-[#16171a]"
                        : "text-obsidian-muted hover:text-obsidian-foreground",
                    )}
                    onClick={() => setPointerShot("fan")}
                    type="button"
                  >
                    V button menu
                  </button>
                </div>
                <PhoneFrame className="w-[14.5rem] sm:w-[15.5rem]">
                  <ThemeScreen
                    alt={
                      pointerShot === "spaceClick"
                        ? landingScreens.spaceClick.alt
                        : landingScreens.workspaceFan.alt
                    }
                    darkSrc={
                      pointerShot === "spaceClick"
                        ? landingScreens.spaceClick.darkSrc
                        : landingScreens.workspaceFan.darkSrc
                    }
                    forceTheme="dark"
                    height={
                      pointerShot === "spaceClick"
                        ? landingScreens.spaceClick.height
                        : landingScreens.workspaceFan.height
                    }
                    lightSrc={
                      pointerShot === "spaceClick"
                        ? landingScreens.spaceClick.lightSrc
                        : landingScreens.workspaceFan.lightSrc
                    }
                    sizes="248px"
                    width={
                      pointerShot === "spaceClick"
                        ? landingScreens.spaceClick.width
                        : landingScreens.workspaceFan.width
                    }
                  />
                </PhoneFrame>
              </div>

              <div className="flex flex-col justify-between bg-obsidian-1 p-6 sm:p-8">
                <div>
                  <div className="flex flex-wrap items-center justify-between gap-2">
                    <p className="font-mono text-xs font-medium text-obsidian-copper">
                      {pointerShot === "spaceClick" ? "Space is the click" : "V button"}
                    </p>
                    <span className="rounded-full border border-obsidian-border bg-obsidian-0 px-2.5 py-0.5 font-mono text-[11px] tabular-nums text-obsidian-muted">
                      {clickCount === 0 ? "Try moving & pressing Space" : `${clickCount} ${clickCount === 1 ? "click" : "clicks"}`}
                    </span>
                  </div>
                  <h3 className="mt-2.5 text-2xl leading-tight font-semibold tracking-[-0.02em] sm:text-3xl">
                    {pointerShot === "spaceClick" ? "One thumb aims. The other clicks." : "Everything is behind the V."}
                  </h3>
                  <p className="mt-3 max-w-[56ch] text-sm leading-6 text-obsidian-muted sm:text-base sm:leading-7">
                    {pointerShot === "spaceClick"
                      ? "The trackpad sits right below your Mac screen. Tap the copper Space bar to click."
                      : "Switch between Pointer, Touch, Split View, Keyboard, Commands, Windows and This Mac from one thumb."}
                  </p>

                  {/* Interactive glass-bead dot-matrix pad (Space shortcut scoped solely to this focused demo surface) */}
                  <div
                    className="mt-6 rounded-2xl focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-obsidian-cobalt"
                    onKeyDown={(event) => {
                      if (event.target === event.currentTarget && (event.code === "Space" || event.key === " ")) {
                        event.preventDefault();
                        fireClick();
                      }
                    }}
                    tabIndex={0}
                  >
                    <div className="relative overflow-hidden rounded-2xl border border-obsidian-border bg-[#15171e]">
                      <canvas
                        aria-label="Interactive reactive glass-bead trackpad. Move your pointer and press Space or tap to click."
                        className="block h-[210px] w-full cursor-crosshair touch-none"
                        onPointerDown={(event) => {
                          const rect = event.currentTarget.getBoundingClientRect();
                          const x = event.clientX - rect.left;
                          const y = event.clientY - rect.top;
                          pointerRef.current = { x, y, active: true };
                          fireClick(x, y);
                        }}
                        onPointerLeave={() => {
                          pointerRef.current = { ...pointerRef.current, active: false };
                          if (playAllowed) {
                            canvasCoordinator.reportVisibility(CANVAS_ID, viewportShareRef.current, {
                              viewportShare: viewportShareRef.current,
                              interactive: false,
                            });
                          }
                          wakeLoopRef.current();
                        }}
                        onPointerMove={(event) => {
                          const rect = event.currentTarget.getBoundingClientRect();
                          const x = event.clientX - rect.left;
                          const y = event.clientY - rect.top;
                          pointerRef.current = { x, y, active: true };
                          if (playAllowed) {
                            canvasCoordinator.reportVisibility(CANVAS_ID, Math.max(0.25, viewportShareRef.current), {
                              viewportShare: Math.max(0.25, viewportShareRef.current),
                              interactive: true,
                            });
                          }
                          wakeLoopRef.current();
                        }}
                        ref={canvasRef}
                      />
                      <span className="pointer-events-none absolute right-3.5 bottom-3 font-mono text-[11px] text-obsidian-muted">
                        Move to glide · Tap or press Space
                      </span>
                    </div>

                    <div className="mt-3">
                      <Button
                        className={cn(
                          "h-11 w-full rounded-xl font-mono text-sm font-semibold text-white transition-colors duration-90",
                          spacePressed ? "bg-copper-pressed" : "bg-copper hover:bg-copper-pressed",
                        )}
                        onClick={() => fireClick()}
                        type="button"
                      >
                        Space · Click
                      </Button>
                    </div>
                  </div>
                </div>

                <dl className="mt-6 grid grid-cols-3 gap-3 border-t border-obsidian-border pt-5 text-xs">
                  <div>
                    <dt className="font-mono text-obsidian-muted">Swipes</dt>
                    <dd className="mt-1 font-medium text-obsidian-foreground">3- &amp; 4-finger Mac</dd>
                  </div>
                  <div>
                    <dt className="font-mono text-obsidian-muted">Precision</dt>
                    <dd className="mt-1 font-medium text-obsidian-foreground">1× to 8× zoom</dd>
                  </div>
                  <div>
                    <dt className="font-mono text-obsidian-muted">Scrolling</dt>
                    <dd className="mt-1 font-medium text-obsidian-foreground">Momentum &amp; drag lock</dd>
                  </div>
                </dl>
              </div>
            </div>
          </TabsPanel>

          {/* Tab 2: Real Direct Touch Screenshot + Control Type Selector */}
          <TabsPanel className="mt-6" value="touch">
            <div className="grid gap-px overflow-hidden rounded-[20px] border border-obsidian-border bg-obsidian-border lg:grid-cols-[0.82fr_1.18fr]">
              <div className="flex flex-col items-center justify-center bg-obsidian-1 p-6 sm:p-8">
                <PhoneFrame className="w-[14.5rem] sm:w-[15.5rem]">
                  <ThemeScreen
                    alt={landingScreens.fullTouch.alt}
                    darkSrc={landingScreens.fullTouch.darkSrc}
                    forceTheme="dark"
                    height={landingScreens.fullTouch.height}
                    lightSrc={landingScreens.fullTouch.lightSrc}
                    sizes="248px"
                    width={landingScreens.fullTouch.width}
                  />
                </PhoneFrame>
              </div>

              <div className="flex flex-col justify-between bg-obsidian-1 p-6 sm:p-8">
                <div>
                  <p className="font-mono text-xs font-medium text-obsidian-cobalt">Direct Touch on macOS</p>
                  <h3 className="mt-2.5 text-2xl leading-tight font-semibold tracking-[-0.02em] sm:text-3xl">
                    Touch the Mac screen itself.
                  </h3>
                  <p className="mt-3 max-w-[56ch] text-sm leading-6 text-obsidian-muted sm:text-base sm:leading-7">
                    Drag a page to scroll, drag a title bar to move its window, or hold a word to select it in
                    recognized text fields.
                  </p>

                  <div className="mt-6 grid gap-2.5">
                    {TOUCH_TARGETS.map((target) => {
                      const active = touchTarget.id === target.id;
                      return (
                        <button
                          aria-pressed={active}
                          className={cn(
                            "flex cursor-pointer items-center justify-between gap-4 rounded-xl border p-4 text-left transition-colors duration-180",
                            active
                              ? "border-obsidian-cobalt bg-obsidian-2 text-obsidian-foreground"
                              : "border-obsidian-border bg-obsidian-0 text-obsidian-muted hover:border-white/25 hover:text-obsidian-foreground",
                          )}
                          key={target.id}
                          onClick={() => setTouchTarget(target)}
                          type="button"
                        >
                          <div>
                            <p className="text-sm font-semibold text-obsidian-foreground">{target.label}</p>
                            <p className="mt-1 text-xs text-obsidian-copper">{target.gesture}</p>
                          </div>
                        </button>
                      );
                    })}
                  </div>
                </div>

                <p className="mt-6 border-t border-obsidian-border pt-5 text-sm leading-6 text-obsidian-muted">
                  {touchTarget.detail}
                </p>
              </div>
            </div>
          </TabsPanel>

          {/* Tab 3: Real iPad Apple Pencil & Keyboard */}
          <TabsPanel className="mt-6" value="ipad">
            <div className="grid gap-px overflow-hidden rounded-[20px] border border-obsidian-border bg-obsidian-border lg:grid-cols-[0.78fr_1.22fr]">
              <div className="flex flex-col justify-between bg-obsidian-1 p-6 sm:p-8">
                <div>
                  <p className="font-mono text-xs font-medium text-obsidian-cobalt">iPadOS &amp; Apple Pencil</p>
                  <h3 className="mt-2.5 text-2xl leading-tight font-semibold tracking-[-0.02em] sm:text-3xl">
                    Your whole Mac desk on an iPad.
                  </h3>
                  <p className="mt-3 text-sm leading-6 text-obsidian-muted sm:text-base sm:leading-7">
                    Draw into Mac apps with Apple Pencil, or use a keyboard and mouse. Dictation stays on the iPad.
                  </p>

                  <div className="mt-6 flex flex-wrap gap-2">
                    <Button
                      aria-pressed={ipadView === "pencil"}
                      className={cn(
                        "h-9 rounded-lg text-xs",
                        ipadView === "pencil"
                          ? "bg-white text-[#16171a] hover:bg-white/90"
                          : "border-obsidian-border bg-obsidian-0 text-obsidian-muted hover:bg-obsidian-2 hover:text-obsidian-foreground",
                      )}
                      onClick={() => setIpadView("pencil")}
                      size="sm"
                      type="button"
                      variant={ipadView === "pencil" ? "default" : "outline"}
                    >
                      <PenTool aria-hidden className="size-3.5" />
                      Draw With Pencil
                    </Button>
                    <Button
                      aria-pressed={ipadView === "keyboard"}
                      className={cn(
                        "h-9 rounded-lg text-xs",
                        ipadView === "keyboard"
                          ? "bg-white text-[#16171a] hover:bg-white/90"
                          : "border-obsidian-border bg-obsidian-0 text-obsidian-muted hover:bg-obsidian-2 hover:text-obsidian-foreground",
                      )}
                      onClick={() => setIpadView("keyboard")}
                      size="sm"
                      type="button"
                      variant={ipadView === "keyboard" ? "default" : "outline"}
                    >
                      <Keyboard aria-hidden className="size-3.5" />
                      Full Mac keyboard
                    </Button>
                  </div>
                </div>

                <dl className="mt-8 grid grid-cols-2 gap-4 border-t border-obsidian-border pt-6 text-xs">
                  <div>
                    <dt className="font-mono text-obsidian-muted">Hardware</dt>
                    <dd className="mt-1 text-sm font-medium text-obsidian-foreground">Pencil, keyboard, mouse</dd>
                  </div>
                  <div>
                    <dt className="font-mono text-obsidian-muted">Dictation</dt>
                    <dd className="mt-1 text-sm font-medium text-obsidian-foreground">On-device · 2 languages</dd>
                  </div>
                </dl>
              </div>

              <div className="flex items-center justify-center bg-obsidian-0 p-6 sm:p-8">
                {ipadView === "pencil" ? (
                  <IpadFrame className="w-full max-w-[540px]">
                    <ThemeScreen
                      alt={landingScreens.ipadPencil.alt}
                      darkSrc={landingScreens.ipadPencil.darkSrc}
                      forceTheme="dark"
                      height={landingScreens.ipadPencil.height}
                      lightSrc={landingScreens.ipadPencil.lightSrc}
                      sizes="(min-width: 1024px) 540px, 92vw"
                      width={landingScreens.ipadPencil.width}
                    />
                  </IpadFrame>
                ) : (
                  <IpadFrame className="w-full max-w-[340px]">
                    <ThemeScreen
                      alt={landingScreens.ipadWorkspace.alt}
                      darkSrc={landingScreens.ipadWorkspace.darkSrc}
                      forceTheme="dark"
                      height={landingScreens.ipadWorkspace.height}
                      lightSrc={landingScreens.ipadWorkspace.lightSrc}
                      sizes="(min-width: 1024px) 340px, 85vw"
                      width={landingScreens.ipadWorkspace.width}
                    />
                  </IpadFrame>
                )}
              </div>
            </div>
          </TabsPanel>

          {/* Tab 4: Real Gamepad & Full Mac Keyboard */}
          <TabsPanel className="mt-6" value="gamepad">
            <div className="grid gap-px overflow-hidden rounded-[20px] border border-obsidian-border bg-obsidian-border lg:grid-cols-2">
              <div className="flex flex-col justify-between bg-obsidian-1 p-6 sm:p-8">
                <div>
                  <p className="font-mono text-xs font-medium text-obsidian-cobalt">On-screen &amp; hardware gamepad</p>
                  <h3 className="mt-2 text-2xl leading-tight font-semibold tracking-[-0.02em]">
                    Sticks, triggers and a D-pad.
                  </h3>
                  <p className="mt-2.5 text-sm leading-6 text-obsidian-muted">
                    Use a Bluetooth controller or arrange the one on screen.
                  </p>
                </div>
                <div className="mt-6 flex justify-center">
                  <PhoneFrame className="w-[14rem] sm:w-[15rem]">
                    <ThemeScreen
                      alt={landingScreens.gamepad.alt}
                      darkSrc={landingScreens.gamepad.darkSrc}
                      forceTheme="dark"
                      height={landingScreens.gamepad.height}
                      lightSrc={landingScreens.gamepad.lightSrc}
                      sizes="240px"
                      width={landingScreens.gamepad.width}
                    />
                  </PhoneFrame>
                </div>
              </div>

              <div className="flex flex-col justify-between bg-obsidian-1 p-6 sm:p-8">
                <div>
                  <p className="font-mono text-xs font-medium text-obsidian-cobalt">Full Mac keyboard</p>
                  <h3 className="mt-2 text-2xl leading-tight font-semibold tracking-[-0.02em]">
                    The Mac keys your phone doesn&apos;t have.
                  </h3>
                  <p className="mt-2.5 text-sm leading-6 text-obsidian-muted">
                    Escape, Control, Option, Command and arrows, plus a shortcut bar for each app.
                  </p>
                </div>
                <div className="mt-6 flex justify-center">
                  <PhoneFrame className="w-[14rem] sm:w-[15rem]">
                    <ThemeScreen
                      alt={landingScreens.keyboard.alt}
                      darkSrc={landingScreens.keyboard.darkSrc}
                      forceTheme="dark"
                      height={landingScreens.keyboard.height}
                      lightSrc={landingScreens.keyboard.lightSrc}
                      sizes="240px"
                      width={landingScreens.keyboard.width}
                    />
                  </PhoneFrame>
                </div>
              </div>
            </div>
          </TabsPanel>
        </Tabs>
      </div>
    </section>
  );
}

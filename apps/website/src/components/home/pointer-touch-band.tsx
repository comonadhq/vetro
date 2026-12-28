"use client";

import { Tabs, TabsIndicator, TabsList, TabsPanel, TabsTab } from "@ui-sdk/react/tabs";
import { Hand, MousePointer2, Pause, Play } from "lucide-react";
import { useEffect, useRef, useState, useSyncExternalStore } from "react";

import { Button } from "@/components/ui/button";
import {
  canvasCoordinator,
  resolveCanvasPlayback,
  type CanvasPlayPreference,
} from "@/lib/canvas-coordinator";
import { useReducedMotionState } from "@/lib/use-reduced-motion";
import { cn } from "@/lib/utils";

type TouchTarget = {
  readonly id: string;
  readonly label: string;
  readonly roleByte: string;
  readonly action: string;
  readonly detail: string;
};

const DEFAULT_TOUCH_TARGET: TouchTarget = {
  id: "page",
  label: "Scrollable document or feed",
  roleByte: "0x01 · page",
  action: "One-finger drag scrolls",
  detail: "Vetro asks macOS what is under your finger and receives one byte — never the text or window title.",
};

const TOUCH_TARGETS: readonly [TouchTarget, ...TouchTarget[]] = [
  DEFAULT_TOUCH_TARGET,
  {
    id: "movable",
    label: "Window title bar or divider",
    roleByte: "0x05 · movable",
    action: "One-finger drag moves window",
    detail: "A slide moves the real macOS window directly without switching to Pointer mode.",
  },
  {
    id: "text",
    label: "Text field or code editor",
    roleByte: "0x02 · text",
    action: "Tap places cursor · hold selects word",
    detail: "A 0.5-second hold shows a selection ring in every app, even if the network trip exceeds 50 ms.",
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

const CANVAS_ID = "pointer-trackpad";

export function PointerTouchBand() {
  const [mode, setMode] = useState<"pointer" | "touch">("pointer");
  const [spacePressed, setSpacePressed] = useState(false);
  const [clickCount, setClickCount] = useState(0);
  const [cursorNorm, setCursorNorm] = useState({ x: 0.56, y: 0.44 });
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
    if (!canvas || mode !== "pointer") {
      canvasCoordinator.remove(CANVAS_ID);
      return;
    }
    const observer = new IntersectionObserver(
      (entries) => {
        const ratio = entries.reduce((max, entry) => (entry.isIntersecting ? Math.max(max, entry.intersectionRatio) : max), 0);
        canvasCoordinator.reportVisibility(CANVAS_ID, ratio);
      },
      { threshold: [0, 0.1, 0.25, 0.5, 0.75, 1] },
    );
    observer.observe(canvas);
    return () => {
      observer.disconnect();
      canvasCoordinator.remove(CANVAS_ID);
    };
  }, [mode]);

  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas || mode !== "pointer") {
      return;
    }
    const ctx = canvas.getContext("2d");
    if (!ctx) {
      return;
    }

    const grid = 16;
    const influence = 78;
    const omega = 19;
    const damping = 0.88;
    const pulseMs = 280;
    const pulseRadius = 112;

    let width = 520;
    let height = 220;
    let dots: Dot[] = [];

    const syncSize = () => {
      const dpr = Math.min(window.devicePixelRatio || 1, 2);
      const nextWidth = Math.max(1, Math.round(canvas.clientWidth || 520));
      const nextHeight = Math.max(1, Math.round(canvas.clientHeight || 220));
      width = nextWidth;
      height = nextHeight;
      canvas.width = Math.round(width * dpr);
      canvas.height = Math.round(height * dpr);
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);

      dots = [];
      for (let y = grid; y < height - grid / 2; y += grid) {
        for (let x = grid; x < width - grid / 2; x += grid) {
          dots.push({ ox: x, oy: y, x, y, vx: 0, vy: 0 });
        }
      }
    };

    clickTriggerRef.current = (cx?: number, cy?: number) => {
      const px = cx ?? (pointerRef.current.active ? pointerRef.current.x : width * 0.56);
      const py = cy ?? (pointerRef.current.active ? pointerRef.current.y : height * 0.44);
      pulseRef.current = { x: px, y: py, startedAt: performance.now() };
    };

    const drawFrame = (now: number, dt: number) => {
      ctx.clearRect(0, 0, width, height);
      const p = pointerRef.current;
      const pulseAge = now - pulseRef.current.startedAt;
      const pulseFrac = pulseAge >= 0 && pulseAge <= pulseMs ? pulseAge / pulseMs : -1;

      for (const dot of dots) {
        let tx = dot.ox;
        let ty = dot.oy;
        let intensity = 0;

        if (p.active) {
          const dx = dot.ox - p.x;
          const dy = dot.oy - p.y;
          const dist = Math.hypot(dx, dy);
          if (dist < influence && dist > 0.001) {
            const falloff = 1 - dist / influence;
            const push = falloff * falloff * 10;
            tx = dot.ox + (dx / dist) * push;
            ty = dot.oy + (dy / dist) * push;
            intensity = falloff;
          }
        }

        const ax = (tx - dot.x) * omega * omega;
        const ay = (ty - dot.y) * omega * omega;
        dot.vx = (dot.vx + ax * dt) * damping;
        dot.vy = (dot.vy + ay * dt) * damping;
        dot.x += dot.vx * dt;
        dot.y += dot.vy * dt;

        let pulseHit = 0;
        if (pulseFrac >= 0) {
          const waveR = pulseFrac * pulseRadius;
          const pd = Math.hypot(dot.x - pulseRef.current.x, dot.y - pulseRef.current.y);
          const ringDist = Math.abs(pd - waveR);
          if (ringDist < 26) {
            pulseHit = (1 - ringDist / 26) * (1 - pulseFrac);
          }
        }

        const radius = 1.35 + intensity * 1.1 + pulseHit * 1.4;
        if (pulseHit > 0.08) {
          ctx.fillStyle = `rgba(255, 169, 94, ${Math.min(1, 0.45 + pulseHit * 0.55)})`;
        } else {
          ctx.fillStyle = `rgba(244, 243, 240, ${0.22 + intensity * 0.68})`;
        }
        ctx.beginPath();
        ctx.arc(dot.x, dot.y, radius, 0, Math.PI * 2);
        ctx.fill();
      }

      if (pulseFrac >= 0) {
        ctx.strokeStyle = `rgba(255, 169, 94, ${(1 - pulseFrac) * 0.7})`;
        ctx.lineWidth = 1.5;
        ctx.beginPath();
        ctx.arc(pulseRef.current.x, pulseRef.current.y, pulseFrac * pulseRadius, 0, Math.PI * 2);
        ctx.stroke();
      }
    };

    const drawStatic = () => {
      if (!pointerRef.current.active) {
        pointerRef.current = { x: width * 0.56, y: height * 0.44, active: true };
      }
      drawFrame(performance.now(), 0.016);
    };

    syncSize();
    drawStatic();

    const handleResize = () => {
      syncSize();
      if (!playAllowed || !canvasOwnsPlayback) {
        drawStatic();
      }
    };

    const resizeObserver = typeof ResizeObserver !== "undefined" ? new ResizeObserver(handleResize) : null;
    resizeObserver?.observe(canvas);
    window.addEventListener("resize", handleResize);

    if (!playAllowed || !canvasOwnsPlayback) {
      return () => {
        resizeObserver?.disconnect();
        window.removeEventListener("resize", handleResize);
      };
    }

    let rafId = 0;
    let last = performance.now();
    const tick = (now: number) => {
      const dt = Math.min(0.032, Math.max(0.004, (now - last) / 1000));
      last = now;
      drawFrame(now, dt);
      rafId = requestAnimationFrame(tick);
    };
    rafId = requestAnimationFrame(tick);
    return () => {
      cancelAnimationFrame(rafId);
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
    clickTriggerRef.current(x, y);
  }

  return (
    <section
      className="vetro-obsidian border-b border-obsidian-border py-20 md:py-36"
      id="models"
    >
      <div className="mx-auto max-w-[1200px] px-4 md:px-6">
        <div className="grid gap-8 lg:grid-cols-[1fr_auto] lg:items-end">
          <div className="max-w-2xl">
            <p className="font-mono text-xs font-medium text-obsidian-cobalt">Two clear screen models</p>
            <h2 className="mt-3 font-display text-[clamp(2.25rem,5vw,4.5rem)] leading-[0.94] font-semibold tracking-[-0.045em] text-balance">
              Two ways to touch a Mac.
            </h2>
            <p className="mt-4 max-w-[62ch] text-[17px] leading-7 text-obsidian-muted">
              Switch edge to edge between Pointer and Touch. In Full view no toolbar stays in the way. In Split view the
              trackpad meets the picture with zero dead space.
            </p>
          </div>
          <Button
            className="border-obsidian-border bg-obsidian-1 text-obsidian-foreground hover:bg-obsidian-2"
            onClick={() => setPlayPref({ epochSnapshot: motionEpoch, playing: !playAllowed })}
            size="sm"
            type="button"
            variant="outline"
          >
            {playAllowed ? <Pause aria-hidden className="size-4" /> : <Play aria-hidden className="size-4" />}
            <span>{playAllowed ? "Pause physics" : "Play physics"}</span>
          </Button>
        </div>

        <Tabs
          className="mt-10"
          onValueChange={(value) => {
            if (value === "pointer" || value === "touch") {
              setMode(value);
            }
          }}
          value={mode}
        >
          <TabsList
            aria-label="Choose screen model"
            className="relative inline-flex items-center gap-1 rounded-xl border border-obsidian-border bg-obsidian-1 p-1"
          >
            <TabsIndicator className="rounded-[9px] bg-white" />
            <TabsTab
              className="relative z-10 inline-flex h-9 cursor-pointer items-center gap-2 rounded-[9px] px-4 text-sm font-medium text-obsidian-muted transition-colors data-selected:text-[#16171a]"
              value="pointer"
            >
              <MousePointer2 aria-hidden className="size-4" />
              Pointer · Space is the click
            </TabsTab>
            <TabsTab
              className="relative z-10 inline-flex h-9 cursor-pointer items-center gap-2 rounded-[9px] px-4 text-sm font-medium text-obsidian-muted transition-colors data-selected:text-[#16171a]"
              value="touch"
            >
              <Hand aria-hidden className="size-4" />
              Touch · 1-byte role probe
            </TabsTab>
          </TabsList>

          <TabsPanel className="mt-6" value="pointer">
            <div
              className="grid gap-px overflow-hidden rounded-[20px] border border-obsidian-border bg-obsidian-border lg:grid-cols-[1.15fr_0.85fr]"
              onKeyDown={(event) => {
                if (event.code === "Space" || event.key === " ") {
                  event.preventDefault();
                  fireClick();
                }
              }}
              tabIndex={0}
            >
              <div className="flex flex-col justify-between bg-obsidian-1 p-5 sm:p-6">
                <div className="relative overflow-hidden rounded-xl border border-obsidian-border bg-obsidian-0 p-4">
                  <div className="flex items-center justify-between font-mono text-[11px] text-obsidian-muted">
                    <span>Mac picture · Predicted Cursor</span>
                    <span className="tabular-nums">Clicks: {clickCount}</span>
                  </div>
                  <div className="relative mt-3 h-28 rounded-lg border border-obsidian-border bg-obsidian-1/80">
                    <div className="absolute top-3 left-3 flex items-center gap-1.5">
                      <span className="size-2 rounded-full bg-obsidian-border" />
                      <span className="size-2 rounded-full bg-obsidian-border" />
                      <span className="size-2 rounded-full bg-obsidian-border" />
                    </div>
                    <div
                      className="pointer-events-none absolute -translate-x-1/2 -translate-y-1/2 transition-transform duration-90"
                      style={{ left: `${cursorNorm.x * 100}%`, top: `${cursorNorm.y * 100}%` }}
                    >
                      <span
                        className={cn(
                          "block size-4 rounded-full border transition-all duration-180",
                          spacePressed
                            ? "scale-150 border-obsidian-copper bg-obsidian-copper/35"
                            : "border-white/70 bg-white/15",
                        )}
                      />
                    </div>
                  </div>
                </div>

                <div className="mt-4">
                  <div className="relative overflow-hidden rounded-xl border border-obsidian-border bg-[#202127]">
                    <canvas
                      aria-label="Interactive reactive dot-matrix trackpad. Move pointer to deflect dots and press Space or tap Click."
                      className="block h-[220px] w-full cursor-crosshair touch-none"
                      onPointerDown={(event) => {
                        const rect = event.currentTarget.getBoundingClientRect();
                        const x = event.clientX - rect.left;
                        const y = event.clientY - rect.top;
                        pointerRef.current = { x, y, active: true };
                        if (rect.width > 0 && rect.height > 0) {
                          setCursorNorm({
                            x: Math.max(0.08, Math.min(0.92, x / rect.width)),
                            y: Math.max(0.16, Math.min(0.84, y / rect.height)),
                          });
                        }
                        fireClick(x, y);
                      }}
                      onPointerLeave={() => {
                        pointerRef.current = { ...pointerRef.current, active: false };
                      }}
                      onPointerMove={(event) => {
                        const rect = event.currentTarget.getBoundingClientRect();
                        const x = event.clientX - rect.left;
                        const y = event.clientY - rect.top;
                        pointerRef.current = { x, y, active: true };
                        if (rect.width > 0 && rect.height > 0) {
                          setCursorNorm({
                            x: Math.max(0.08, Math.min(0.92, x / rect.width)),
                            y: Math.max(0.16, Math.min(0.84, y / rect.height)),
                          });
                        }
                      }}
                      ref={canvasRef}
                    />
                    <span className="pointer-events-none absolute top-2.5 left-3 font-mono text-[11px] text-obsidian-muted">
                      16px dot field · spring 19 rad/s · pulse 280ms
                    </span>
                  </div>

                  <div className="mt-3 flex flex-wrap items-center gap-2">
                    <Button
                      className={cn(
                        "h-11 flex-1 rounded-xl font-mono text-sm font-semibold text-white transition-colors duration-90",
                        spacePressed
                          ? "bg-copper-pressed"
                          : "bg-copper hover:bg-copper-pressed",
                      )}
                      onClick={() => fireClick()}
                      type="button"
                    >
                      Space · Click (press Space while focused)
                    </Button>
                  </div>
                </div>
              </div>

              <div className="flex flex-col justify-between bg-obsidian-1 p-6 sm:p-8">
                <div>
                  <p className="font-mono text-xs font-medium text-obsidian-copper">Copper means your hand</p>
                  <h3 className="mt-2 text-2xl leading-tight font-semibold tracking-[-0.02em]">
                    One thumb moves. The other thumb clicks Space.
                  </h3>
                  <p className="mt-3 text-base leading-7 text-obsidian-muted">
                    While one finger moves the Predicted Cursor across the reactive dot-matrix trackpad, the Space key
                    turns copper and acts as the mouse button for your other thumb. Three- and four-finger Mac swipes,
                    momentum scroll, drag lock, and 1× to 8× zoom work natively.
                  </p>
                </div>

                <dl className="mt-8 grid grid-cols-2 gap-4 border-t border-obsidian-border pt-6 font-mono text-xs">
                  <div>
                    <dt className="text-obsidian-muted">Pointer feedback</dt>
                    <dd className="mt-1 text-sm font-medium text-obsidian-foreground">Local Predicted Cursor</dd>
                  </div>
                  <div>
                    <dt className="text-obsidian-muted">Hardware input</dt>
                    <dd className="mt-1 text-sm font-medium text-obsidian-foreground">Mouse, keyboard, Pencil, gamepad</dd>
                  </div>
                </dl>
              </div>
            </div>
          </TabsPanel>

          <TabsPanel className="mt-6" value="touch">
            <div className="grid gap-px overflow-hidden rounded-[20px] border border-obsidian-border bg-obsidian-border lg:grid-cols-[1.15fr_0.85fr]">
              <div className="bg-obsidian-1 p-6 sm:p-8">
                <p className="font-mono text-xs font-medium text-obsidian-cobalt">Pick what is under your finger</p>
                <div className="mt-4 grid gap-3">
                  {TOUCH_TARGETS.map((target) => {
                    const active = touchTarget.id === target.id;
                    return (
                      <button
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
                          <p className="mt-1 text-xs text-obsidian-muted">{target.action}</p>
                        </div>
                        <span className="shrink-0 rounded-md border border-obsidian-border bg-obsidian-1 px-2.5 py-1 font-mono text-xs text-obsidian-cobalt">
                          {target.roleByte}
                        </span>
                      </button>
                    );
                  })}
                </div>
              </div>

              <div className="flex flex-col justify-between bg-obsidian-1 p-6 sm:p-8">
                <div>
                  <p className="font-mono text-xs font-medium text-obsidian-copper">{touchTarget.roleByte}</p>
                  <h3 className="mt-2 text-2xl leading-tight font-semibold tracking-[-0.02em]">{touchTarget.action}</h3>
                  <p className="mt-3 text-base leading-7 text-obsidian-muted">{touchTarget.detail}</p>
                </div>

                <dl className="mt-8 grid grid-cols-2 gap-4 border-t border-obsidian-border pt-6 font-mono text-xs">
                  <div>
                    <dt className="text-obsidian-muted">Wait ceiling</dt>
                    <dd className="mt-1 text-sm font-medium text-obsidian-foreground tabular-nums">50 ms max</dd>
                  </div>
                  <div>
                    <dt className="text-obsidian-muted">Privacy rule</dt>
                    <dd className="mt-1 text-sm font-medium text-obsidian-foreground">1 byte · 0 content</dd>
                  </div>
                </dl>
              </div>
            </div>
          </TabsPanel>
        </Tabs>
      </div>
    </section>
  );
}

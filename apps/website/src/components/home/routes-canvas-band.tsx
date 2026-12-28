"use client";

import { Cloud, Globe, Lock, Pause, Play, Wifi } from "lucide-react";
import { useEffect, useRef, useState, useSyncExternalStore } from "react";

import { PhoneFrame, ThemeScreen } from "@/components/theme-screen";
import { Button } from "@/components/ui/button";
import { Reveal } from "@/components/ui/reveal";
import {
  canvasCoordinator,
  computeViewportShare,
  resolveCanvasPlayback,
  type CanvasPlayPreference,
} from "@/lib/canvas-coordinator";
import { landingScreens } from "@/lib/landing-screens";
import { clampedBackingSize } from "@/lib/optics/constants";
import { routeCards, routesClosing } from "@/lib/page-copy";
import { useReducedMotionState } from "@/lib/use-reduced-motion";
import { cn } from "@/lib/utils";

type RouteId = "wifi" | "tailscale" | "cloudflare";

type RouteMeta = {
  readonly id: RouteId;
  readonly index: number;
  readonly label: string;
  readonly badge: string;
  readonly transport: string;
  readonly summary: string;
  readonly detail: string;
  readonly screenKey: "connectionCheck" | "tailscaleSettings" | "cloudflareAccess";
  readonly screenCaption: string;
};

const ROUTE_BY_ID: Readonly<Record<RouteId, RouteMeta>> = {
  wifi: {
    id: "wifi",
    index: 0,
    label: "Local Wi-Fi",
    badge: "Direct on your Wi-Fi",
    transport: "Wi-Fi · direct",
    summary: "At home or in the studio",
    detail: "Your phone finds the Mac and connects directly. No router ports to open.",
    screenKey: "connectionCheck",
    screenCaption: "Connection Check lists every route your iPhone or iPad can reach right now.",
  },
  tailscale: {
    id: "tailscale",
    index: 1,
    label: "Tailscale in Vetro",
    badge: "Built into both apps",
    transport: "Tailscale · direct or relayed",
    summary: "Away from home, no Tailscale app",
    detail: "Sign in with the same account on both devices. You don't need the Tailscale app.",
    screenKey: "tailscaleSettings",
    screenCaption: "Sign in to the same Tailscale account inside Vetro on Mac and iPhone or iPad.",
  },
  cloudflare: {
    id: "cloudflare",
    index: 2,
    label: "Cloudflare Tunnel",
    badge: "Control & video lanes",
    transport: "Cloudflare · control + video",
    summary: "Behind strict corporate or hotel firewalls",
    detail:
      "Use a tunnel from your own account, or a Quick Tunnel you approve on the Mac. Control and video travel separately.",
    screenKey: "cloudflareAccess",
    screenCaption: "Authenticate with a Service Token or Cloudflare Access while Noise encrypts the session end to end.",
  },
};

const ROUTES: readonly RouteMeta[] = [ROUTE_BY_ID.wifi, ROUTE_BY_ID.tailscale, ROUTE_BY_ID.cloudflare];

const ROUTES_CANVAS_ID = "routes-light-guide";

type BezierSpec = readonly [
  readonly [number, number],
  readonly [number, number],
  readonly [number, number],
  readonly [number, number],
];

const ROUTE_CURVES: Readonly<Record<RouteId, readonly { readonly curve: BezierSpec; readonly color: string; readonly count: number; readonly periodSec: number }[]>> = {
  wifi: [
    {
      curve: [[130, 82], [210, 44], [430, 44], [502, 82]],
      color: "#8AAEFF",
      count: 10,
      periodSec: 2.1,
    },
  ],
  tailscale: [
    {
      curve: [[130, 100], [250, 100], [390, 100], [502, 100]],
      color: "#8AAEFF",
      count: 11,
      periodSec: 2.2,
    },
  ],
  cloudflare: [
    {
      curve: [[130, 116], [208, 150], [432, 150], [502, 116]],
      color: "#8AAEFF",
      count: 8,
      periodSec: 2.0,
    },
    {
      curve: [[130, 125], [208, 168], [432, 168], [502, 125]],
      color: "#BFE4FF",
      count: 8,
      periodSec: 2.6,
    },
  ],
};

function evalCubicBezier(curve: BezierSpec, t: number): { readonly x: number; readonly y: number; readonly tx: number; readonly ty: number } {
  const mt = 1 - t;
  const mt2 = mt * mt;
  const t2 = t * t;
  const p0 = curve[0];
  const p1 = curve[1];
  const p2 = curve[2];
  const p3 = curve[3];
  const x = mt2 * mt * p0[0] + 3 * mt2 * t * p1[0] + 3 * mt * t2 * p2[0] + t2 * t * p3[0];
  const y = mt2 * mt * p0[1] + 3 * mt2 * t * p1[1] + 3 * mt * t2 * p2[1] + t2 * t * p3[1];
  const dx = 3 * mt2 * (p1[0] - p0[0]) + 6 * mt * t * (p2[0] - p1[0]) + 3 * t2 * (p3[0] - p2[0]);
  const dy = 3 * mt2 * (p1[1] - p0[1]) + 6 * mt * t * (p2[1] - p1[1]) + 3 * t2 * (p3[1] - p2[1]);
  const len = Math.max(1e-4, Math.hypot(dx, dy));
  return { x, y, tx: dx / len, ty: dy / len };
}

function drawRoutePhotons(
  ctx: CanvasRenderingContext2D,
  width: number,
  height: number,
  selectedRoute: RouteId,
  timeSec: number,
) {
  ctx.clearRect(0, 0, width, height);
  const sx = width / 640;
  const sy = height / 200;

  ctx.save();
  ctx.scale(sx, sy);

  const lanes = ROUTE_CURVES[selectedRoute];
  for (let laneIdx = 0; laneIdx < lanes.length; laneIdx += 1) {
    const lane = lanes[laneIdx];
    if (!lane) {
      continue;
    }
    for (let i = 0; i < lane.count; i += 1) {
      const u = (timeSec / lane.periodSec + i / lane.count + laneIdx * 0.23) % 1;
      const pt = evalCubicBezier(lane.curve, u);

      // Total-internal-reflection bounce offset inside the 4px glass rod
      const tirBounce = Math.sin(u * Math.PI * 10 + laneIdx * 1.4) * 1.25;
      const nx = -pt.ty;
      const ny = pt.tx;
      const px = pt.x + nx * tirBounce;
      const py = pt.y + ny * tirBounce;

      // Seam compression & twin-ray glint at the center 25.9 deg seam line (x ~= 320)
      const seamX = 320 - (py - 100) * 0.485;
      const seamDist = Math.abs(px - seamX);
      const seamFlash = Math.exp(-(seamDist * seamDist) / 140);

      // Taper smoothly into the glass rod ends
      const endFade = Math.min(1, u * 10, (1 - u) * 10);

      // Elongated optical packet glint (2 x 10px)
      const halfLen = 5.5 + seamFlash * 2.5;
      ctx.save();
      ctx.globalAlpha = (0.65 + seamFlash * 0.35) * endFade;
      ctx.strokeStyle = seamFlash > 0.35 ? "#FFFFFF" : lane.color;
      ctx.lineWidth = 2.1;
      ctx.lineCap = "round";
      ctx.beginPath();
      ctx.moveTo(px - pt.tx * halfLen, py - pt.ty * halfLen);
      ctx.lineTo(px + pt.tx * halfLen, py + pt.ty * halfLen);
      ctx.stroke();

      // Brief twin ice-white refraction rays at the seam boundary
      if (seamFlash > 0.25) {
        ctx.strokeStyle = `rgba(191, 228, 255, ${seamFlash * 0.72 * endFade})`;
        ctx.lineWidth = 1.1;
        ctx.beginPath();
        ctx.moveTo(px + nx * 2.4 - pt.tx * 4, py + ny * 2.4 - pt.ty * 4);
        ctx.lineTo(px + nx * 2.4 + pt.tx * 4, py + ny * 2.4 + pt.ty * 4);
        ctx.moveTo(px - nx * 2.4 - pt.tx * 4, py - ny * 2.4 - pt.ty * 4);
        ctx.lineTo(px - nx * 2.4 + pt.tx * 4, py - ny * 2.4 + pt.ty * 4);
        ctx.stroke();
      }
      ctx.restore();
    }
  }

  ctx.restore();
}

export function RoutesCanvasBand() {
  const [selectedRoute, setSelectedRoute] = useState<RouteId>("tailscale");
  const { reduced: reducedMotion, epoch: motionEpoch } = useReducedMotionState();
  const [playPref, setPlayPref] = useState<CanvasPlayPreference | null>(null);
  const playAllowed = resolveCanvasPlayback(reducedMotion, motionEpoch, playPref);

  const activeCanvas = useSyncExternalStore(
    canvasCoordinator.subscribe,
    canvasCoordinator.activeId,
    () => null,
  );
  const canvasOwnsPlayback = activeCanvas === ROUTES_CANVAS_ID;

  const canvasRef = useRef<HTMLCanvasElement>(null);
  const stageRef = useRef<HTMLDivElement>(null);

  useEffect(() => {
    const stage = stageRef.current;
    if (!stage || !playAllowed) {
      canvasCoordinator.remove(ROUTES_CANVAS_ID);
      return;
    }
    const observer = new IntersectionObserver(
      (entries) => {
        const share = entries.reduce((max, entry) => Math.max(max, computeViewportShare(entry)), 0);
        canvasCoordinator.reportVisibility(ROUTES_CANVAS_ID, share, { viewportShare: share });
      },
      { threshold: [0, 0.1, 0.25, 0.5, 0.75, 1] },
    );
    observer.observe(stage);
    return () => {
      observer.disconnect();
      canvasCoordinator.remove(ROUTES_CANVAS_ID);
    };
  }, [playAllowed]);

  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) {
      return;
    }
    const ctx = canvas.getContext("2d");
    if (!ctx) {
      return;
    }

    let width = 640;
    let height = 200;

    const syncSize = () => {
      const rect = canvas.getBoundingClientRect();
      width = Math.max(1, Math.round(rect.width || 640));
      height = Math.max(1, Math.round(rect.height || 200));
      const backing = clampedBackingSize(width, height, window.devicePixelRatio || 1);
      canvas.width = backing.width;
      canvas.height = backing.height;
      ctx.setTransform(backing.scale, 0, 0, backing.scale, 0, 0);
    };

    syncSize();
    drawRoutePhotons(ctx, width, height, selectedRoute, 0.45);

    const handleResize = () => {
      syncSize();
      if (!playAllowed || !canvasOwnsPlayback) {
        drawRoutePhotons(ctx, width, height, selectedRoute, 0.45);
      }
    };
    const resizeObserver = typeof ResizeObserver !== "undefined" ? new ResizeObserver(handleResize) : null;
    resizeObserver?.observe(canvas);

    if (!playAllowed || !canvasOwnsPlayback) {
      return () => {
        resizeObserver?.disconnect();
      };
    }

    let rafId = 0;
    const start = performance.now();
    const tick = (now: number) => {
      if (!document.hidden) {
        drawRoutePhotons(ctx, width, height, selectedRoute, (now - start) / 1000);
      }
      rafId = requestAnimationFrame(tick);
    };
    rafId = requestAnimationFrame(tick);

    return () => {
      cancelAnimationFrame(rafId);
      resizeObserver?.disconnect();
    };
  }, [canvasOwnsPlayback, playAllowed, selectedRoute]);

  const activeMeta: RouteMeta = ROUTE_BY_ID[selectedRoute];
  const activeScreen = landingScreens[activeMeta.screenKey];

  return (
    <section className="vetro-obsidian border-b border-obsidian-border py-14 md:py-20" id="routes">
      <div className="mx-auto max-w-[1200px] px-4 md:px-6">
        <Reveal>
          <div className="flex flex-wrap items-end justify-between gap-6">
            <div className="max-w-2xl">
              <p className="font-mono text-xs font-medium text-obsidian-cobalt">How requests reach you away from home</p>
              <h2 className="mt-2.5 font-display text-[clamp(1.9rem,3.8vw,3.15rem)] leading-[0.98] font-semibold tracking-[-0.04em] text-balance">
                Three ways to your Mac. No Vetro servers in between.
              </h2>
              <p className="mt-3 max-w-[58ch] text-base leading-7 text-obsidian-muted">
                Approvals, your screen and every keystroke travel in one end-to-end encrypted session. Use Wi-Fi at
                home. Away, use the Tailscale built into Vetro or your own Cloudflare Tunnel.
              </p>
            </div>
            <Button
              className="h-9 border-obsidian-border bg-obsidian-1 text-xs text-obsidian-muted hover:bg-obsidian-2 hover:text-obsidian-foreground"
              onClick={() => setPlayPref({ epochSnapshot: motionEpoch, playing: !playAllowed })}
              size="sm"
              type="button"
              variant="outline"
            >
              {playAllowed ? <Pause aria-hidden className="size-3.5" /> : <Play aria-hidden className="size-3.5" />}
              <span>{playAllowed ? "Pause routes" : "Play routes"}</span>
            </Button>
          </div>
        </Reveal>

        <div className="mt-9 grid gap-6 lg:grid-cols-[1.25fr_0.75fr] lg:items-stretch">
          {/* Left: Optical Glass Light-Guide Topology & Route Selector Cards */}
          <div className="flex flex-col justify-between overflow-hidden rounded-[20px] border border-obsidian-border bg-obsidian-1">
            <div className="p-5 sm:p-6">
              <div className="flex flex-wrap items-center justify-between gap-2 border-b border-obsidian-border pb-4">
                <span className="inline-flex items-center gap-2 font-mono text-xs text-obsidian-foreground">
                  <Lock aria-hidden className="size-3.5 text-obsidian-cobalt" />
                  Noise · Apple CryptoKit · End to end
                </span>
                <span className="font-mono text-xs text-obsidian-cobalt" role="status">
                  {activeMeta.label} · {activeMeta.transport}
                </span>
              </div>

              {/* Optical Light-Guide Stage: permanent SVG glass rods + coordinated photon canvas */}
              <div
                className="relative mt-5 overflow-hidden rounded-xl border border-obsidian-border bg-obsidian-0 px-3 py-5 sm:px-5"
                ref={stageRef}
              >
                <div className="relative aspect-[640/200] w-full">
                  <svg
                    aria-label={`Encrypted optical light-guide diagram. Active route is ${activeMeta.label} using ${activeMeta.transport}.`}
                    className="block size-full"
                    role="img"
                    viewBox="0 0 640 200"
                  >
                    <defs>
                      <linearGradient id="vetro-route-prism" x1="0%" x2="0%" y1="0%" y2="100%">
                        <stop offset="0%" stopColor="#2F6FE4" />
                        <stop offset="52%" stopColor="#BFE4FF" />
                        <stop offset="100%" stopColor="#FFA95E" />
                      </linearGradient>
                      <linearGradient id="vetro-rod-cobalt" x1="0%" x2="100%" y1="0%" y2="0%">
                        <stop offset="0%" stopColor="#2F6FE4" stopOpacity="0.45" />
                        <stop offset="50%" stopColor="#8AAEFF" stopOpacity="0.9" />
                        <stop offset="100%" stopColor="#BFE4FF" stopOpacity="0.65" />
                      </linearGradient>
                      <linearGradient id="vetro-rod-ice" x1="0%" x2="100%" y1="0%" y2="0%">
                        <stop offset="0%" stopColor="#8AAEFF" stopOpacity="0.45" />
                        <stop offset="50%" stopColor="#BFE4FF" stopOpacity="0.95" />
                        <stop offset="100%" stopColor="#FFFFFF" stopOpacity="0.7" />
                      </linearGradient>
                    </defs>

                    {/* 25.9 deg optical seam hairline (device-to-device boundary, never implies encryption starts midway) */}
                    <line
                      stroke="url(#vetro-route-prism)"
                      strokeOpacity="0.32"
                      strokeWidth="1"
                      x1="364"
                      x2="276"
                      y1="10"
                      y2="190"
                    />

                    {/* Glass Light-Guide Rod 1: Wi-Fi (top arc) */}
                    <path
                      d="M 130 82 C 210 44, 430 44, 502 82"
                      fill="none"
                      stroke={selectedRoute === "wifi" ? "rgba(138,174,255,0.22)" : "rgba(41,43,50,0.45)"}
                      strokeLinecap="round"
                      strokeWidth={selectedRoute === "wifi" ? 8 : 5}
                    />
                    <path
                      d="M 130 82 C 210 44, 430 44, 502 82"
                      fill="none"
                      stroke={selectedRoute === "wifi" ? "url(#vetro-rod-cobalt)" : "#292b32"}
                      strokeLinecap="round"
                      strokeWidth={selectedRoute === "wifi" ? 2 : 1.1}
                    />

                    {/* Glass Light-Guide Rod 2: Tailscale (middle direct conduit) */}
                    <path
                      d="M 130 100 L 502 100"
                      fill="none"
                      stroke={selectedRoute === "tailscale" ? "rgba(138,174,255,0.22)" : "rgba(41,43,50,0.45)"}
                      strokeLinecap="round"
                      strokeWidth={selectedRoute === "tailscale" ? 8 : 5}
                    />
                    <path
                      d="M 130 100 L 502 100"
                      fill="none"
                      stroke={selectedRoute === "tailscale" ? "url(#vetro-rod-cobalt)" : "#292b32"}
                      strokeLinecap="round"
                      strokeWidth={selectedRoute === "tailscale" ? 2 : 1.1}
                    />

                    {/* Glass Light-Guide Rods 3a + 3b: Cloudflare dual lanes (Cobalt control + Ice video — zero decorative copper) */}
                    <path
                      d="M 130 116 C 208 150, 432 150, 502 116"
                      fill="none"
                      stroke={selectedRoute === "cloudflare" ? "rgba(138,174,255,0.2)" : "rgba(41,43,50,0.4)"}
                      strokeLinecap="round"
                      strokeWidth={selectedRoute === "cloudflare" ? 6.5 : 4}
                    />
                    <path
                      d="M 130 116 C 208 150, 432 150, 502 116"
                      fill="none"
                      stroke={selectedRoute === "cloudflare" ? "url(#vetro-rod-cobalt)" : "#292b32"}
                      strokeLinecap="round"
                      strokeWidth={selectedRoute === "cloudflare" ? 1.8 : 1.1}
                    />
                    <path
                      d="M 130 125 C 208 168, 432 168, 502 125"
                      fill="none"
                      stroke={selectedRoute === "cloudflare" ? "rgba(191,228,255,0.22)" : "rgba(41,43,50,0.35)"}
                      strokeLinecap="round"
                      strokeWidth={selectedRoute === "cloudflare" ? 6.5 : 4}
                    />
                    <path
                      d="M 130 125 C 208 168, 432 168, 502 125"
                      fill="none"
                      stroke={selectedRoute === "cloudflare" ? "url(#vetro-rod-ice)" : "#292b32"}
                      strokeLinecap="round"
                      strokeWidth={selectedRoute === "cloudflare" ? 1.8 : 1.0}
                    />

                    {/* Endpoint: Solid Mac pane */}
                    <rect
                      fill="#16181E"
                      height="68"
                      rx="12"
                      stroke="#2F333C"
                      strokeWidth="1.2"
                      width="116"
                      x="14"
                      y="66"
                    />
                    <line stroke="#8AAEFF" strokeOpacity="0.55" strokeWidth="1.5" x1="129" x2="129" y1="74" y2="126" />
                    <text fill="#f5f4f1" fontFamily="ui-monospace,monospace" fontSize="12" fontWeight="600" x="30" y="96">
                      Your Mac
                    </text>
                    <text fill="#a3a7b0" fontFamily="ui-monospace,monospace" fontSize="10" x="30" y="114">
                      Vetro for Mac
                    </text>

                    {/* Endpoint: Clear refractive iPhone / iPad glass pane */}
                    <rect
                      fill="#12151C"
                      height="68"
                      rx="12"
                      stroke="rgba(138,174,255,0.35)"
                      strokeWidth="1.2"
                      width="124"
                      x="502"
                      y="66"
                    />
                    <line stroke="url(#vetro-route-prism)" strokeWidth="2" x1="503" x2="503" y1="74" y2="126" />
                    <text fill="#f5f4f1" fontFamily="ui-monospace,monospace" fontSize="12" fontWeight="600" x="518" y="96">
                      iPhone / iPad
                    </text>
                    <text fill="#a3a7b0" fontFamily="ui-monospace,monospace" fontSize="10" x="518" y="114">
                      Vetro
                    </text>
                  </svg>

                  {/* Coordinated optical photon overlay (behind label pills) */}
                  <canvas
                    aria-hidden="true"
                    className="pointer-events-none absolute inset-0 size-full"
                    ref={canvasRef}
                  />

                  {/* Solid high-contrast route label pills (>= 7:1 contrast on Obsidian #08090B) */}
                  <svg
                    aria-hidden="true"
                    className="pointer-events-none absolute inset-0 size-full"
                    viewBox="0 0 640 200"
                  >
                    <rect fill="#08090B" fillOpacity="0.92" height="18" rx="9" width="116" x="262" y="16" />
                    <text
                      fill={selectedRoute === "wifi" ? "#f5f4f1" : "#a3a7b0"}
                      fontFamily="ui-monospace,monospace"
                      fontSize="10"
                      fontWeight={selectedRoute === "wifi" ? "600" : "500"}
                      textAnchor="middle"
                      x="320"
                      y="28.5"
                    >
                      Wi-Fi · direct
                    </text>

                    <rect fill="#08090B" fillOpacity="0.92" height="18" rx="9" width="194" x="223" y="108" />
                    <text
                      fill={selectedRoute === "tailscale" ? "#f5f4f1" : "#a3a7b0"}
                      fontFamily="ui-monospace,monospace"
                      fontSize="10"
                      fontWeight={selectedRoute === "tailscale" ? "600" : "500"}
                      textAnchor="middle"
                      x="320"
                      y="120.5"
                    >
                      Tailscale · direct or relayed
                    </text>

                    <rect fill="#08090B" fillOpacity="0.92" height="18" rx="9" width="198" x="221" y="172" />
                    <text
                      fill={selectedRoute === "cloudflare" ? "#bfe4ff" : "#a3a7b0"}
                      fontFamily="ui-monospace,monospace"
                      fontSize="10"
                      fontWeight={selectedRoute === "cloudflare" ? "600" : "500"}
                      textAnchor="middle"
                      x="320"
                      y="184.5"
                    >
                      Cloudflare · control + video
                    </text>
                  </svg>
                </div>
              </div>

              {/* Top-aligned Route Selector Cards */}
              <div className="mt-4 grid gap-2.5 sm:grid-cols-3">
                {ROUTES.map((route) => {
                  const active = route.id === selectedRoute;
                  const cardTitle = routeCards[route.index]?.title ?? route.label;
                  const Icon = route.id === "wifi" ? Wifi : route.id === "tailscale" ? Globe : Cloud;
                  return (
                    <button
                      aria-pressed={active}
                      className={cn(
                        "flex cursor-pointer flex-col justify-start rounded-xl border p-4 text-left transition-colors duration-180",
                        active
                          ? "border-obsidian-cobalt bg-obsidian-2 text-obsidian-foreground"
                          : "border-obsidian-border bg-obsidian-0 text-obsidian-muted hover:border-white/25 hover:text-obsidian-foreground",
                      )}
                      key={route.id}
                      onClick={() => setSelectedRoute(route.id)}
                      type="button"
                    >
                      <div className="flex w-full items-center justify-between gap-2">
                        <Icon
                          aria-hidden
                          className={cn("size-4", active ? "text-obsidian-cobalt" : "text-obsidian-muted")}
                        />
                        <span className="font-mono text-[10px] text-obsidian-muted">0{route.index + 1}</span>
                      </div>
                      <p className="mt-2.5 text-sm font-semibold text-obsidian-foreground">{cardTitle}</p>
                      <p className="mt-1 font-mono text-[11px] text-obsidian-cobalt">{route.badge}</p>
                      <p className="mt-2.5 text-xs leading-5 text-obsidian-muted">{route.detail}</p>
                    </button>
                  );
                })}
              </div>
            </div>

            <p className="border-t border-obsidian-border bg-obsidian-0/60 px-5 py-3.5 text-xs leading-5 text-obsidian-muted sm:px-6">
              {routesClosing} An active remote session stays on its route when Wi-Fi returns; reconnect to switch back
              to local Wi-Fi.
            </p>
          </div>

          {/* Right: Synced Real iPhone Screenshot */}
          <figure className="flex flex-col items-center justify-between rounded-[20px] border border-obsidian-border bg-obsidian-1 p-6">
            <div className="w-full text-left">
              <p className="font-mono text-xs font-medium text-obsidian-cobalt">{activeMeta.label}</p>
              <p className="mt-1 text-sm font-medium text-obsidian-foreground">{activeMeta.summary}</p>
            </div>
            <div className="my-5">
              <PhoneFrame className="w-[14rem] sm:w-[15rem]">
                <ThemeScreen
                  alt={activeScreen.alt}
                  darkSrc={activeScreen.darkSrc}
                  forceTheme="dark"
                  height={activeScreen.height}
                  lightSrc={activeScreen.lightSrc}
                  sizes="(min-width: 640px) 240px, 224px"
                  width={activeScreen.width}
                />
              </PhoneFrame>
            </div>
            <figcaption className="text-center text-xs leading-5 text-obsidian-muted">
              {activeMeta.screenCaption}
            </figcaption>
          </figure>
        </div>
      </div>
    </section>
  );
}

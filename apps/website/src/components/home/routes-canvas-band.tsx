"use client";

import { Activity, Pause, Play, WifiOff } from "lucide-react";
import { useEffect, useRef, useState, useSyncExternalStore } from "react";

import { PhoneFrame, ThemeScreen } from "@/components/theme-screen";
import { Button } from "@/components/ui/button";
import {
  canvasCoordinator,
  resolveCanvasPlayback,
  type CanvasPlayPreference,
} from "@/lib/canvas-coordinator";
import { routeCards, routeScreens, routesClosing } from "@/lib/page-copy";
import { useReducedMotionState } from "@/lib/use-reduced-motion";
import { cn } from "@/lib/utils";

type RouteId = "wifi" | "tailscale" | "cloudflare";

type RouteMeta = {
  readonly id: RouteId;
  readonly label: string;
  readonly transport: string;
  readonly latency: string;
  readonly detail: string;
};

const ROUTE_BY_ID: Readonly<Record<RouteId, RouteMeta>> = {
  wifi: {
    id: "wifi",
    label: "1. Local Wi-Fi",
    transport: "Direct QUIC",
    latency: "< 25 ms p95",
    detail: "Bonjour discovery on your own network. Zero router ports.",
  },
  tailscale: {
    id: "tailscale",
    label: "2. Tailscale in Vetro",
    transport: "Direct QUIC",
    latency: "Peer-to-peer",
    detail: "Built into both apps. Sign in once — no Tailscale app required.",
  },
  cloudflare: {
    id: "cloudflare",
    label: "3. Cloudflare Tunnel",
    transport: "Dual-WSS (/control + /media)",
    latency: "Isolated lanes",
    detail: "Your own Named or Quick Tunnel. Clicks never queue behind video.",
  },
};

const ROUTES: readonly RouteMeta[] = [ROUTE_BY_ID.wifi, ROUTE_BY_ID.tailscale, ROUTE_BY_ID.cloudflare];
const CANVAS_ID = "routes-failover";

export function RoutesCanvasBand() {
  const canvasRef = useRef<HTMLCanvasElement>(null);
  const [wifiUp, setWifiUp] = useState(true);
  const [tailscaleUp, setTailscaleUp] = useState(true);
  const [videoBurst, setVideoBurst] = useState(false);
  const { reduced: reducedMotion, epoch: motionEpoch } = useReducedMotionState();
  const [playPref, setPlayPref] = useState<CanvasPlayPreference | null>(null);
  const playAllowed = resolveCanvasPlayback(reducedMotion, motionEpoch, playPref);

  const activeCanvas = useSyncExternalStore(
    canvasCoordinator.subscribe,
    canvasCoordinator.activeId,
    () => null,
  );
  const canvasOwnsPlayback = activeCanvas === CANVAS_ID;

  const activeRoute: RouteId = wifiUp ? "wifi" : tailscaleUp ? "tailscale" : "cloudflare";
  const activeMeta: RouteMeta = ROUTE_BY_ID[activeRoute];

  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) {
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
  }, []);

  useEffect(() => {
    const canvas = canvasRef.current;
    if (!canvas) {
      return;
    }
    const ctx = canvas.getContext("2d");
    if (!ctx) {
      return;
    }

    let width = 720;
    let height = 210;

    const syncSize = () => {
      const dpr = Math.min(window.devicePixelRatio || 1, 2);
      width = Math.max(1, Math.round(canvas.clientWidth || 720));
      height = Math.max(1, Math.round(canvas.clientHeight || 210));
      canvas.width = Math.round(width * dpr);
      canvas.height = Math.round(height * dpr);
      ctx.setTransform(dpr, 0, 0, dpr, 0, 0);
    };

    const draw = (t: number) => {
      ctx.clearRect(0, 0, width, height);

      const leftX = 64;
      const seamLeft = width * 0.47;
      const seamRight = width * 0.53;
      const rightX = width - 64;
      const laneYs = [54, 110, 166];

      ctx.fillStyle = "rgba(47, 111, 228, 0.08)";
      ctx.fillRect(seamLeft, 18, seamRight - seamLeft, height - 36);
      ctx.strokeStyle = "rgba(138, 174, 255, 0.45)";
      ctx.lineWidth = 1;
      ctx.beginPath();
      ctx.moveTo(seamLeft, 18);
      ctx.lineTo(seamLeft, height - 18);
      ctx.moveTo(seamRight, 18);
      ctx.lineTo(seamRight, height - 18);
      ctx.stroke();

      ctx.fillStyle = "#8aaeff";
      ctx.font = "500 11px ui-monospace, SFMono-Regular, Menlo, monospace";
      ctx.textAlign = "center";
      ctx.fillText("Noise_IK", width * 0.5, 13);

      ROUTES.forEach((route, index) => {
        const y = laneYs[index] ?? 110;
        const isActive = route.id === activeRoute;
        const isDown = (route.id === "wifi" && !wifiUp) || (route.id === "tailscale" && !tailscaleUp);

        ctx.strokeStyle = isActive ? "#8aaeff" : isDown ? "rgba(255, 127, 117, 0.35)" : "#292b32";
        ctx.lineWidth = isActive ? 2 : 1;
        ctx.setLineDash(isDown ? [4, 5] : []);
        ctx.beginPath();
        ctx.moveTo(leftX, y);
        ctx.lineTo(rightX, y);
        ctx.stroke();
        ctx.setLineDash([]);

        if (route.id === "cloudflare") {
          ctx.strokeStyle = isActive ? "rgba(255, 169, 94, 0.75)" : "#292b32";
          ctx.lineWidth = isActive ? 1.5 : 1;
          ctx.beginPath();
          ctx.moveTo(leftX, y + 18);
          ctx.lineTo(rightX, y + 18);
          ctx.stroke();
        }
      });

      const activeIndex = ROUTES.findIndex((r) => r.id === activeRoute);
      const y = laneYs[activeIndex] ?? 54;
      const glyphs = ["⌘", "K", "↗", "✓", "↵"];

      for (let i = 0; i < 5; i += 1) {
        const speed = activeRoute === "cloudflare" && videoBurst ? 0.24 : 0.38;
        const progress = ((t * speed + i * 0.2) % 1 + 1) % 1;
        const x = leftX + (rightX - leftX) * progress;
        const encrypted = x > seamLeft && x < rightX - 36;

        if (encrypted) {
          ctx.fillStyle = "#8aaeff";
          ctx.beginPath();
          ctx.arc(x, y, 4, 0, Math.PI * 2);
          ctx.fill();
        } else {
          ctx.fillStyle = "#f5f4f1";
          ctx.font = "600 12px ui-monospace, SFMono-Regular, Menlo, monospace";
          ctx.textAlign = "center";
          ctx.fillText(glyphs[i % glyphs.length] ?? "K", x, y + 4);
        }
      }

      if (activeRoute === "cloudflare") {
        const ctrlY = y + 18;
        for (let i = 0; i < 3; i += 1) {
          const progress = ((t * 0.62 + i * 0.33) % 1 + 1) % 1;
          const x = leftX + (rightX - leftX) * progress;
          ctx.fillStyle = "#ffa95e";
          ctx.beginPath();
          ctx.arc(x, ctrlY, 3.5, 0, Math.PI * 2);
          ctx.fill();
        }
      }

      ctx.fillStyle = "#f5f4f1";
      ctx.font = "600 12px ui-monospace, SFMono-Regular, Menlo, monospace";
      ctx.textAlign = "left";
      ctx.fillText("MAC", 16, 114);
      ctx.textAlign = "right";
      ctx.fillText("iOS", width - 16, 114);
    };

    syncSize();
    draw(0.42);

    const handleResize = () => {
      syncSize();
      if (!playAllowed || !canvasOwnsPlayback) {
        draw(0.42);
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
    const start = performance.now();
    const tick = (now: number) => {
      draw((now - start) / 1000);
      rafId = requestAnimationFrame(tick);
    };
    rafId = requestAnimationFrame(tick);
    return () => {
      cancelAnimationFrame(rafId);
      resizeObserver?.disconnect();
      window.removeEventListener("resize", handleResize);
    };
  }, [activeRoute, canvasOwnsPlayback, playAllowed, tailscaleUp, videoBurst, wifiUp]);

  return (
    <section
      className="vetro-obsidian border-b border-obsidian-border py-20 md:py-36"
      id="routes"
    >
      <div className="mx-auto max-w-[1200px] px-4 md:px-6">
        <div className="grid gap-8 lg:grid-cols-[1fr_auto] lg:items-end">
          <div className="max-w-2xl">
            <p className="font-mono text-xs font-medium text-obsidian-cobalt">End-to-end encrypted failover</p>
            <h2 className="mt-3 font-display text-[clamp(2.25rem,5vw,4.5rem)] leading-[0.94] font-semibold tracking-[-0.045em]">
              Three routes. Zero Vetro servers.
            </h2>
            <p className="mt-4 max-w-[62ch] text-[17px] leading-7 text-obsidian-muted">
              Every frame and keystroke is encrypted with Noise on Apple CryptoKit before it leaves your Mac, on every
              route. Cut a network below to watch failover keep your session moving.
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
            <span>{playAllowed ? "Pause routes" : "Play routes"}</span>
          </Button>
        </div>

        <div className="mt-10 overflow-hidden rounded-[20px] border border-obsidian-border bg-obsidian-1">
          <div className="flex flex-wrap items-center justify-between gap-3 border-b border-obsidian-border px-5 py-4">
            <div className="flex flex-wrap items-center gap-2">
              <Button
                className={cn(
                  "h-9 rounded-lg font-mono text-xs",
                  wifiUp
                    ? "border-obsidian-border bg-obsidian-2 text-obsidian-foreground hover:bg-obsidian-border"
                    : "bg-copper text-white hover:bg-copper-pressed",
                )}
                onClick={() => setWifiUp((prev) => !prev)}
                size="sm"
                type="button"
                variant="outline"
              >
                <WifiOff aria-hidden className="size-3.5" />
                {wifiUp ? "Cut Local Wi-Fi" : "Restore Local Wi-Fi"}
              </Button>
              <Button
                className={cn(
                  "h-9 rounded-lg font-mono text-xs",
                  tailscaleUp
                    ? "border-obsidian-border bg-obsidian-2 text-obsidian-foreground hover:bg-obsidian-border"
                    : "bg-copper text-white hover:bg-copper-pressed",
                )}
                onClick={() => setTailscaleUp((prev) => !prev)}
                size="sm"
                type="button"
                variant="outline"
              >
                <WifiOff aria-hidden className="size-3.5" />
                {tailscaleUp ? "Cut Tailscale" : "Restore Tailscale"}
              </Button>
              <Button
                className={cn(
                  "h-9 rounded-lg font-mono text-xs",
                  videoBurst
                    ? "bg-cobalt text-white hover:bg-cobalt-pressed"
                    : "border-obsidian-border bg-obsidian-2 text-obsidian-foreground hover:bg-obsidian-border",
                )}
                onClick={() => {
                  setWifiUp(false);
                  setTailscaleUp(false);
                  setVideoBurst((prev) => !prev);
                }}
                size="sm"
                type="button"
                variant="outline"
              >
                <Activity aria-hidden className="size-3.5" />
                {videoBurst ? "Video congested (control clear)" : "Congest tunnel video"}
              </Button>
            </div>
            <p className="font-mono text-xs text-obsidian-cobalt" role="status">
              Active: {activeMeta.label} · {activeMeta.transport}
            </p>
          </div>

          <div className="p-4 sm:p-6">
            <canvas
              aria-label={`Encrypted failover diagram. Active route is ${activeMeta.label} over ${activeMeta.transport}. Glyphs encrypt to ciphertext dots inside the Noise seam.`}
              className="block h-[210px] w-full"
              ref={canvasRef}
            />
            <div className="mt-4 grid gap-px overflow-hidden rounded-xl border border-obsidian-border bg-obsidian-border md:grid-cols-3">
              {ROUTES.map((route, idx) => {
                const isActive = route.id === activeRoute;
                const card = routeCards[idx];
                return (
                  <div
                    className={cn("p-4 transition-colors", isActive ? "bg-obsidian-2" : "bg-obsidian-0")}
                    key={route.id}
                  >
                    <div className="flex items-center justify-between gap-2 font-mono text-xs">
                      <span className={isActive ? "text-obsidian-cobalt" : "text-obsidian-muted"}>{route.label}</span>
                      <span className="text-obsidian-muted">{route.latency}</span>
                    </div>
                    <p className="mt-2 text-sm font-semibold text-obsidian-foreground">{card?.title ?? route.label}</p>
                    <p className="mt-1 text-xs leading-5 text-obsidian-muted">{route.detail}</p>
                  </div>
                );
              })}
            </div>
          </div>
        </div>

        <p className="mt-6 max-w-3xl text-sm leading-6 text-obsidian-muted">{routesClosing}</p>

        <div className="mt-12 grid gap-6 md:grid-cols-2">
          {routeScreens.map((screen) => (
            <figure
              className="flex flex-col items-center rounded-[20px] border border-obsidian-border bg-obsidian-1 p-6 sm:p-8"
              key={screen.id}
            >
              <PhoneFrame className="w-[15rem] sm:w-[16.5rem]">
                <ThemeScreen
                  alt={screen.alt}
                  darkSrc={screen.darkSrc}
                  height={screen.height}
                  lightSrc={screen.lightSrc}
                  sizes="(min-width: 640px) 264px, 240px"
                  width={screen.width}
                />
              </PhoneFrame>
              <figcaption className="mt-5 max-w-md text-center text-sm leading-6 text-obsidian-muted">
                {screen.caption}
              </figcaption>
            </figure>
          ))}
        </div>
      </div>
    </section>
  );
}

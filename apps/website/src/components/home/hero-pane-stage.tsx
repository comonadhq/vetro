"use client";

import { MoveHorizontal } from "lucide-react";
import { useEffect, useRef, useState } from "react";

import { HeroClip } from "@/components/home/hero-clip";
import { Button } from "@/components/ui/button";
import { clipNote } from "@/lib/hero-clip";

const PRESETS = [
  { id: "split", label: "50 / 50 pane", value: 52 },
  { id: "mac", label: "Mac solid", value: 82 },
  { id: "phone", label: "Through the pane", value: 24 },
] as const;

export function HeroPaneStage() {
  const stageRef = useRef<HTMLDivElement>(null);
  const [panePct, setPanePct] = useState(52);
  const [dragging, setDragging] = useState(false);

  useEffect(() => {
    if (!dragging) {
      return;
    }
    const handleMove = (event: PointerEvent) => {
      const box = stageRef.current?.getBoundingClientRect();
      if (!box || box.width <= 0) {
        return;
      }
      const next = ((event.clientX - box.left) / box.width) * 100;
      setPanePct(Math.max(18, Math.min(86, Math.round(next))));
    };
    const handleEnd = () => setDragging(false);
    window.addEventListener("pointermove", handleMove);
    window.addEventListener("pointerup", handleEnd);
    window.addEventListener("pointercancel", handleEnd);
    window.addEventListener("blur", handleEnd);
    return () => {
      window.removeEventListener("pointermove", handleMove);
      window.removeEventListener("pointerup", handleEnd);
      window.removeEventListener("pointercancel", handleEnd);
      window.removeEventListener("blur", handleEnd);
    };
  }, [dragging]);

  const shiftPx = Math.round(((100 - panePct) / 100) * 10 * 0.157 * 16);

  return (
    <div className="mx-auto mt-10 max-w-5xl md:mt-14">
      <div
        className="vetro-hero-shadow relative overflow-hidden rounded-[22px] border border-border bg-obsidian-0 p-1.5 sm:p-2"
        ref={stageRef}
      >
        <div aria-hidden className="vetro-edge-prism pointer-events-none absolute inset-x-0 top-0 h-[2px]" />

        <div className="relative overflow-hidden rounded-[16px]">
          <HeroClip />

          <div
            aria-hidden
            className="pointer-events-none absolute inset-y-0 right-0 z-10 overflow-hidden transition-[width] duration-420 ease-[cubic-bezier(0.16,1,0.3,1)] motion-reduce:transition-none"
            style={{
              width: `${100 - panePct}%`,
              transitionDuration: dragging ? "0ms" : "420ms",
            }}
          >
            <div
              className="absolute inset-0 border-l-2 border-transparent"
              style={{
                background:
                  "linear-gradient(64deg, rgb(47 111 228 / 0.10) 0%, rgb(191 228 255 / 0.05) 50%, rgb(255 169 94 / 0.10) 100%)",
                transform: `translateX(${shiftPx}px)`,
              }}
            />
            <div
              className="vetro-edge-prism absolute inset-y-0 left-0 w-[2px]"
              style={{ opacity: 0.9 }}
            />
            <div className="absolute top-3 right-3 hidden rounded-md border border-obsidian-border bg-obsidian-0/90 px-2.5 py-1 font-mono text-[11px] text-obsidian-foreground sm:block">
              n = 1.47 · Noise_IK · +{shiftPx}px shift
            </div>
          </div>

          <button
            aria-label="Drag the refractive right pane across the screen"
            aria-valuemax={86}
            aria-valuemin={18}
            aria-valuenow={panePct}
            className="absolute top-1/2 z-20 hidden size-10 -translate-x-1/2 -translate-y-1/2 cursor-ew-resize items-center justify-center rounded-full border border-white/30 bg-obsidian-0/95 text-white transition-transform hover:scale-105 focus-visible:outline-2 focus-visible:outline-obsidian-cobalt sm:inline-flex"
            onKeyDown={(event) => {
              if (event.key === "ArrowLeft") {
                event.preventDefault();
                setPanePct((prev) => Math.max(18, prev - 6));
              } else if (event.key === "ArrowRight") {
                event.preventDefault();
                setPanePct((prev) => Math.min(86, prev + 6));
              }
            }}
            onLostPointerCapture={() => setDragging(false)}
            onPointerDown={(event) => {
              try {
                event.currentTarget.setPointerCapture(event.pointerId);
              } catch {
                // Ignore if synthetic pointer events cannot be captured.
              }
              setDragging(true);
            }}
            role="slider"
            style={{ left: `${panePct}%` }}
            type="button"
          >
            <MoveHorizontal aria-hidden className="size-4" />
          </button>
        </div>

        <div className="mt-2 flex flex-wrap items-center justify-between gap-2 px-2 py-1 text-xs text-obsidian-muted">
          <div className="flex flex-wrap items-center gap-3 font-mono text-[11px]">
            <span className="inline-flex items-center gap-1.5 text-obsidian-foreground">
              <span aria-hidden className="size-2 rounded-full bg-cobalt" />
              Left pane: Mac solid
            </span>
            <span aria-hidden className="text-obsidian-border">|</span>
            <span className="inline-flex items-center gap-1.5 text-obsidian-copper">
              Right pane: iPhone / iPad lens
            </span>
          </div>
          <div className="flex items-center gap-1">
            {PRESETS.map((preset) => (
              <Button
                className={
                  Math.abs(panePct - preset.value) <= 6
                    ? "h-7 rounded-md bg-white px-2.5 font-mono text-[11px] text-[#16171a] hover:bg-white/90"
                    : "h-7 rounded-md bg-transparent px-2.5 font-mono text-[11px] text-obsidian-muted hover:bg-obsidian-2 hover:text-obsidian-foreground"
                }
                key={preset.id}
                onClick={() => setPanePct(preset.value)}
                size="sm"
                type="button"
                variant="ghost"
              >
                {preset.label}
              </Button>
            ))}
          </div>
        </div>
      </div>
      <p className="mt-3 text-center text-xs text-muted-foreground">{clipNote}</p>
    </div>
  );
}

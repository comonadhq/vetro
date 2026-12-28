"use client";

import { BookOpen, Film, Laptop, Maximize2, Pause, Play, Smartphone } from "lucide-react";
import Image from "next/image";
import { useTheme } from "next-themes";
import { Fragment, useEffect, useRef, useState } from "react";

import { HeroClip } from "@/components/home/hero-clip";
import { useHeroMotionPaused, useHeroSceneController } from "@/components/home/hero-scene-provider";
import { clipLooks, clipPoster, narrowClipQuery, wideClipQuery } from "@/lib/hero-clip";
import type { HeroPostureKey } from "@/lib/optics/hero-particles";
import { useReducedMotion } from "@/lib/use-reduced-motion";
import { cn } from "@/lib/utils";
import type { UnfoldDeviceElement, UnfoldPosture } from "@/lib/vendor/unfold-duo";

type DuoPresetId = HeroPostureKey;

type DuoPreset = {
  readonly id: DuoPresetId;
  readonly label: string;
  readonly posture: UnfoldPosture;
  readonly status: string;
  readonly icon: typeof Smartphone;
};

const APPROVAL_STILL_ALT =
  "iPhone showing a Vetro approval request from Mac mini to run swift test --filter PlantTests with Approve with Face ID and Deny buttons";

const DUO_PRESET_BY_ID: Readonly<Record<DuoPresetId, DuoPreset>> = {
  closed: {
    id: "closed",
    label: "Approval",
    posture: "closed",
    status: "Closed cover · Mac mini asks to run a command",
    icon: Smartphone,
  },
  "landscape-ajar": {
    id: "landscape-ajar",
    label: "Half-open V",
    posture: "landscape-ajar",
    status: "Half-open · Unfold to step straight into your Mac",
    icon: BookOpen,
  },
  laptop: {
    id: "laptop",
    label: "Laptop pose",
    posture: "laptop",
    status: "Tabletop pose · Mac screen above, full Mac keyboard below",
    icon: Laptop,
  },
  landscape: {
    id: "landscape",
    label: "Open screen",
    posture: "landscape",
    status: "Unfolded · Full Mac desktop on the inner display",
    icon: Maximize2,
  },
};

const DUO_PRESETS: readonly DuoPreset[] = [
  DUO_PRESET_BY_ID.closed,
  DUO_PRESET_BY_ID["landscape-ajar"],
  DUO_PRESET_BY_ID.laptop,
  DUO_PRESET_BY_ID.landscape,
];

function scrollPose(progress: number) {
  const t = Math.min(1, Math.max(0, progress));
  const smooth = t * t * (3 - 2 * t);
  const fold = smooth * 174;
  const leanT = Math.min(1, smooth * 1.35);
  const lean = 90 * (1 - leanT * leanT * (3 - 2 * leanT));
  const yaw = -18 + smooth * 10;
  const pitch = 7 - smooth * 1.2;
  return { fold, lean, yaw, pitch, roll: 0, anchor: 0.5, glow: 1 };
}

function presetForProgress(progress: number): DuoPresetId {
  if (progress < 0.25) {
    return "closed";
  }
  if (progress < 0.72) {
    return "landscape-ajar";
  }
  return "landscape";
}

export function HeroDuoStage() {
  const [stageMode, setStageMode] = useState<"duo" | "tour">("duo");
  const [duoReady, setDuoReady] = useState(false);
  const [activePreset, setActivePreset] = useState<DuoPresetId>("closed");
  const [mountPosture, setMountPosture] = useState<UnfoldPosture>("closed");
  const [scrollDriven, setScrollDriven] = useState(true);
  const reducedMotion = useReducedMotion();
  const motionPaused = useHeroMotionPaused();
  const sceneController = useHeroSceneController();
  const { resolvedTheme } = useTheme();

  const deviceRef = useRef<UnfoldDeviceElement | null>(null);
  const mountedDeviceRef = useRef<UnfoldDeviceElement | null>(null);
  const skipNextPostureApplyRef = useRef(false);
  const displayedPresetRef = useRef<DuoPresetId>("closed");

  const isDark = resolvedTheme === "dark";
  const finish = isDark ? "night-sky" : "star-white";
  const coverSrc = isDark
    ? "/screens/client-approval-command-dark.webp"
    : "/screens/client-approval-command-light.webp";
  const innerSrc = isDark
    ? "/screens/ipad-workspace-pencil-dark.webp"
    : "/screens/ipad-workspace-pencil-light.webp";
  const innerPortraitSrc = isDark
    ? "/screens/ipad-workspace-keyboard-dark.webp"
    : "/screens/ipad-workspace-keyboard-light.webp";

  // Lazy-register the self-hosted MIT <unfold-device> web component on the client only
  useEffect(() => {
    let cancelled = false;
    void import("@/lib/vendor/unfold-duo.js").then(() => {
      if (cancelled) {
        return;
      }
      setDuoReady(true);
    });
    return () => {
      cancelled = true;
    };
  }, []);

  // Derive visible preset/status cleanly when reduced motion disables scroll unfolding
  const displayedPreset: DuoPresetId = reducedMotion && scrollDriven ? "closed" : activePreset;
  const manualPreset: DuoPresetId | null = scrollDriven ? null : activePreset;
  const currentMeta = DUO_PRESET_BY_ID[displayedPreset];

  useEffect(() => {
    displayedPresetRef.current = displayedPreset;
  }, [displayedPreset]);

  useEffect(() => {
    sceneController.setStageMode(stageMode);
  }, [sceneController, stageMode]);

  // Unified synchronization for mount/remount (tour <-> duo), manual presets, live `change` pose events, scroll unfolding, and reduced motion
  useEffect(() => {
    if (!duoReady || stageMode !== "duo") {
      mountedDeviceRef.current = null;
      return;
    }
    const el = deviceRef.current;
    if (!el) {
      return;
    }

    const justMounted = mountedDeviceRef.current !== el;
    mountedDeviceRef.current = el;
    let publishedDuringPose = false;

    // Publish actual device pose samples into the shared Hero optical scene on every render,
    // preserving the semantic scroll/manual posture even when vendor setPose leaves el.state.posture at "closed".
    const onDeviceChange = () => {
      const st = el.state;
      if (!st) {
        return;
      }
      publishedDuringPose = true;
      sceneController.publishPose({
        fold: st.fold,
        yaw: st.yaw,
        pitch: st.pitch,
        roll: st.roll,
        posture: displayedPresetRef.current,
      });
    };
    el.addEventListener("change", onDeviceChange);

    // Enter manual mode only after a confirmed rotation drag without overriding the live drag pose
    const onRotateStart = () => {
      skipNextPostureApplyRef.current = true;
      setActivePreset(displayedPresetRef.current);
      setScrollDriven(false);
    };
    el.addEventListener("rotate-start", onRotateStart);

    // Manual preset mode: sync mounted device unless triggered by a live drag handoff
    if (manualPreset !== null) {
      displayedPresetRef.current = manualPreset;
      publishedDuringPose = false;
      if (skipNextPostureApplyRef.current && !justMounted) {
        skipNextPostureApplyRef.current = false;
      } else {
        skipNextPostureApplyRef.current = false;
        if (typeof el.setPosture === "function") {
          void el.setPosture(DUO_PRESET_BY_ID[manualPreset].posture, {
            duration: justMounted || reducedMotion ? 0 : 950,
          });
        }
      }
      if (!publishedDuringPose) {
        onDeviceChange();
      }
      return () => {
        el.removeEventListener("change", onDeviceChange);
        el.removeEventListener("rotate-start", onRotateStart);
      };
    }

    // Scroll-driven mode under reduced motion: hold static closed approval pose cleanly
    if (reducedMotion) {
      const closedPose = scrollPose(0);
      displayedPresetRef.current = "closed";
      publishedDuringPose = false;
      if (typeof el.setPose === "function") {
        el.setPose(closedPose);
      } else if (typeof el.setPosture === "function") {
        void el.setPosture("closed", { duration: 0 });
      }
      if (!publishedDuringPose) {
        sceneController.publishPose({
          fold: closedPose.fold,
          yaw: closedPose.yaw,
          pitch: closedPose.pitch,
          roll: closedPose.roll,
          posture: "closed",
        });
      }
      return () => {
        el.removeEventListener("change", onDeviceChange);
        el.removeEventListener("rotate-start", onRotateStart);
      };
    }

    // Active scroll-linked unfolding synchronized to the architectural panes & particle field
    const applyScroll = () => {
      const progress = Math.min(1, Math.max(0, (window.scrollY - 12) / 360));
      const pose = scrollPose(progress);
      const nextPreset = presetForProgress(progress);
      displayedPresetRef.current = nextPreset;
      publishedDuringPose = false;
      if (typeof el.setPose === "function") {
        el.setPose(pose);
      }
      setActivePreset((prev) => (prev === nextPreset ? prev : nextPreset));
      if (!publishedDuringPose) {
        sceneController.publishPose({
          fold: pose.fold,
          yaw: pose.yaw,
          pitch: pose.pitch,
          roll: pose.roll,
          posture: nextPreset,
        });
      }
    };

    applyScroll();

    let rafId = 0;
    const onScroll = () => {
      if (rafId !== 0) {
        return;
      }
      rafId = requestAnimationFrame(() => {
        rafId = 0;
        applyScroll();
      });
    };

    window.addEventListener("scroll", onScroll, { passive: true });
    return () => {
      if (rafId !== 0) {
        cancelAnimationFrame(rafId);
      }
      window.removeEventListener("scroll", onScroll);
      el.removeEventListener("change", onDeviceChange);
      el.removeEventListener("rotate-start", onRotateStart);
    };
  }, [duoReady, stageMode, manualPreset, reducedMotion, sceneController]);

  function selectPreset(id: DuoPresetId) {
    skipNextPostureApplyRef.current = false;
    displayedPresetRef.current = id;
    if (stageMode !== "duo") {
      setMountPosture(DUO_PRESET_BY_ID[id].posture);
    }
    setScrollDriven(false);
    setStageMode("duo");
    setActivePreset(id);
    sceneController.publishPreset(id);
  }

  function toggleTour() {
    if (stageMode === "duo") {
      setMountPosture(scrollDriven ? "closed" : currentMeta.posture);
      setStageMode("tour");
    } else {
      skipNextPostureApplyRef.current = false;
      setStageMode("duo");
    }
  }

  return (
    <div className="relative flex flex-col items-center">
      {/* Keep SITE-CLIP-1 poster preloads intact on SSR for both color schemes and sizes */}
      {stageMode === "duo" ? (
        <>
          {clipLooks.map((look) => (
            <Fragment key={look}>
              <link
                as="image"
                fetchPriority="high"
                href={clipPoster("wide", look)}
                media={`(prefers-color-scheme: ${look}) and ${wideClipQuery}`}
                rel="preload"
              />
              <link
                as="image"
                fetchPriority="high"
                href={clipPoster("narrow", look)}
                media={`(prefers-color-scheme: ${look}) and ${narrowClipQuery}`}
                rel="preload"
              />
            </Fragment>
          ))}

          {/* Frameless 3D iPhone Duo standing directly inside the 288px encrypted seam */}
          <div className="relative isolate mx-auto flex h-[380px] w-full max-w-[920px] items-center justify-center sm:h-[440px] md:h-[490px]">
            {/* Immediate frameless SSR approval silhouette before the 3D Duo finishes mounting */}
            <div
              aria-hidden={duoReady ? true : undefined}
              className={cn(
                "pointer-events-none absolute inset-0 flex items-center justify-center",
                reducedMotion ? "" : "transition-opacity duration-300",
                duoReady ? "opacity-0" : "opacity-100",
              )}
            >
              <div className="relative aspect-[9/19.5] h-[320px] overflow-hidden rounded-[34px] border-[4px] border-obsidian-0 bg-obsidian-0 shadow-[12px_28px_56px_-18px_rgba(8,9,11,0.34)] sm:h-[375px] md:h-[415px] dark:border-white/18">
                <Image
                  alt={APPROVAL_STILL_ALT}
                  className="block size-full object-cover object-[50%_94%] dark:hidden"
                  height={988}
                  sizes="220px"
                  src="/screens/client-approval-command-light.webp"
                  width={456}
                />
                <Image
                  alt={APPROVAL_STILL_ALT}
                  className="hidden size-full object-cover object-[50%_94%] dark:block"
                  height={988}
                  sizes="220px"
                  src="/screens/client-approval-command-dark.webp"
                  width={456}
                />
              </div>
            </div>

            {duoReady ? (
              <unfold-device
                className="relative z-10 block size-full max-w-[840px] cursor-grab active:cursor-grabbing"
                cover={coverSrc}
                finish={finish}
                inner={innerSrc}
                inner-portrait={innerPortraitSrc}
                interactive=""
                label="Interactive 3D iPhone Duo showing a Vetro approval request on the closed cover screen and the Mac workspace when unfolded"
                posture={mountPosture}
                ref={deviceRef}
                style={
                  {
                    "--unfold-cover-position": "50% 94%",
                    "--unfold-shadow": isDark ? "0.52" : "0.26",
                  } as React.CSSProperties
                }
                tap-action="none"
                zoom="0.96"
              />
            ) : null}
          </div>
        </>
      ) : (
        <div className="vetro-hero-shadow relative w-full overflow-hidden rounded-[22px] border border-foreground/12 bg-obsidian-0 dark:border-white/14">
          <div
            aria-hidden
            className="vetro-edge-prism pointer-events-none absolute inset-x-0 top-0 z-10 h-[2px]"
          />
          <HeroClip className="max-w-none rounded-none border-0 md:max-w-none" />
        </div>
      )}

      {/* Floating glass pill dock for posture, 19s tour, and accessible motion pause */}
      <div className="relative z-10 mt-2 inline-flex max-w-full flex-wrap items-center justify-center gap-1.5 rounded-2xl border border-foreground/10 bg-surface-elevated/95 p-1.5 shadow-[0_14px_36px_-14px_rgba(8,9,11,0.16)] dark:border-white/12 dark:bg-obsidian-1/95">
        <div
          aria-label="Choose iPhone Duo posture"
          className="flex flex-wrap items-center justify-center gap-1"
          role="group"
        >
          {DUO_PRESETS.map((preset) => {
            const Icon = preset.icon;
            const active = stageMode === "duo" && displayedPreset === preset.id;
            return (
              <button
                aria-pressed={active}
                className={cn(
                  "inline-flex h-8 cursor-pointer items-center gap-1.5 rounded-xl px-2.5 text-xs font-medium transition-colors duration-180 sm:px-3",
                  active
                    ? "bg-foreground text-background shadow-xs"
                    : "text-muted-foreground hover:bg-surface-1 hover:text-foreground dark:hover:bg-white/6",
                )}
                key={preset.id}
                onClick={() => selectPreset(preset.id)}
                type="button"
              >
                <Icon aria-hidden className="size-3.5" />
                <span>{preset.label}</span>
              </button>
            );
          })}
        </div>

        <span aria-hidden className="hidden h-5 w-px bg-border sm:block" />

        <button
          aria-pressed={stageMode === "tour"}
          className={cn(
            "inline-flex h-8 cursor-pointer items-center gap-1.5 rounded-xl px-3 text-xs font-medium transition-colors duration-180",
            stageMode === "tour"
              ? "bg-cobalt text-white"
              : "text-foreground hover:bg-foreground hover:text-background",
          )}
          onClick={toggleTour}
          type="button"
        >
          <Film aria-hidden className="size-3.5" />
          <span>{stageMode === "tour" ? "Back to 3D Duo" : "Watch 19s tour"}</span>
        </button>

        {stageMode === "duo" && !reducedMotion ? (
          <button
            aria-label={motionPaused ? "Resume optical motion" : "Pause optical motion"}
            aria-pressed={motionPaused}
            className="hidden h-8 w-8 cursor-pointer items-center justify-center rounded-xl text-muted-foreground transition-colors duration-180 hover:bg-surface-1 hover:text-foreground md:inline-flex dark:hover:bg-white/6"
            onClick={() => sceneController.togglePaused()}
            title={motionPaused ? "Resume optical motion" : "Pause optical motion"}
            type="button"
          >
            {motionPaused ? <Play aria-hidden className="size-3.5" /> : <Pause aria-hidden className="size-3.5" />}
          </button>
        ) : null}
      </div>

      {/* Subtle single-line studio status below dock */}
      {stageMode === "duo" ? (
        <p className="mt-2.5 text-center font-mono text-[11px] text-muted-foreground" role="status">
          <span className="font-medium text-foreground">{currentMeta.status}</span>
          <span aria-hidden className="mx-2 opacity-40">
            ·
          </span>
          <span>
            {scrollDriven && !reducedMotion ? "Scroll to unfold or drag in 3D" : "Drag to rotate in 3D"}
          </span>
        </p>
      ) : null}
    </div>
  );
}

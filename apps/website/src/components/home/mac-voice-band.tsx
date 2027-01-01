"use client";

import { ArrowRight, CheckCircle2, ListOrdered, Mic, PauseCircle, ShieldCheck } from "lucide-react";
import { useState } from "react";

import { MacWindowFrame, ThemeScreen } from "@/components/theme-screen";
import { Reveal } from "@/components/ui/reveal";
import { landingScreens } from "@/lib/landing-screens";
import type { MacRelease } from "@/lib/mac-release";
import { releaseText, whileMacBeta } from "@/lib/release-copy";
import { cn } from "@/lib/utils";

type VoiceStageId = "listening" | "choice" | "review" | "pause";

type VoiceStage = {
  readonly id: VoiceStageId;
  readonly step: string;
  readonly label: string;
  readonly detail: string;
  readonly aspectClass: string;
  readonly maxWidthClass: string;
  readonly bars: readonly number[];
  readonly screen:
    | typeof landingScreens.hostAskListening
    | typeof landingScreens.hostAskSpokenChoice
    | typeof landingScreens.hostAskReview
    | typeof landingScreens.hostAskPause;
  readonly icon: typeof Mic;
};

// 24 static 25.9-deg optical crystal bars per stage (non-animated so visitors never think the site opened their mic)
const VOICE_STAGE_BY_ID: Readonly<Record<VoiceStageId, VoiceStage>> = {
  listening: {
    id: "listening",
    step: "01",
    label: "Say it",
    detail: "Dictate the exact name of a control. Your Mac turns speech into text locally.",
    aspectClass: "aspect-[1408/460]",
    maxWidthClass: "max-w-[600px]",
    bars: [0.22, 0.34, 0.48, 0.62, 0.45, 0.72, 0.88, 0.64, 0.52, 0.82, 0.96, 0.78, 0.68, 0.9, 0.74, 0.58, 0.8, 0.62, 0.46, 0.56, 0.38, 0.3, 0.24, 0.2],
    screen: landingScreens.hostAskListening,
    icon: Mic,
  },
  choice: {
    id: "choice",
    step: "02",
    label: "Choose by number",
    detail: "Two matches? Say “Choose one” or “Choose two”.",
    aspectClass: "aspect-[1408/615]",
    maxWidthClass: "max-w-[600px]",
    bars: [0.24, 0.46, 0.74, 0.9, 0.82, 0.68, 0.48, 0.3, 0.16, 0.14, 0.14, 0.14, 0.14, 0.16, 0.3, 0.48, 0.7, 0.88, 0.94, 0.78, 0.56, 0.38, 0.24, 0.18],
    screen: landingScreens.hostAskSpokenChoice,
    icon: ListOrdered,
  },
  review: {
    id: "review",
    step: "03",
    label: "Click to approve",
    detail: whileMacBeta(
      "Check the control, then click Approve Step or Edit. Your voice can't approve it.",
      "Check the control, then click Do It or Change. Your voice can't approve it.",
    ),
    aspectClass: "aspect-[872/765]",
    maxWidthClass: "max-w-[440px]",
    bars: [0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5],
    screen: landingScreens.hostAskReview,
    icon: CheckCircle2,
  },
  pause: {
    id: "pause",
    step: "04",
    label: "Pause any time",
    detail: "Say “Pause”, “Resume” or “Stop”, or click I Did This Step. Vetro checks the screen again when you resume.",
    aspectClass: "aspect-[872/700]",
    maxWidthClass: "max-w-[440px]",
    bars: [0.16, 0.16, 0.16, 0.16, 0.16, 0.16, 0.16, 0.16, 0.16, 0.16, 0.16, 0.16, 0.16, 0.16, 0.16, 0.16, 0.16, 0.16, 0.16, 0.16, 0.16, 0.16, 0.16, 0.16],
    screen: landingScreens.hostAskPause,
    icon: PauseCircle,
  },
};

const VOICE_STAGES: readonly VoiceStage[] = [
  VOICE_STAGE_BY_ID.listening,
  VOICE_STAGE_BY_ID.choice,
  VOICE_STAGE_BY_ID.review,
  VOICE_STAGE_BY_ID.pause,
];

export function MacVoiceBand({ release }: { readonly release: MacRelease }) {
  const [voiceStageId, setVoiceStageId] = useState<VoiceStageId>("choice");
  const activeVoice = VOICE_STAGE_BY_ID[voiceStageId];

  const stageEdgeClass =
    voiceStageId === "review"
      ? "bg-copper"
      : voiceStageId === "pause"
        ? "bg-border"
        : "bg-cobalt";

  const barFillClass =
    voiceStageId === "review"
      ? "bg-copper"
      : voiceStageId === "pause"
        ? "bg-muted-foreground/35"
        : "bg-cobalt";

  return (
    <section className="border-b border-border bg-surface-elevated py-16 md:py-24" id="mac-voice">
      <div className="mx-auto max-w-[1200px] px-4 md:px-6">
        <div className="grid gap-10 lg:grid-cols-[0.9fr_1.1fr] lg:items-start">
          <Reveal>
            <div>
              <p className="font-mono text-xs font-medium text-action">Voice on your Mac · Vetro 1.0</p>
              <h2 className="mt-2.5 font-display text-[clamp(2.2rem,4.75vw,4rem)] leading-[0.96] font-semibold tracking-[-0.04em] text-balance">
                Say the step. Approve it with a click.
              </h2>
              <p className="mt-4 max-w-[52ch] text-base leading-7 text-muted-foreground sm:text-[17px]">
                Open <strong className="font-medium text-foreground">Ask Vetro on This Mac</strong> from the menu bar
                and name a button, tab or switch in the front window. Vetro shows you what it found. By default,
                nothing is pressed until you click {releaseText(whileMacBeta("Approve Step", "Do It"), release)}. Works on
                your Mac with no phone or paid plan.
              </p>

              {/* 4-step interactive switcher */}
              <div className="mt-7 grid gap-2.5">
                {VOICE_STAGES.map((stage) => {
                  const Icon = stage.icon;
                  const active = stage.id === voiceStageId;
                  const isConsentStage = stage.id === "review";
                  return (
                    <button
                      aria-pressed={active}
                      className={cn(
                        "flex cursor-pointer items-start gap-3.5 rounded-xl border p-4 text-left transition-colors duration-180",
                        active
                          ? "border-foreground bg-background text-foreground shadow-xs"
                          : "border-border bg-surface-elevated text-muted-foreground hover:border-foreground/30 hover:text-foreground",
                      )}
                      key={stage.id}
                      onClick={() => setVoiceStageId(stage.id)}
                      type="button"
                    >
                      <span
                        className={cn(
                          "mt-0.5 inline-flex size-7 shrink-0 items-center justify-center rounded-lg",
                          active
                            ? isConsentStage
                              ? "bg-copper text-white"
                              : "bg-foreground text-background"
                            : "bg-badge text-badge-foreground",
                        )}
                      >
                        <Icon aria-hidden className="size-3.5" />
                      </span>
                      <div className="min-w-0">
                        <p className="text-sm font-semibold text-foreground">
                          <span
                            className={cn(
                              "mr-1.5 font-mono text-xs",
                              isConsentStage ? "text-consent" : "text-action",
                            )}
                          >
                            {stage.step}
                          </span>
                          {stage.label}
                        </p>
                        <p className="mt-1 text-xs leading-5 text-muted-foreground">{releaseText(stage.detail, release)}</p>
                      </div>
                    </button>
                  );
                })}
              </div>

              <div className="mt-5 flex items-start gap-2.5 rounded-xl border border-border bg-background p-4 text-xs leading-5 text-muted-foreground">
                <ShieldCheck aria-hidden className="mt-0.5 size-4 shrink-0 text-action" />
                <span>
                  <strong className="font-semibold text-foreground">Your audio stays on this Mac.</strong> The
                  microphone is off until you start it, and the optional &ldquo;Hey Vetro&rdquo; phrase works only
                  after that. Apple Speech may need a language download. The optional Whisper Base model is 148 MB.
                  Neither download sends your audio.
                </span>
              </div>

              <div className="mt-5 flex flex-wrap items-center justify-between gap-3 text-xs leading-5 text-muted-foreground">
                <span>
                  {releaseText(
                    whileMacBeta(
                      "Turn it on in Vetro for Mac, under Settings → Approvals → Find a Step on the Screen.",
                      "First, turn on Ask Vetro in Vetro for Mac, under Settings → Ask.",
                    ),
                    release,
                  )}
                </span>
                <a
                  className="inline-flex items-center gap-1.5 text-sm font-semibold text-action underline underline-offset-4 hover:text-foreground"
                  href="#blueprint"
                >
                  <span>Get the setup steps</span>
                  <ArrowRight aria-hidden className="size-4" />
                </a>
              </div>
            </div>
          </Reveal>

          <Reveal delayMs={80}>
            <div className="overflow-hidden rounded-[22px] border border-border bg-background">
              {/* Single semantic 1px cut edge: Cobalt (listening/choice), Copper (review click), unlit (pause) */}
              <div aria-hidden="true" className={cn("h-[2px] w-full transition-colors duration-180", stageEdgeClass)} />

              <div className="flex flex-col items-center justify-center p-5 sm:p-7">
                <div className="flex w-full flex-wrap items-center justify-between gap-3 pb-4">
                  <div className="font-mono text-xs text-muted-foreground">
                    <span>
                      {activeVoice.step} · {activeVoice.label}
                    </span>
                  </div>

                  {/* 24 fixed optical bars leaned at Vetro's 25.9 deg angle */}
                  <div
                    aria-hidden="true"
                    className="flex h-5 items-center gap-[3px] px-1"
                  >
                    {activeVoice.bars.map((amp, idx) => (
                      <span
                        className={cn(
                          "block w-[2px] rounded-full transition-all duration-200",
                          barFillClass,
                        )}
                        key={idx}
                        style={{
                          height: `${Math.round(4 + amp * 16)}px`,
                          transform: "skewX(-25.9deg)",
                          opacity: voiceStageId === "pause" ? 0.45 : 0.4 + amp * 0.6,
                        }}
                      />
                    ))}
                  </div>

                  <span className="font-mono text-xs text-muted-foreground">Ask Vetro on This Mac</span>
                </div>

                <div className={cn("w-full", activeVoice.maxWidthClass)}>
                  <MacWindowFrame>
                    <div className={cn("relative w-full overflow-hidden", activeVoice.aspectClass)}>
                      <ThemeScreen
                        alt={activeVoice.screen.alt}
                        className="size-full object-cover object-bottom"
                        darkSrc={activeVoice.screen.darkSrc}
                        height={activeVoice.screen.height}
                        lightSrc={activeVoice.screen.lightSrc}
                        sizes="(min-width: 1024px) 600px, 92vw"
                        width={activeVoice.screen.width}
                      />
                    </div>
                  </MacWindowFrame>
                </div>

                <p className="mt-4 text-center text-xs leading-5 text-muted-foreground">
                  {releaseText(
                    whileMacBeta(
                      "In Settings → Approvals, turn on Find a Step on the Screen.",
                      "In Settings → Ask, turn on Ask Vetro.",
                    ),
                    release,
                  )}{" "}
                  End any remote session before you start.
                </p>
              </div>
            </div>
          </Reveal>
        </div>
      </div>
    </section>
  );
}

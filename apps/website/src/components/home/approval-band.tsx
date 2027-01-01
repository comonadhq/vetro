"use client";

import { ArrowRight, Check, ChevronDown, Clock, FolderGit2, RotateCcw, ShieldCheck, X } from "lucide-react";
import { useEffect, useRef, useState } from "react";

import { ApprovalSeamStrip } from "@/components/home/approval-seam-strip";
import { PhoneFrame, ThemeScreen } from "@/components/theme-screen";
import { Button } from "@/components/ui/button";
import { Reveal } from "@/components/ui/reveal";
import { landingScreens } from "@/lib/landing-screens";
import { useReducedMotion } from "@/lib/use-reduced-motion";

const DEMO_SECONDS = 12;

const COMMAND_LINES = [
  "swift·test·--filter·PlantTests",
  "swift·build·--configuration·release",
  "git·push·origin·plant-labels",
  "./scripts/check-bundle-signature.sh·--verify",
] as const;

type DemoVerdict = "pending" | "approved" | "denied" | "lapsed";

const STORY_MOMENTS = [
  {
    step: "01",
    label: "Approve a command",
    title: "See exactly what will run.",
    caption: "The folder, the full command, even the spaces. Approve once or deny.",
    screen: landingScreens.approvalCommand,
  },
  {
    step: "02",
    label: "Follow a job",
    title: "Keep an eye on a long export.",
    caption: "Let Vetro follow the window in front, and see its progress while you're connected.",
    screen: landingScreens.jobRunning,
  },
  {
    step: "03",
    label: "Answer its question",
    title: "Press the real button.",
    caption: "If that window asks something, its buttons appear on your phone. One tap presses one button.",
    screen: landingScreens.jobQuestion,
  },
] as const;

export function ApprovalBand() {
  const sectionRef = useRef<HTMLElement>(null);
  const scrollRef = useRef<HTMLDivElement>(null);
  const [inView, setInView] = useState(false);
  const [secondsLeft, setSecondsLeft] = useState(DEMO_SECONDS);
  const [readEnd, setReadEnd] = useState(false);
  const [scrollPct, setScrollPct] = useState(0);
  const [chosenVerdict, setChosenVerdict] = useState<"pending" | "approved" | "denied">("pending");
  const reducedMotion = useReducedMotion();

  const verdict: DemoVerdict =
    chosenVerdict === "pending" && secondsLeft <= 0 ? "lapsed" : chosenVerdict;

  useEffect(() => {
    const el = sectionRef.current;
    if (!el) {
      return;
    }
    const observer = new IntersectionObserver(
      (entries) => setInView(entries.some((entry) => entry.isIntersecting)),
      { threshold: 0.2 },
    );
    observer.observe(el);
    return () => observer.disconnect();
  }, []);

  useEffect(() => {
    if (!inView || chosenVerdict !== "pending" || secondsLeft <= 0 || reducedMotion) {
      return;
    }
    const timer = setTimeout(() => {
      setSecondsLeft((prev) => Math.max(0, prev - 1));
    }, 1000);
    return () => clearTimeout(timer);
  }, [chosenVerdict, inView, reducedMotion, secondsLeft]);

  function handleScroll() {
    const box = scrollRef.current;
    if (!box) {
      return;
    }
    const maxScroll = Math.max(1, box.scrollHeight - box.clientHeight);
    const pct = Math.min(100, Math.round((box.scrollTop / maxScroll) * 100));
    setScrollPct(pct);
    if (box.scrollTop + box.clientHeight >= box.scrollHeight - 6) {
      setReadEnd(true);
    }
  }

  function scrollToEnd() {
    if (scrollRef.current) {
      scrollRef.current.scrollTop = scrollRef.current.scrollHeight;
    }
    setScrollPct(100);
    setReadEnd(true);
  }

  function resetDemo() {
    setChosenVerdict("pending");
    setSecondsLeft(DEMO_SECONDS);
    setReadEnd(false);
    setScrollPct(0);
    if (scrollRef.current) {
      scrollRef.current.scrollTop = 0;
    }
  }

  return (
    <section
      className="vetro-copper border-b border-black/15 py-16 md:py-24"
      id="approvals"
      ref={sectionRef}
    >
      <div className="mx-auto max-w-[1200px] px-4 md:px-6">
        <div className="grid gap-10 lg:grid-cols-[0.88fr_1.12fr] lg:items-center">
          <Reveal>
            <div>
              <p className="font-mono text-xs font-medium text-white">Approve or deny while you&apos;re away</p>
              <h2 className="mt-2.5 font-display text-[clamp(2.2rem,4.75vw,4rem)] leading-[0.96] font-semibold tracking-[-0.04em] text-white">
                Read the whole command. Then approve or deny.
              </h2>
              <p className="mt-4 max-w-[50ch] text-base leading-7 text-white sm:text-[17px]">
                When Claude Code asks to run a Bash command, Vetro shows the complete command and its folder on your
                iPhone or iPad. Approve unlocks when you reach the end, and asks for Face ID or Touch ID once per
                visit. Deny works at once. Other tools still ask at the Mac.
              </p>

              <ul className="mt-7 space-y-3 border-t border-white/25 pt-6 text-sm leading-6 text-white">
                <li className="flex items-start gap-2.5">
                  <ShieldCheck aria-hidden className="mt-0.5 size-4 shrink-0" />
                  <span>
                    <strong className="font-semibold">One request, one yes.</strong> An approval covers a single
                    command, one time.
                  </span>
                </li>
                <li className="flex items-start gap-2.5">
                  <Clock aria-hidden className="mt-0.5 size-4 shrink-0" />
                  <span>
                    <strong className="font-semibold">No answer means no.</strong> When the timer runs out or the
                    connection drops, an open request is denied.
                  </span>
                </li>
                <li className="flex items-start gap-2.5">
                  <Check aria-hidden className="mt-0.5 size-4 shrink-0" />
                  <span>
                    <strong className="font-semibold">Away from your Mac?</strong> Turn on alerts on both devices
                    with the same Apple Account. Even when Vetro is closed, you can tap an alert to reconnect and
                    review the command. You can only answer in Vetro, with control enabled.
                  </span>
                </li>
              </ul>

              <div className="mt-6">
                <a
                  className="inline-flex items-center gap-1.5 text-sm font-semibold text-white underline underline-offset-4 hover:text-white/90"
                  href="#blueprint"
                >
                  <span>Get the setup steps</span>
                  <ArrowRight aria-hidden className="size-4" />
                </a>
              </div>
            </div>
          </Reveal>

          <Reveal delayMs={80}>
            {/* Interactive Fail-Closed Approval Walkthrough */}
            <div className="overflow-hidden rounded-[26px] border border-white/20 bg-obsidian-0 text-obsidian-foreground shadow-[0_32px_72px_-24px_rgba(8,9,11,0.55)]">
              <div className="flex flex-wrap items-center justify-between gap-2 border-b border-obsidian-border bg-obsidian-1/80 px-5 py-3.5">
                <span className="font-mono text-xs font-medium text-obsidian-muted">Try it · Mac mini asks</span>
                <span className="inline-flex items-center gap-1.5 rounded-full border border-obsidian-border bg-obsidian-0 px-2.5 py-0.5 font-mono text-xs tabular-nums text-obsidian-copper">
                  <Clock aria-hidden className="size-3" />
                  {verdict === "pending" ? `${secondsLeft}s here · 2 min in the app` : verdict}
                </span>
              </div>

              <div className="p-6 sm:p-7">
                <div className="flex items-start gap-3.5">
                  <span className="inline-flex size-10 shrink-0 items-center justify-center rounded-xl bg-copper text-white">
                    <ShieldCheck aria-hidden className="size-5" />
                  </span>
                  <div className="min-w-0">
                    <p className="text-lg font-semibold text-obsidian-foreground">Run This Command?</p>
                    <p className="mt-0.5 flex items-center gap-1.5 font-mono text-xs text-obsidian-muted">
                      <FolderGit2 aria-hidden className="size-3.5 shrink-0" />
                      /Users/sam/Projects/garden
                    </p>
                  </div>
                </div>

                {/* Read progress indicator */}
                <div className="mt-5 overflow-hidden rounded-xl border border-obsidian-border bg-obsidian-1">
                  <div className="h-[2px] w-full bg-obsidian-border">
                    <div
                      className="h-full bg-obsidian-copper transition-[width] duration-150"
                      style={{ width: `${readEnd ? 100 : Math.max(14, scrollPct)}%` }}
                    />
                  </div>
                  <div
                    className="h-32 overflow-y-auto p-4 font-mono text-xs leading-7 text-obsidian-foreground"
                    onScroll={handleScroll}
                    ref={scrollRef}
                    tabIndex={0}
                  >
                    {COMMAND_LINES.map((line) => (
                      <div className="py-1 break-words whitespace-pre-wrap" key={line}>
                        {line}
                      </div>
                    ))}
                    <div className="mt-3 border-t border-obsidian-border pt-2 text-[11px] text-obsidian-copper">
                      End of command. Vetro doesn&apos;t check what it does.
                    </div>
                  </div>
                </div>

                {/* Literal ADR 0020 32-byte optical approval seam (never behind command text) */}
                <ApprovalSeamStrip readEnd={readEnd} scrollPct={scrollPct} state={verdict} />

                {verdict === "pending" ? (
                  <div className="mt-5 space-y-3.5">
                    <div className="flex flex-wrap items-center justify-between gap-2 text-xs text-obsidian-muted">
                      <span>
                        {readEnd
                          ? "You've reached the end. Approve is ready."
                          : "Scroll to the end to unlock Approve, or let the time run out."}
                      </span>
                      {!readEnd ? (
                        <button
                          className="inline-flex cursor-pointer items-center gap-1 rounded-md border border-obsidian-border bg-obsidian-1 px-2.5 py-1 font-mono text-[11px] text-obsidian-foreground transition-colors hover:bg-obsidian-2"
                          onClick={scrollToEnd}
                          type="button"
                        >
                          <ChevronDown aria-hidden className="size-3" />
                          Jump to the end
                        </button>
                      ) : null}
                    </div>

                    <div className="grid grid-cols-1 gap-3 sm:grid-cols-2">
                      <Button
                        className="h-11 rounded-xl border-obsidian-border bg-obsidian-2 text-obsidian-foreground hover:bg-obsidian-border"
                        onClick={() => setChosenVerdict("denied")}
                        type="button"
                        variant="outline"
                      >
                        <X aria-hidden className="size-4" />
                        Deny
                      </Button>
                      <Button
                        className="h-11 rounded-xl bg-copper text-white hover:bg-copper-pressed disabled:opacity-40"
                        disabled={!readEnd}
                        onClick={() => setChosenVerdict("approved")}
                        type="button"
                      >
                        <Check aria-hidden className="size-4" />
                        Approve with Face ID
                      </Button>
                    </div>
                  </div>
                ) : (
                  <div className="mt-5 rounded-xl border border-obsidian-border bg-obsidian-1 p-4" role="status">
                    <div className="flex flex-wrap items-center justify-between gap-3">
                      <div>
                        <p className="text-sm font-semibold text-obsidian-foreground">
                          {verdict === "approved"
                            ? "Allowed once."
                            : verdict === "denied"
                              ? "Denied."
                              : "No answer means no."}
                        </p>
                        <p className="mt-1 text-xs leading-5 text-obsidian-muted">
                          {verdict === "approved"
                            ? "The agent gets a yes for this command only. Each request carries its own single-use 32-byte value."
                            : verdict === "denied"
                              ? "The agent gets a no right away."
                              : "Time ran out, so Vetro sent a no."}
                        </p>
                      </div>
                      <Button
                        className="border-obsidian-border bg-obsidian-2 text-obsidian-foreground hover:bg-obsidian-border"
                        onClick={resetDemo}
                        size="sm"
                        type="button"
                        variant="outline"
                      >
                        <RotateCcw aria-hidden className="size-3.5" />
                        Replay
                      </Button>
                    </div>
                  </div>
                )}
              </div>
            </div>
          </Reveal>
        </div>

        {/* Real 3-step v1.0 iPhone progression: Approve Command -> Follow Job -> Answer Question */}
        <div className="mt-12 border-t border-white/25 pt-10">
          <div className="grid gap-5 md:grid-cols-3">
            {STORY_MOMENTS.map((moment, idx) => (
              <Reveal delayMs={idx * 60} key={moment.step}>
                <article className="flex h-full flex-col justify-between overflow-hidden rounded-[22px] border border-white/15 bg-obsidian-0 p-5 text-obsidian-foreground shadow-[0_24px_60px_-20px_rgba(8,9,11,0.45)] sm:p-6">
                  <div>
                    <div className="flex items-center justify-between gap-2">
                      <span className="font-mono text-xs font-medium text-obsidian-copper">{moment.label}</span>
                      <span className="font-mono text-xs text-obsidian-muted">{moment.step}</span>
                    </div>
                    <h3 className="mt-2 text-lg font-semibold tracking-[-0.02em] text-obsidian-foreground">
                      {moment.title}
                    </h3>
                    <p className="mt-1.5 text-xs leading-5 text-obsidian-muted sm:text-sm sm:leading-6">
                      {moment.caption}
                    </p>
                  </div>

                  <div className="mt-5 flex justify-center">
                    <PhoneFrame className="w-[12rem] sm:w-[12.75rem]">
                      <ThemeScreen
                        alt={moment.screen.alt}
                        darkSrc={moment.screen.darkSrc}
                        forceTheme="dark"
                        height={moment.screen.height}
                        lightSrc={moment.screen.lightSrc}
                        sizes="204px"
                        width={moment.screen.width}
                      />
                    </PhoneFrame>
                  </div>
                </article>
              </Reveal>
            ))}
          </div>

          <p className="mt-5 text-center text-xs leading-5 text-white">
            Buttons in app questions need a control session. They ask for Face ID only if you turn that on. When Vetro
            can&apos;t show or press them, it offers Open on the Mac instead.
          </p>
        </div>
      </div>
    </section>
  );
}

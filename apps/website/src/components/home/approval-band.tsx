"use client";

import { Check, Clock, RotateCcw, ShieldCheck, X } from "lucide-react";
import { useEffect, useRef, useState } from "react";

import { Button } from "@/components/ui/button";
import { useReducedMotion } from "@/lib/use-reduced-motion";

const DEMO_SECONDS = 12;

const COMMAND_LINES = [
  "$ git status --short",
  "$ npm --prefix apps/website run typecheck",
  "$ npm --prefix apps/website test",
  "$ rm -rf apps/website/.next/cache && npm --prefix apps/website run build",
  "# folder: ~/Code/vetro (checked for control & bidi marks)",
] as const;

type DemoVerdict = "pending" | "approved" | "denied" | "lapsed";

export function ApprovalBand() {
  const sectionRef = useRef<HTMLElement>(null);
  const scrollRef = useRef<HTMLDivElement>(null);
  const [inView, setInView] = useState(false);
  const [secondsLeft, setSecondsLeft] = useState(DEMO_SECONDS);
  const [readEnd, setReadEnd] = useState(false);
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
    if (box.scrollTop + box.clientHeight >= box.scrollHeight - 6) {
      setReadEnd(true);
    }
  }

  function resetDemo() {
    setChosenVerdict("pending");
    setSecondsLeft(DEMO_SECONDS);
    setReadEnd(false);
    if (scrollRef.current) {
      scrollRef.current.scrollTop = 0;
    }
  }

  return (
    <section
      className="vetro-copper border-b border-black/15 py-20 md:py-36"
      id="approvals"
      ref={sectionRef}
    >
      <div className="mx-auto max-w-[1200px] px-4 md:px-6">
        <div className="grid gap-12 lg:grid-cols-[0.95fr_1.05fr] lg:items-center">
          <div>
            <p className="font-mono text-xs font-medium text-white">Connected session approvals</p>
            <h2 className="mt-3 font-display text-[clamp(2.25rem,5vw,4.5rem)] leading-[0.94] font-semibold tracking-[-0.045em] text-white">
              The Mac asks.
              <br />
              You decide.
            </h2>
            <p className="mt-5 max-w-[54ch] text-[17px] leading-7 text-white">
              Connect Claude Code through its official PermissionRequest hook. While your session is open, Vetro shows
              the complete command and folder on your iPhone or iPad. Approve unlocks only after you read to the end and
              verify with fresh Face ID or Touch ID.
            </p>

            <ul className="mt-8 space-y-3 border-t border-white/25 pt-6 text-sm leading-6 text-white">
              <li className="flex items-start gap-2.5">
                <ShieldCheck aria-hidden className="mt-0.5 size-4 shrink-0" />
                <span>Single-use 32-byte challenge nonce per request. One approval runs one command once.</span>
              </li>
              <li className="flex items-start gap-2.5">
                <Clock aria-hidden className="mt-0.5 size-4 shrink-0" />
                <span>No answer in two minutes, or a lost connection, sends deny automatically.</span>
              </li>
              <li className="flex items-start gap-2.5">
                <Check aria-hidden className="mt-0.5 size-4 shrink-0" />
                <span>Follow long Mac jobs and see macOS system prompts explained clearly on your phone.</span>
              </li>
            </ul>
          </div>

          <div className="rounded-[22px] border border-white/20 bg-obsidian-0 p-6 text-obsidian-foreground shadow-[0_32px_72px_-24px_rgba(8,9,11,0.55)] sm:p-8">
            <div className="flex flex-wrap items-center justify-between gap-3 border-b border-obsidian-border pb-4">
              <div className="flex items-center gap-2.5">
                <span className="inline-flex size-8 items-center justify-center rounded-lg bg-copper font-mono text-xs font-semibold text-white">
                  !
                </span>
                <div>
                  <p className="text-sm font-semibold text-obsidian-foreground">Coding tool asks to run a command</p>
                  <p className="font-mono text-xs text-obsidian-muted">~/Code/vetro · Demo sped up (real limit 2 min)</p>
                </div>
              </div>
              <span className="rounded-md border border-obsidian-border bg-obsidian-1 px-2.5 py-1 font-mono text-xs tabular-nums text-obsidian-copper">
                {verdict === "pending" ? `${secondsLeft}s left` : verdict}
              </span>
            </div>

            <div
              className="mt-4 h-36 overflow-y-auto rounded-xl border border-obsidian-border bg-obsidian-1 p-4 font-mono text-xs leading-6 text-obsidian-foreground"
              onScroll={handleScroll}
              ref={scrollRef}
              tabIndex={0}
            >
              {COMMAND_LINES.map((line) => (
                <div className="py-1 break-words whitespace-pre-wrap" key={line}>
                  {line}
                </div>
              ))}
              <div className="mt-4 border-t border-obsidian-border pt-2 text-[11px] text-obsidian-copper">
                End of command · 0 hidden control characters
              </div>
            </div>

            {verdict === "pending" ? (
              <div className="mt-4 space-y-3">
                <div className="flex flex-wrap items-center justify-between gap-2 text-xs text-obsidian-muted">
                  <span>
                    {readEnd
                      ? "End of command reached — Approve unlocked."
                      : "Scroll to the bottom of the command to unlock Approve, or let the timer lapse."}
                  </span>
                  {!readEnd ? (
                    <button
                      className="cursor-pointer font-mono text-xs text-obsidian-cobalt underline underline-offset-4"
                      onClick={() => {
                        if (scrollRef.current) {
                          scrollRef.current.scrollTop = scrollRef.current.scrollHeight;
                        }
                        setReadEnd(true);
                      }}
                      type="button"
                    >
                      Jump to end
                    </button>
                  ) : null}
                </div>

                <div className="grid grid-cols-2 gap-3">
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
                    Approve (Face ID)
                  </Button>
                </div>
              </div>
            ) : (
              <div className="mt-4 rounded-xl border border-obsidian-border bg-obsidian-1 p-4" role="status">
                <div className="flex flex-wrap items-center justify-between gap-3">
                  <div>
                    <p className="text-sm font-semibold text-obsidian-foreground">
                      {verdict === "approved"
                        ? "Approved once with fresh Face ID"
                        : verdict === "denied"
                          ? "Denied immediately"
                          : "No answer means no"}
                    </p>
                    <p className="mt-1 text-xs leading-5 text-obsidian-muted">
                      {verdict === "approved"
                        ? "The hook returns allow for this single command and writes a content-free audit entry."
                        : verdict === "denied"
                          ? "The hook returns deny right away. Nothing runs on the Mac."
                          : "The countdown elapsed with no approval. Vetro sent deny to the hook automatically."}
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
      </div>
    </section>
  );
}

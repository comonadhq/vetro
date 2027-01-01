"use client";

import { Input } from "@ui-sdk/react/input";
import { Check, Hand, Lock, ScanSearch, Search } from "lucide-react";
import { useState } from "react";

import { PhoneFrame, ThemeScreen } from "@/components/theme-screen";
import { Button } from "@/components/ui/button";
import { Reveal } from "@/components/ui/reveal";
import { landingScreens } from "@/lib/landing-screens";
import { cn } from "@/lib/utils";

type MenuRow = {
  readonly id: string;
  readonly app: string;
  readonly path: string;
  readonly shortcut: string;
};

const SAMPLE_COMMANDS: readonly MenuRow[] = [
  { id: "textedit-save", app: "TextEdit", path: "File › Save", shortcut: "⌘S" },
  { id: "textedit-pdf", app: "TextEdit", path: "File › Export as PDF…", shortcut: "—" },
  { id: "safari-pdf", app: "Safari", path: "File › Export as PDF…", shortcut: "—" },
  { id: "finder-path", app: "Finder", path: "View › Show Path Bar", shortcut: "⌥⌘P" },
  { id: "notes-check", app: "Notes", path: "Format › Checklist", shortcut: "⇧⌘L" },
];

export function CommandsAskBand() {
  const [query, setQuery] = useState("");
  const [ranCommand, setRanCommand] = useState<string | null>(null);
  const [askView, setAskView] = useState<"step" | "finger">("step");

  const normalized = query.trim().toLowerCase();
  const matches =
    normalized.length === 0
      ? SAMPLE_COMMANDS
      : SAMPLE_COMMANDS.filter(
          (row) => row.app.toLowerCase().includes(normalized) || row.path.toLowerCase().includes(normalized),
        );

  const activeAskScreen = askView === "step" ? landingScreens.askStep : landingScreens.askFinger;

  return (
    <section className="border-b border-border bg-surface-elevated py-14 md:py-20" id="commands">
      <div className="mx-auto max-w-[1200px] px-4 md:px-6">
        <Reveal>
          <div className="max-w-2xl">
            <p className="font-mono text-xs font-medium text-action">Menu Commands &amp; Ask on iPhone</p>
            <h2 className="mt-2.5 font-display text-[clamp(1.9rem,3.8vw,3.15rem)] leading-[0.98] font-semibold tracking-[-0.04em] text-balance">
              Search the menu. Or name the button.
            </h2>
            <p className="mt-3 max-w-[58ch] text-base leading-7 text-muted-foreground">
              Find a command in the front Mac app and run it with a tap. Or turn on Ask, type a control&apos;s exact
              name and confirm the one step Vetro frames.
            </p>
          </div>
        </Reveal>

        <div className="mt-9 grid gap-6 lg:grid-cols-2">
          {/* Left: Real Commands Screenshot + Interactive Menu Search */}
          <Reveal>
            <article className="flex h-full flex-col justify-between overflow-hidden rounded-[20px] border border-border bg-background p-6 sm:p-7">
              <div>
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <p className="font-mono text-xs font-medium text-action">Menu Commands</p>
                  <span className="rounded-md bg-badge px-2 py-0.5 font-mono text-[11px] text-badge-foreground">
                    On-Mac · 0 cloud calls
                  </span>
                </div>
                <h3 className="mt-2.5 text-2xl leading-tight font-semibold tracking-[-0.02em]">
                  Search Mac menus by name.
                </h3>

                <div className="mt-6 flex justify-center">
                  <PhoneFrame className="w-[13.5rem] sm:w-[14.5rem]">
                    <ThemeScreen
                      alt={landingScreens.commands.alt}
                      darkSrc={landingScreens.commands.darkSrc}
                      height={landingScreens.commands.height}
                      lightSrc={landingScreens.commands.lightSrc}
                      sizes="232px"
                      width={landingScreens.commands.width}
                    />
                  </PhoneFrame>
                </div>

                {/* Compact tactile search filter */}
                <div className="mt-6 overflow-hidden rounded-2xl border border-border bg-surface-elevated">
                  <div className="flex items-center gap-2.5 border-b border-border px-3.5">
                    <Search aria-hidden className="size-4 shrink-0 text-muted-foreground" />
                    <Input
                      aria-label="Filter sample Mac menu commands"
                      className="h-10 w-full border-0 bg-transparent text-sm text-foreground placeholder:text-muted-foreground focus-visible:outline-none"
                      onValueChange={(value) => {
                        setQuery(value);
                        setRanCommand(null);
                      }}
                      placeholder="Try filtering… (e.g. Save, PDF, Path Bar)"
                      type="search"
                      value={query}
                    />
                  </div>

                  <ul className="divide-y divide-border">
                    {matches.length === 0 ? (
                      <li className="px-4 py-4 text-xs text-muted-foreground">
                        No matching menu item. Bookmarks, history, and recent files never leave your Mac.
                      </li>
                    ) : (
                      matches.slice(0, 4).map((row) => {
                        const active = ranCommand === `${row.app} › ${row.path}`;
                        return (
                          <li
                            className={cn(
                              "flex items-center justify-between gap-3 px-4 py-2 transition-colors",
                              active ? "bg-action/8" : "hover:bg-background/70",
                            )}
                            key={row.id}
                          >
                            <p className="truncate text-xs font-medium text-foreground sm:text-sm">
                              <span className="text-muted-foreground">{row.app} › </span>
                              {row.path}
                            </p>
                            <Button
                              className="h-7 shrink-0 rounded-lg px-2.5 font-mono text-[11px]"
                              onClick={() => setRanCommand(`${row.app} › ${row.path}`)}
                              size="sm"
                              type="button"
                              variant={active ? "default" : "outline"}
                            >
                              {active ? "Ran" : row.shortcut !== "—" ? `${row.shortcut} · Run` : "Run"}
                            </Button>
                          </li>
                        );
                      })
                    )}
                  </ul>
                </div>
              </div>

              <div className="mt-5 border-t border-border pt-4 text-xs leading-5 text-muted-foreground">
                {ranCommand ? (
                  <p className="flex items-center gap-2 font-medium text-action" role="status">
                    <Check aria-hidden className="size-3.5 shrink-0" />
                    <span>Ran {ranCommand}. Only a tap runs a command; Return never does.</span>
                  </p>
                ) : (
                  <p>Pin the ones you use. Only a tap runs a command; Return never does.</p>
                )}
              </div>
            </article>
          </Reveal>

          {/* Right: Real Ask Screenshots — Framed Target vs Hand-Only Guard */}
          <Reveal delayMs={70}>
            <article className="flex h-full flex-col justify-between overflow-hidden rounded-[20px] border border-border bg-background p-6 sm:p-7">
              <div>
                <div className="flex flex-wrap items-center justify-between gap-2">
                  <p className="font-mono text-xs font-medium text-action">Exact-name Ask · Beta</p>
                  <span className="rounded-md bg-badge px-2 py-0.5 font-mono text-[11px] text-badge-foreground">
                    Off by default · Face ID
                  </span>
                </div>
                <h3 className="mt-2.5 text-2xl leading-tight font-semibold tracking-[-0.02em]">
                  See it framed before you tap Do It.
                </h3>

                {/* Real screenshot switch: Framed action vs Sensitive hand-only control */}
                <div className="mt-4 flex flex-wrap gap-2">
                  <Button
                    aria-pressed={askView === "step"}
                    className="h-8 rounded-lg text-xs"
                    onClick={() => setAskView("step")}
                    size="sm"
                    type="button"
                    variant={askView === "step" ? "default" : "outline"}
                  >
                    <ScanSearch aria-hidden className="size-3.5" />
                    Framed target → Do It
                  </Button>
                  <Button
                    aria-pressed={askView === "finger"}
                    className="h-8 rounded-lg text-xs"
                    onClick={() => setAskView("finger")}
                    size="sm"
                    type="button"
                    variant={askView === "finger" ? "default" : "outline"}
                  >
                    <Hand aria-hidden className="size-3.5" />
                    Sensitive step → Your finger
                  </Button>
                </div>

                <div className="mt-6 flex justify-center">
                  <PhoneFrame className="w-[13.5rem] sm:w-[14.5rem]">
                    <ThemeScreen
                      alt={activeAskScreen.alt}
                      darkSrc={activeAskScreen.darkSrc}
                      height={activeAskScreen.height}
                      lightSrc={activeAskScreen.lightSrc}
                      sizes="232px"
                      width={activeAskScreen.width}
                    />
                  </PhoneFrame>
                </div>

                <div className="mt-6 rounded-xl border border-border bg-surface-elevated p-4">
                  <p className="text-sm font-semibold text-foreground">
                    {askView === "step"
                      ? "See it framed before you tap Do It."
                      : "Share, Send, Delete and Pay stay with your finger."}
                  </p>
                  <p className="mt-1 text-xs leading-5 text-muted-foreground sm:text-sm sm:leading-6">
                    {askView === "step"
                      ? "Type a control's exact name. Vetro highlights it in an orange frame and waits for you to confirm. Not the right one? Tap Not This."
                      : "Vetro frames the control and you tap it. Ask doesn't read terminals, System Settings, password apps or macOS prompts."}
                  </p>
                </div>
              </div>

              <div className="mt-5 flex items-start gap-2.5 border-t border-border pt-4 text-xs leading-5 text-muted-foreground">
                <Lock aria-hidden className="mt-0.5 size-4 shrink-0 text-foreground" />
                <span>
                  Ask is off until you turn it on at the Mac. Vetro asks for Face ID or Touch ID once per visit. No
                  answer in two minutes means no.
                </span>
              </div>
            </article>
          </Reveal>
        </div>
      </div>
    </section>
  );
}

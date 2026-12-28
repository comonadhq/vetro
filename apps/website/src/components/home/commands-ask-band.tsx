"use client";

import { Input } from "@ui-sdk/react/input";
import { Check, Command, Lock, Search } from "lucide-react";
import { useState } from "react";

import { Button } from "@/components/ui/button";
import { cn } from "@/lib/utils";

type MenuRow = {
  readonly id: string;
  readonly app: string;
  readonly path: string;
  readonly shortcut: string;
};

const SAMPLE_COMMANDS: readonly MenuRow[] = [
  { id: "xcode-build", app: "Xcode", path: "Product › Build", shortcut: "⌘B" },
  { id: "safari-pdf", app: "Safari", path: "File › Export as PDF…", shortcut: "—" },
  { id: "finder-path", app: "Finder", path: "View › Show Path Bar", shortcut: "⌥⌘P" },
  { id: "preview-size", app: "Preview", path: "Tools › Adjust Size…", shortcut: "—" },
  { id: "notes-check", app: "Notes", path: "Format › Checklist", shortcut: "⇧⌘L" },
];

export function CommandsAskBand() {
  const [query, setQuery] = useState("");
  const [ranCommand, setRanCommand] = useState<string | null>(null);
  const [askConfirmed, setAskConfirmed] = useState(false);

  const normalized = query.trim().toLowerCase();
  const matches =
    normalized.length === 0
      ? SAMPLE_COMMANDS
      : SAMPLE_COMMANDS.filter(
          (row) => row.app.toLowerCase().includes(normalized) || row.path.toLowerCase().includes(normalized),
        );

  return (
    <section className="border-b border-border bg-surface-elevated py-20 md:py-36" id="commands">
      <div className="mx-auto max-w-[1200px] px-4 md:px-6">
        <div className="max-w-2xl">
          <p className="font-mono text-xs font-medium text-action">Menu Commands &amp; Local Ask</p>
          <h2 className="mt-3 font-display text-[clamp(2.25rem,5vw,4.5rem)] leading-[0.94] font-semibold tracking-[-0.045em] text-balance">
            Find any menu command, and Ask.
          </h2>
          <p className="mt-4 max-w-[62ch] text-[17px] leading-7 text-muted-foreground">
            Search the active Mac app&apos;s menus by name without hunting through nested bars. Or type an exact control
            name in Ask, review the highlighted target on screen, and approve one step at a time.
          </p>
        </div>

        <div className="mt-12 grid gap-px overflow-hidden rounded-[20px] border border-border bg-border lg:grid-cols-2">
          <div className="flex flex-col justify-between bg-surface-elevated p-6 sm:p-8">
            <div>
              <div className="flex items-center justify-between gap-2">
                <p className="font-mono text-xs font-medium text-muted-foreground">Commands · On-Mac menu search</p>
                <span className="font-mono text-xs text-action">0 cloud calls</span>
              </div>

              <div className="mt-4 flex items-center gap-2 rounded-xl border border-border bg-background px-3">
                <Search aria-hidden className="size-4 shrink-0 text-muted-foreground" />
                <Input
                  aria-label="Filter sample Mac menu commands"
                  className="h-11 w-full border-0 bg-transparent text-sm text-foreground placeholder:text-muted-foreground focus-visible:outline-none"
                  onValueChange={(value) => {
                    setQuery(value);
                    setRanCommand(null);
                  }}
                  placeholder="Try “Export”, “Build”, or “Path Bar”"
                  type="search"
                  value={query}
                />
              </div>

              <ul className="mt-4 divide-y divide-border rounded-xl border border-border bg-background">
                {matches.length === 0 ? (
                  <li className="px-4 py-5 text-sm text-muted-foreground">
                    No matching menu command. Bookmarks, browsing history, and recent documents never leave your Mac.
                  </li>
                ) : (
                  matches.map((row) => (
                    <li className="flex items-center justify-between gap-3 px-4 py-3" key={row.id}>
                      <div className="min-w-0">
                        <p className="truncate text-sm font-medium text-foreground">
                          <span className="text-muted-foreground">{row.app} › </span>
                          {row.path}
                        </p>
                      </div>
                      <Button
                        className="h-8 shrink-0 rounded-lg px-3 font-mono text-xs"
                        onClick={() => setRanCommand(`${row.app} › ${row.path}`)}
                        size="sm"
                        type="button"
                        variant="outline"
                      >
                        {row.shortcut !== "—" ? `${row.shortcut} · Run` : "Tap to run"}
                      </Button>
                    </li>
                  ))
                )}
              </ul>

              {ranCommand ? (
                <p className="mt-3 flex items-center gap-2 text-xs font-medium text-action" role="status">
                  <Check aria-hidden className="size-3.5" />
                  <span>Ran {ranCommand} inside the Mac input gate. Return runs nothing by design.</span>
                </p>
              ) : (
                <p className="mt-3 text-xs leading-5 text-muted-foreground">
                  Only a tap runs a command. Keep favourite commands right in your per-app shortcut bar.
                </p>
              )}
            </div>
          </div>

          <div className="flex flex-col justify-between bg-background p-6 sm:p-8">
            <div>
              <div className="flex items-center justify-between gap-2">
                <p className="font-mono text-xs font-medium text-caution">Ask · Exact-name control review</p>
                <span className="font-mono text-xs text-muted-foreground">Off by default</span>
              </div>
              <h3 className="mt-3 text-2xl leading-tight font-semibold tracking-[-0.02em]">
                Every step is framed on screen before you press Do It.
              </h3>
              <p className="mt-3 text-sm leading-6 text-muted-foreground">
                Ask reads control names in the front window only after you start a task with Face ID. Vetro highlights
                the exact match, checks that nothing moved, and keeps send, delete, pay, terminals, System Settings,
                and password apps strictly for your own hand.
              </p>

              <div className="mt-6 rounded-xl border border-border bg-surface-elevated p-4">
                <div className="flex items-center justify-between gap-2 font-mono text-xs text-muted-foreground">
                  <span className="inline-flex items-center gap-1.5">
                    <Command aria-hidden className="size-3.5" />
                    Ask: &ldquo;Next Page&rdquo;
                  </span>
                  <span className="text-caution">Exact match · 1 control</span>
                </div>

                <div className="mt-3 flex items-center justify-between gap-3 rounded-lg border-2 border-copper bg-background px-3.5 py-3">
                  <div>
                    <p className="text-sm font-semibold text-foreground">Button: Next Page</p>
                    <p className="text-xs text-muted-foreground">Preview · verified visible in front window</p>
                  </div>
                  <Button
                    className={cn(
                      "h-9 shrink-0 rounded-lg px-4 text-xs font-semibold text-white",
                      askConfirmed ? "bg-cobalt hover:bg-cobalt-pressed" : "bg-copper hover:bg-copper-pressed",
                    )}
                    onClick={() => setAskConfirmed((prev) => !prev)}
                    size="sm"
                    type="button"
                  >
                    {askConfirmed ? "Step done · Reset" : "Do It"}
                  </Button>
                </div>
              </div>
            </div>

            <div className="mt-6 flex items-start gap-2.5 border-t border-border pt-4 text-xs leading-5 text-muted-foreground">
              <Lock aria-hidden className="mt-0.5 size-4 shrink-0 text-foreground" />
              <span>
                Terminals, System Settings, password managers, macOS prompts, and Vetro windows are never Ask targets.
              </span>
            </div>
          </div>
        </div>
      </div>
    </section>
  );
}

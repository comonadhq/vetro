"use client";

import { Check, Copy, Printer } from "lucide-react";
import { useEffect, useRef, useState } from "react";

import { Button } from "@/components/ui/button";
import { Reveal } from "@/components/ui/reveal";
import {
  SegmentedControl,
  SegmentedControlIndicator,
  SegmentedControlItem,
} from "@/components/ui/segmented-control";
import { WaitlistForm } from "@/components/ui/waitlist-form";
import type { MacRelease } from "@/lib/mac-release";
import { buildPlate } from "@/lib/waitlist/blueprint";
import {
  defaultPlateChoices,
  type ClientDevice,
  type MacHardware,
  type NetworkRoute,
  type PlateChoices,
  type WorkflowFocus,
} from "@/lib/waitlist/schema";

const MAC_OPTIONS: readonly { readonly value: MacHardware; readonly label: string }[] = [
  { value: "mac-mini", label: "Mac mini" },
  { value: "macbook", label: "MacBook" },
  { value: "multi-mac", label: "Multiple Macs" },
];

const DEVICE_OPTIONS: readonly { readonly value: ClientDevice; readonly label: string }[] = [
  { value: "iphone", label: "iPhone" },
  { value: "ipad", label: "iPad" },
  { value: "both", label: "Both" },
];

const ROUTE_OPTIONS: readonly { readonly value: NetworkRoute; readonly label: string }[] = [
  { value: "tailscale", label: "Tailscale" },
  { value: "cloudflare", label: "Cloudflare" },
  { value: "wifi", label: "Local Wi-Fi" },
];

const WORKFLOW_OPTIONS: readonly { readonly value: WorkflowFocus; readonly label: string }[] = [
  { value: "agents", label: "Approvals & voice" },
  { value: "workspace", label: "Pointer & Touch" },
  { value: "care", label: "Care & Unlock" },
];

export function SetupBlueprintBand({ release }: { readonly release: MacRelease }) {
  const [choices, setChoices] = useState<PlateChoices>(defaultPlateChoices);
  const [copied, setCopied] = useState(false);
  const copyTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null);

  useEffect(() => {
    return () => {
      if (copyTimerRef.current !== null) {
        clearTimeout(copyTimerRef.current);
      }
    };
  }, []);

  const plate = buildPlate(choices, release);

  async function handleCopy() {
    try {
      await navigator.clipboard.writeText(plate.plainText);
      setCopied(true);
      if (copyTimerRef.current !== null) {
        clearTimeout(copyTimerRef.current);
      }
      copyTimerRef.current = setTimeout(() => {
        setCopied(false);
        copyTimerRef.current = null;
      }, 2000);
    } catch {
      setCopied(false);
    }
  }

  return (
    <section className="border-b border-border bg-background py-14 md:py-20" id="blueprint">
      <div className="mx-auto max-w-[1200px] px-4 md:px-6">
        <Reveal>
          <div className="no-print max-w-2xl">
            <p className="font-mono text-xs font-medium text-action">Free setup guide</p>
            <h2 className="mt-2.5 font-display text-[clamp(1.9rem,3.8vw,3.15rem)] leading-[0.98] font-semibold tracking-[-0.04em] text-balance">
              Get your Mac ready to ask.
            </h2>
            <p className="mt-3 max-w-[58ch] text-base leading-7 text-muted-foreground">
              Pick your Mac, device and route. Get the exact steps for approvals away from home and voice at your Mac.
              Copy or print the guide now, or email it to yourself.
            </p>
          </div>
        </Reveal>

        <article className="print-plate mt-8 overflow-hidden rounded-[20px] border border-border bg-surface-elevated">
          <div aria-hidden className="vetro-edge-prism h-[2px] w-full" />

          {/* Compact integrated 2x2 selector bar */}
          <div className="no-print grid gap-4 border-b border-border bg-background/70 p-4 sm:px-7 sm:py-5 lg:grid-cols-2">
            <div className="min-w-0">
              <p className="mb-1.5 font-mono text-[11px] font-medium text-muted-foreground">Mac</p>
              <SegmentedControl
                aria-label="Choose your Mac hardware"
                className="max-w-full flex-wrap sm:flex-nowrap"
                onValueChange={(value) => {
                  if (value === "mac-mini" || value === "macbook" || value === "multi-mac") {
                    setChoices((prev) => ({ ...prev, mac: value }));
                  }
                }}
                value={choices.mac}
              >
                <SegmentedControlIndicator />
                {MAC_OPTIONS.map((opt) => (
                  <SegmentedControlItem className="flex-1 px-2 text-xs" key={opt.value} value={opt.value}>
                    {opt.label}
                  </SegmentedControlItem>
                ))}
              </SegmentedControl>
            </div>

            <div className="min-w-0">
              <p className="mb-1.5 font-mono text-[11px] font-medium text-muted-foreground">Device</p>
              <SegmentedControl
                aria-label="Choose your iPhone or iPad"
                className="max-w-full flex-wrap sm:flex-nowrap"
                onValueChange={(value) => {
                  if (value === "iphone" || value === "ipad" || value === "both") {
                    setChoices((prev) => ({ ...prev, device: value }));
                  }
                }}
                value={choices.device}
              >
                <SegmentedControlIndicator />
                {DEVICE_OPTIONS.map((opt) => (
                  <SegmentedControlItem className="flex-1 px-2 text-xs" key={opt.value} value={opt.value}>
                    {opt.label}
                  </SegmentedControlItem>
                ))}
              </SegmentedControl>
            </div>

            <div className="min-w-0">
              <p className="mb-1.5 font-mono text-[11px] font-medium text-muted-foreground">Route</p>
              <SegmentedControl
                aria-label="Choose your remote network route"
                className="max-w-full flex-wrap sm:flex-nowrap"
                onValueChange={(value) => {
                  if (value === "tailscale" || value === "cloudflare" || value === "wifi") {
                    setChoices((prev) => ({ ...prev, route: value }));
                  }
                }}
                value={choices.route}
              >
                <SegmentedControlIndicator />
                {ROUTE_OPTIONS.map((opt) => (
                  <SegmentedControlItem className="flex-1 px-2 text-xs" key={opt.value} value={opt.value}>
                    {opt.label}
                  </SegmentedControlItem>
                ))}
              </SegmentedControl>
            </div>

            <div className="min-w-0">
              <p className="mb-1.5 font-mono text-[11px] font-medium text-muted-foreground">Focus</p>
              <SegmentedControl
                aria-label="Choose your primary workflow"
                className="max-w-full flex-wrap sm:flex-nowrap"
                onValueChange={(value) => {
                  if (value === "agents" || value === "workspace" || value === "care") {
                    setChoices((prev) => ({ ...prev, workflow: value }));
                  }
                }}
                value={choices.workflow}
              >
                <SegmentedControlIndicator />
                {WORKFLOW_OPTIONS.map((opt) => (
                  <SegmentedControlItem className="flex-1 px-2 text-xs" key={opt.value} value={opt.value}>
                    {opt.label}
                  </SegmentedControlItem>
                ))}
              </SegmentedControl>
            </div>
          </div>

          <div className="p-6 sm:p-8">
            <div className="flex flex-wrap items-start justify-between gap-4 border-b border-border pb-6">
              <div>
                <div className="flex flex-wrap items-center gap-2 font-mono text-xs">
                  <span className="rounded-md bg-badge px-2 py-0.5 font-semibold text-badge-foreground">
                    {plate.code}
                  </span>
                  <span className="text-muted-foreground">{plate.releaseLabel}</span>
                  <span className="text-muted-foreground">·</span>
                  <span className="text-muted-foreground">{plate.routerPorts}</span>
                </div>
                <h3 className="mt-2.5 text-xl leading-tight font-semibold tracking-[-0.02em] sm:text-2xl">
                  {plate.title}
                </h3>
                <p className="mt-1.5 text-sm leading-6 text-muted-foreground">{plate.subtitle}</p>
              </div>

              <div className="no-print flex items-center gap-2">
                <Button onClick={handleCopy} size="sm" type="button" variant="outline">
                  {copied ? <Check aria-hidden className="size-4 text-action" /> : <Copy aria-hidden className="size-4" />}
                  <span>{copied ? "Copied" : "Copy guide"}</span>
                </Button>
                <Button onClick={() => window.print()} size="sm" type="button" variant="outline">
                  <Printer aria-hidden className="size-4" />
                  <span>Print A4</span>
                </Button>
              </div>
            </div>

            <div className="mt-6 grid gap-6 lg:grid-cols-[0.9fr_1.1fr]">
              <div className="min-w-0 space-y-5">
                <div>
                  <p className="font-mono text-xs font-medium text-muted-foreground">Connection routes</p>
                  <ol className="mt-2.5 divide-y divide-border overflow-hidden rounded-xl border border-border bg-background">
                    {plate.routeOrder.map((hop) => (
                      <li className="flex items-center justify-between gap-3 px-4 py-2.5 text-sm" key={hop.order}>
                        <div>
                          <p className="font-medium text-foreground">
                            <span className="font-mono text-xs text-muted-foreground">0{hop.order} </span>
                            {hop.label}
                          </p>
                          <p className="mt-0.5 text-xs text-muted-foreground">{hop.transport}</p>
                        </div>
                        <span
                          className={
                            hop.active
                              ? "shrink-0 font-mono text-xs font-medium text-action"
                              : "shrink-0 font-mono text-xs text-muted-foreground"
                          }
                        >
                          {hop.active ? "In your guide" : "Not selected"}
                        </span>
                      </li>
                    ))}
                  </ol>
                </div>

                <div>
                  <p className="font-mono text-xs font-medium text-muted-foreground">macOS permissions</p>
                  <ul className="mt-2.5 divide-y divide-border overflow-hidden rounded-xl border border-border bg-background">
                    {plate.permissions.map((perm) => (
                      <li className="px-4 py-2.5 text-sm" key={perm.name}>
                        <div className="flex items-center justify-between gap-2">
                          <span className="font-medium text-foreground">{perm.name}</span>
                          <span className="font-mono text-xs text-muted-foreground">{perm.required}</span>
                        </div>
                        <p className="mt-1 text-xs leading-5 text-muted-foreground">{perm.reason}</p>
                      </li>
                    ))}
                  </ul>
                </div>
              </div>

              <div className="min-w-0">
                <p className="font-mono text-xs font-medium text-muted-foreground">Setup steps</p>
                <ol className="mt-2.5 space-y-2.5">
                  {plate.steps.map((step) => (
                    <li className="rounded-xl border border-border bg-background p-4" key={step.number}>
                      <p className="text-sm font-semibold text-foreground">
                        <span className="font-mono text-xs text-action">0{step.number} </span>
                        {step.title}
                      </p>
                      <p className="mt-1 text-sm leading-6 text-muted-foreground">{step.detail}</p>
                      {step.command ? (
                        <pre className="mt-2 overflow-x-auto rounded-lg bg-obsidian-0 px-3 py-2 font-mono text-xs text-obsidian-foreground">
                          {step.command}
                        </pre>
                      ) : null}
                    </li>
                  ))}
                </ol>

                <div className="print-block mt-3.5 rounded-xl border-l-[3px] border-l-copper bg-background px-4 py-3 text-sm leading-6">
                  <span className="font-semibold text-foreground">Before you buy: </span>
                  <span className="text-muted-foreground">{plate.finalCheck}</span>
                </div>
              </div>
            </div>

            <div className="no-print mt-7 border-t border-border pt-6">
              <div className="grid gap-5 lg:grid-cols-[0.85fr_1.15fr] lg:items-center">
                <div className="min-w-0">
                  <p className="font-mono text-xs font-medium text-caution">Save guide {plate.code}</p>
                  <h4 className="mt-1 text-lg font-semibold tracking-[-0.02em] sm:text-xl">
                    Keep this guide. Hear when Vetro launches.
                  </h4>
                  <p className="mt-1 text-sm leading-6 text-muted-foreground">
                    We send a quick confirmation email first, then deliver guide {plate.code} and write when Vetro
                    launches on the App Store.
                  </p>
                </div>
                <WaitlistForm
                  buttonLabel="Email me my guide"
                  choices={choices}
                  placeholder="you@domain.com"
                  source="blueprint"
                  tone="plate"
                />
              </div>
            </div>
          </div>
        </article>
      </div>
    </section>
  );
}

"use client";

import { Check, Copy, Printer } from "lucide-react";
import { useEffect, useRef, useState } from "react";

import { Button } from "@/components/ui/button";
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
  { value: "mac-mini", label: "Headless Mac mini" },
  { value: "macbook", label: "MacBook" },
  { value: "multi-mac", label: "Multiple Macs" },
];

const DEVICE_OPTIONS: readonly { readonly value: ClientDevice; readonly label: string }[] = [
  { value: "iphone", label: "iPhone" },
  { value: "ipad", label: "iPad" },
  { value: "both", label: "iPhone & iPad" },
];

const ROUTE_OPTIONS: readonly { readonly value: NetworkRoute; readonly label: string }[] = [
  { value: "tailscale", label: "Tailscale in Vetro" },
  { value: "cloudflare", label: "Cloudflare Tunnel" },
  { value: "wifi", label: "Local Wi-Fi" },
];

const WORKFLOW_OPTIONS: readonly { readonly value: WorkflowFocus; readonly label: string }[] = [
  { value: "agents", label: "Coding approvals" },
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
    <section className="border-b border-border bg-surface-elevated py-20 md:py-36" id="blueprint">
      <div className="mx-auto max-w-[1200px] px-4 md:px-6">
        <div className="no-print max-w-2xl">
          <p className="font-mono text-xs font-medium text-action">Ungated setup blueprint</p>
          <h2 className="mt-3 font-display text-[clamp(2.25rem,5vw,4.5rem)] leading-[0.94] font-semibold tracking-[-0.045em] text-balance">
            Your Remote Mac Setup Plate.
          </h2>
          <p className="mt-4 max-w-[62ch] text-[17px] leading-7 text-muted-foreground">
            Pick your Mac, device, route, and primary workflow. The full specification plate updates at once — Copy and
            A4 Print work with no email. Email yourself a permanent copy to join the Vetro 1.0 App Store release list.
          </p>
        </div>

        <div className="no-print mt-10 grid gap-4 md:grid-cols-2">
          <div>
            <p className="mb-2 font-mono text-xs font-medium text-muted-foreground">1. Mac</p>
            <SegmentedControl
              aria-label="Choose your Mac hardware"
              onValueChange={(value) => {
                if (value === "mac-mini" || value === "macbook" || value === "multi-mac") {
                  setChoices((prev) => ({ ...prev, mac: value }));
                }
              }}
              value={choices.mac}
            >
              <SegmentedControlIndicator />
              {MAC_OPTIONS.map((opt) => (
                <SegmentedControlItem key={opt.value} value={opt.value}>
                  {opt.label}
                </SegmentedControlItem>
              ))}
            </SegmentedControl>
          </div>

          <div>
            <p className="mb-2 font-mono text-xs font-medium text-muted-foreground">2. Device</p>
            <SegmentedControl
              aria-label="Choose your iPhone or iPad"
              onValueChange={(value) => {
                if (value === "iphone" || value === "ipad" || value === "both") {
                  setChoices((prev) => ({ ...prev, device: value }));
                }
              }}
              value={choices.device}
            >
              <SegmentedControlIndicator />
              {DEVICE_OPTIONS.map((opt) => (
                <SegmentedControlItem key={opt.value} value={opt.value}>
                  {opt.label}
                </SegmentedControlItem>
              ))}
            </SegmentedControl>
          </div>

          <div>
            <p className="mb-2 font-mono text-xs font-medium text-muted-foreground">3. Remote route</p>
            <SegmentedControl
              aria-label="Choose your remote network route"
              onValueChange={(value) => {
                if (value === "tailscale" || value === "cloudflare" || value === "wifi") {
                  setChoices((prev) => ({ ...prev, route: value }));
                }
              }}
              value={choices.route}
            >
              <SegmentedControlIndicator />
              {ROUTE_OPTIONS.map((opt) => (
                <SegmentedControlItem key={opt.value} value={opt.value}>
                  {opt.label}
                </SegmentedControlItem>
              ))}
            </SegmentedControl>
          </div>

          <div>
            <p className="mb-2 font-mono text-xs font-medium text-muted-foreground">4. Focus</p>
            <SegmentedControl
              aria-label="Choose your primary workflow"
              onValueChange={(value) => {
                if (value === "agents" || value === "workspace" || value === "care") {
                  setChoices((prev) => ({ ...prev, workflow: value }));
                }
              }}
              value={choices.workflow}
            >
              <SegmentedControlIndicator />
              {WORKFLOW_OPTIONS.map((opt) => (
                <SegmentedControlItem key={opt.value} value={opt.value}>
                  {opt.label}
                </SegmentedControlItem>
              ))}
            </SegmentedControl>
          </div>
        </div>

        <article className="print-plate mt-8 overflow-hidden rounded-[20px] border border-border bg-background">
          <div aria-hidden className="vetro-edge-prism h-[2px] w-full" />

          <div className="p-6 sm:p-8 lg:p-10">
            <div className="flex flex-wrap items-start justify-between gap-4 border-b border-border pb-6">
              <div>
                <div className="flex flex-wrap items-center gap-2 font-mono text-xs">
                  <span className="rounded-md bg-badge px-2 py-0.5 font-semibold text-badge-foreground">
                    {plate.code}
                  </span>
                  <span className="text-muted-foreground">{plate.releaseLabel}</span>
                  <span className="text-muted-foreground">·</span>
                  <span className="text-muted-foreground">{plate.routerPorts}</span>
                  <span className="text-muted-foreground">·</span>
                  <span className="text-muted-foreground">{plate.accountNeeded}</span>
                </div>
                <h3 className="mt-3 text-2xl leading-tight font-semibold tracking-[-0.02em] sm:text-3xl">
                  {plate.title}
                </h3>
                <p className="mt-2 text-sm leading-6 text-muted-foreground sm:text-base">{plate.subtitle}</p>
              </div>

              <div className="no-print flex items-center gap-2">
                <Button onClick={handleCopy} size="sm" type="button" variant="outline">
                  {copied ? <Check aria-hidden className="size-4 text-action" /> : <Copy aria-hidden className="size-4" />}
                  <span>{copied ? "Copied plate" : "Copy plate"}</span>
                </Button>
                <Button onClick={() => window.print()} size="sm" type="button" variant="outline">
                  <Printer aria-hidden className="size-4" />
                  <span>Print A4</span>
                </Button>
              </div>
            </div>

            <div className="mt-6 grid gap-6 lg:grid-cols-[0.95fr_1.05fr]">
              <div className="space-y-6">
                <div>
                  <p className="font-mono text-xs font-medium text-muted-foreground">Failover route order</p>
                  <ol className="mt-3 divide-y divide-border overflow-hidden rounded-xl border border-border bg-surface-elevated">
                    {plate.routeOrder.map((hop) => (
                      <li className="flex items-center justify-between gap-3 px-4 py-3 text-sm" key={hop.order}>
                        <div>
                          <p className="font-medium text-foreground">
                            <span className="font-mono text-xs text-muted-foreground">0{hop.order} </span>
                            {hop.label}
                          </p>
                          <p className="mt-0.5 text-xs text-muted-foreground">
                            {hop.transport} · {hop.encryption}
                          </p>
                        </div>
                        <span
                          className={
                            hop.active
                              ? "shrink-0 font-mono text-xs font-medium text-action"
                              : "shrink-0 font-mono text-xs text-muted-foreground"
                          }
                        >
                          {hop.active ? "Active" : "Standby"}
                        </span>
                      </li>
                    ))}
                  </ol>
                </div>

                <div>
                  <p className="font-mono text-xs font-medium text-muted-foreground">macOS permissions &amp; reasons</p>
                  <ul className="mt-3 divide-y divide-border overflow-hidden rounded-xl border border-border bg-surface-elevated">
                    {plate.permissions.map((perm) => (
                      <li className="px-4 py-3 text-sm" key={perm.name}>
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

              <div>
                <p className="font-mono text-xs font-medium text-muted-foreground">Numbered setup steps</p>
                <ol className="mt-3 space-y-3">
                  {plate.steps.map((step) => (
                    <li className="rounded-xl border border-border bg-surface-elevated p-4" key={step.number}>
                      <p className="text-sm font-semibold text-foreground">
                        <span className="font-mono text-xs text-action">0{step.number} </span>
                        {step.title}
                      </p>
                      <p className="mt-1.5 text-sm leading-6 text-muted-foreground">{step.detail}</p>
                      {step.command ? (
                        <pre className="mt-2.5 overflow-x-auto rounded-lg bg-obsidian-0 px-3 py-2 font-mono text-xs text-obsidian-foreground">
                          {step.command}
                        </pre>
                      ) : null}
                    </li>
                  ))}
                </ol>

                <div className="print-block mt-4 rounded-xl border-l-[3px] border-l-copper bg-surface-elevated px-4 py-3.5 text-sm leading-6">
                  <span className="font-semibold text-foreground">Final check: </span>
                  <span className="text-muted-foreground">{plate.finalCheck}</span>
                </div>
              </div>
            </div>

            <div className="no-print mt-8 border-t border-border pt-7">
              <div className="grid gap-6 lg:grid-cols-[0.85fr_1.15fr] lg:items-center">
                <div>
                  <p className="font-mono text-xs font-medium text-caution">Save plate {plate.code}</p>
                  <h4 className="mt-1.5 text-xl font-semibold tracking-[-0.02em]">
                    Email me this plate &amp; notify me on v1.0 launch.
                  </h4>
                  <p className="mt-1.5 text-sm leading-6 text-muted-foreground">
                    We send a confirmation email first, then deliver plate {plate.code} and alert you when Vetro for
                    iPhone and iPad launches on the App Store.
                  </p>
                </div>
                <WaitlistForm
                  buttonLabel="Email me this plate"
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

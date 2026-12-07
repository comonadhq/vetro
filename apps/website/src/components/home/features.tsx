"use client";

import { Collapsible, CollapsiblePanel, CollapsibleTrigger } from "@ui-sdk/react/collapsible";
import { Check, ChevronDown } from "lucide-react";

import { RichText } from "@/components/rich-text";
import { curious, plans, plansHeading, plansSubheading } from "@/lib/features";
import { cn } from "@/lib/utils";

export function Plans() {
  return (
    <section className="border-b border-border bg-surface/50 py-16 md:py-24" id="plans">
      <div className="mx-auto max-w-6xl px-4 md:px-6">
        <div className="mx-auto max-w-2xl text-center">
          <p className="font-mono text-xs tracking-wide text-muted-foreground uppercase">Pricing</p>
          <h2 className="mt-3 text-3xl leading-[1.08] font-semibold tracking-tight text-balance sm:text-5xl">
            {plansHeading}
          </h2>
          <p className="mt-3 text-base leading-7 text-muted-foreground sm:text-lg">{plansSubheading}</p>
        </div>

        <ul className="mt-10 grid gap-5 lg:grid-cols-3">
          {plans.map((plan) => (
            <li
              className={cn(
                "flex flex-col justify-between rounded-3xl border p-7 sm:p-8",
                plan.featured
                  ? "border-foreground/30 bg-surface-elevated shadow-[0_20px_60px_-24px_rgba(0,0,0,0.2)] dark:border-white/25 dark:shadow-[0_24px_64px_-24px_rgba(0,0,0,0.85)]"
                  : "border-border bg-surface-elevated/80",
              )}
              key={plan.title}
            >
              <div>
                <div className="flex items-baseline justify-between gap-3">
                  <h3 className="text-lg font-semibold tracking-tight">{plan.title}</h3>
                  {plan.featured ? (
                    <span className="rounded-full border border-border bg-surface px-2.5 py-0.5 font-mono text-[11px] text-foreground">
                      Multi-Mac
                    </span>
                  ) : null}
                </div>
                <p className="mt-4 text-4xl font-bold tracking-tight">{plan.price}</p>
                <p className="mt-1 text-sm text-muted-foreground">{plan.cadence}</p>
                {plan.body.length > 0 ? (
                  <p className="mt-4 text-sm leading-6 text-muted-foreground">
                    <RichText runs={plan.body} />
                  </p>
                ) : null}
              </div>
              <ul className="mt-6 space-y-2.5 border-t border-border pt-5 text-sm">
                {plan.highlights.map((highlight) => (
                  <li className="flex items-start gap-2.5 text-muted-foreground" key={highlight}>
                    <Check aria-hidden className="mt-0.5 size-4 shrink-0 text-foreground" />
                    <span>{highlight}</span>
                  </li>
                ))}
              </ul>
            </li>
          ))}
        </ul>
      </div>
    </section>
  );
}

export function Curious() {
  return (
    <section className="border-b border-border py-10" id="privacy">
      <div className="mx-auto max-w-6xl px-4 md:px-6">
        <Collapsible className="rounded-2xl border border-border bg-surface px-6 py-5">
          <CollapsibleTrigger className="flex w-full cursor-pointer items-center justify-between gap-4 text-left text-base font-semibold tracking-tight data-open:[&>svg]:rotate-180">
            <span>For the curious: encryption, routes, signed updates and security</span>
            <ChevronDown
              aria-hidden
              className="size-4 shrink-0 text-muted-foreground transition-transform duration-200"
            />
          </CollapsibleTrigger>
          <CollapsiblePanel hiddenUntilFound>
            <div className="mt-5 grid gap-6 border-t border-border pt-6 md:grid-cols-2">
              {curious.map((section) => (
                <div key={section.heading}>
                  <p className="font-mono text-xs tracking-wide text-muted-foreground uppercase">{section.heading}</p>
                  <p className="mt-2 text-sm leading-6 text-muted-foreground sm:text-base sm:leading-7">
                    <RichText runs={section.runs} />
                  </p>
                </div>
              ))}
            </div>
          </CollapsiblePanel>
        </Collapsible>
      </div>
    </section>
  );
}

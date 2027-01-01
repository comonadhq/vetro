import { Check } from "lucide-react";

import { RichText } from "@/components/rich-text";
import { plans, plansHeading, plansSubheading } from "@/lib/features";
import { planDisclosure, usdPriceNote } from "@/lib/page-copy";
import { cn } from "@/lib/utils";

export function Plans() {
  return (
    <section className="border-b border-border bg-surface-elevated py-16 md:py-24" id="plans">
      <div className="mx-auto max-w-[1200px] px-4 md:px-6">
        <div className="max-w-2xl">
          <p className="font-mono text-xs font-medium text-action">One honest offer</p>
          <h2 className="mt-2.5 font-display text-[clamp(2rem,4.5vw,3.75rem)] leading-[0.98] font-semibold tracking-[-0.04em] text-balance">
            {plansHeading}
          </h2>
          <p className="mt-3 text-base leading-7 text-muted-foreground sm:text-[17px]">{plansSubheading}</p>
        </div>

        <ul className="mt-10 grid gap-px overflow-hidden rounded-[20px] border border-border bg-border lg:grid-cols-3">
          {plans.map((plan) => (
            <li
              className={cn(
                "flex flex-col justify-between p-7 sm:p-8",
                plan.featured ? "bg-surface-elevated" : "bg-background",
              )}
              key={plan.title}
            >
              <div>
                <div className="flex items-center justify-between gap-2">
                  <h3 className="text-lg font-semibold tracking-[-0.02em]">{plan.title}</h3>
                  {plan.featured ? (
                    <span className="rounded-md bg-cobalt px-2 py-0.5 font-mono text-[11px] font-medium text-white">
                      All Macs
                    </span>
                  ) : null}
                </div>
                <p className="mt-4 font-display text-4xl font-bold tracking-[-0.04em] tabular-nums">{plan.price}</p>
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
                    <Check aria-hidden className="mt-0.5 size-4 shrink-0 text-action" />
                    <span>{highlight}</span>
                  </li>
                ))}
              </ul>
            </li>
          ))}
        </ul>
        <p className="mt-6 text-sm leading-6 text-muted-foreground">{usdPriceNote}</p>
        <p className="mt-3 text-sm leading-6 text-muted-foreground">
          <RichText runs={planDisclosure} />
        </p>
      </div>
    </section>
  );
}

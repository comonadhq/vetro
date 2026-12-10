import { Check } from "lucide-react";

import { RichText } from "@/components/rich-text";
import { plans, plansHeading, plansSubheading } from "@/lib/features";
import { cn } from "@/lib/utils";

export function Plans() {
  return (
    <section className="border-b border-border bg-surface/50 py-16 md:py-24" id="plans">
      <div className="mx-auto max-w-6xl px-4 md:px-6">
        <div className="mx-auto max-w-2xl text-center">
          <p className="font-mono text-xs tracking-wide text-muted-foreground uppercase">Cost</p>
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
                <h3 className="text-lg font-semibold tracking-tight">{plan.title}</h3>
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

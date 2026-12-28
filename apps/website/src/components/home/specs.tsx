import { AvailabilityBadge } from "@/components/availability-badge";
import type { MacRelease } from "@/lib/mac-release";
import { specsHeading, specsRows } from "@/lib/page-copy";
import { releaseText } from "@/lib/release-copy";
import { site } from "@/lib/site";

export function Specs({ release }: { readonly release: MacRelease }) {
  return (
    <section className="border-b border-border bg-background py-16 md:py-24" id="specs">
      <div className="mx-auto max-w-[1200px] px-4 md:px-6">
        <p className="font-mono text-xs font-medium text-muted-foreground">Specifications</p>
        <h2 className="mt-2.5 font-display text-[clamp(2rem,4.5vw,3.75rem)] leading-[0.98] font-semibold tracking-[-0.04em]">
          {specsHeading}
        </h2>
        <p className="mt-3 max-w-[58ch] text-base leading-7 text-muted-foreground sm:text-[17px]">
          {site.entityDefinition}
        </p>
        <dl className="mt-8 border-t border-border">
          {specsRows.map((row) => (
            <div
              className="grid gap-2 border-b border-border py-5 sm:grid-cols-[12rem_1fr] sm:gap-8 md:grid-cols-[15rem_1fr]"
              key={row.label}
            >
              <dt className="pt-0.5 font-mono text-xs font-medium text-muted-foreground">{row.label}</dt>
              <dd className="max-w-3xl text-base leading-7 font-medium tracking-[-0.01em] text-foreground">
                {row.availability ? (
                  <>
                    <AvailabilityBadge availability={row.availability} className="mr-2" />{" "}
                  </>
                ) : null}
                {releaseText(row.value, release)}
              </dd>
            </div>
          ))}
        </dl>
      </div>
    </section>
  );
}

import { AvailabilityBadge } from "@/components/availability-badge";
import type { MacRelease } from "@/lib/mac-release";
import { specsHeading, specsRows } from "@/lib/page-copy";
import { releaseText } from "@/lib/release-copy";
import { site } from "@/lib/site";

export function Specs({ release }: { readonly release: MacRelease }) {
  return (
    <section className="border-b border-border bg-background py-20 md:py-36" id="specs">
      <div className="mx-auto max-w-[1200px] px-4 md:px-6">
        <p className="font-mono text-xs font-medium text-muted-foreground">Specifications</p>
        <h2 className="mt-3 font-display text-[clamp(2.25rem,5vw,4.5rem)] leading-[0.94] font-semibold tracking-[-0.045em]">
          {specsHeading}
        </h2>
        <p className="mt-4 max-w-[62ch] text-[17px] leading-7 text-muted-foreground">{site.entityDefinition}</p>
        <dl className="mt-10 border-t border-border">
          {specsRows.map((row) => (
            <div
              className="grid gap-2 border-b border-border py-6 sm:grid-cols-[12rem_1fr] sm:gap-8 md:grid-cols-[15rem_1fr]"
              key={row.label}
            >
              <dt className="pt-1 font-mono text-xs font-medium text-muted-foreground">{row.label}</dt>
              <dd className="max-w-3xl text-base leading-7 font-medium tracking-[-0.01em] text-foreground sm:text-lg sm:leading-8">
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

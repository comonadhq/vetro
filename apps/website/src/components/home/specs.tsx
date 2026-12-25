import { AvailabilityBadge } from "@/components/availability-badge";
import type { MacRelease } from "@/lib/mac-release";
import { specsHeading, specsRows } from "@/lib/page-copy";
import { releaseText } from "@/lib/release-copy";
import { site } from "@/lib/site";

export function Specs({ release }: { readonly release: MacRelease }) {
  return (
    <section className="border-b border-border py-20 md:py-28" id="specs">
      <div className="mx-auto max-w-6xl px-4 md:px-6">
        <h2 className="text-3xl leading-[1.08] font-semibold tracking-tight sm:text-5xl">{specsHeading}</h2>
        <p className="mt-4 max-w-3xl text-base leading-7 text-muted-foreground">{site.entityDefinition}</p>
        <dl className="mt-10 border-t border-border">
          {specsRows.map((row) => (
            <div
              className="grid gap-2 border-b border-border py-6 sm:grid-cols-[12rem_1fr] sm:gap-8 md:grid-cols-[15rem_1fr]"
              key={row.label}
            >
              <dt className="pt-1 font-mono text-xs tracking-wide text-muted-foreground uppercase">{row.label}</dt>
              <dd className="max-w-3xl text-base leading-7 font-medium tracking-tight text-foreground sm:text-lg sm:leading-8">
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

import { ArrowUpRight } from "lucide-react";
import Link from "next/link";

import { guideBySlug, guidePath, guides } from "@/lib/guides";
import { featuredGuideSlugs, guidesHeading, guidesLead } from "@/lib/page-copy";

export function GuidesSection() {
  const featured = featuredGuideSlugs
    .map((slug) => guideBySlug(slug))
    .filter((guide) => guide !== undefined);

  return (
    <section className="border-b border-border py-16 md:py-24" id="guides">
      <div className="mx-auto max-w-6xl px-4 md:px-6">
        <div className="flex flex-wrap items-end justify-between gap-4">
          <div className="max-w-2xl">
            <p className="font-mono text-xs tracking-wide text-muted-foreground uppercase">Guides</p>
            <h2 className="mt-3 text-3xl leading-[1.08] font-semibold tracking-tight sm:text-5xl">{guidesHeading}</h2>
            <p className="mt-3 text-base leading-7 text-muted-foreground sm:text-lg">{guidesLead}</p>
          </div>
          <Link className="text-sm font-medium underline underline-offset-4" href="/guides">
            All {guides.length} guides
          </Link>
        </div>

        <ul className="mt-10 grid gap-4 md:grid-cols-2">
          {featured.map((guide) => (
            <li key={guide.slug}>
              <Link
                className="group flex h-full flex-col justify-between rounded-2xl border border-border bg-surface p-6 transition-colors hover:border-foreground/30 hover:bg-surface-elevated"
                href={guidePath(guide.slug)}
              >
                <div className="flex items-start justify-between gap-4">
                  <span className="text-base font-semibold tracking-tight">{guide.title}</span>
                  <ArrowUpRight
                    aria-hidden
                    className="mt-0.5 size-4 shrink-0 text-muted-foreground transition-transform group-hover:translate-x-0.5 group-hover:-translate-y-0.5 group-hover:text-foreground"
                  />
                </div>
                <span className="mt-2 block text-sm leading-6 text-muted-foreground">{guide.description}</span>
              </Link>
            </li>
          ))}
        </ul>
      </div>
    </section>
  );
}

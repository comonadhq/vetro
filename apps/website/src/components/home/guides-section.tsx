import Link from "next/link";

import { GuideTopic } from "@/components/guide-topic";
import { guideTopics } from "@/lib/guide-topics";
import { guides } from "@/lib/guides";
import { guidesLead } from "@/lib/page-copy";

export function GuidesSection() {
  return (
    <section className="border-b border-border bg-background py-16 md:py-24" id="guides">
      <div className="mx-auto max-w-[1200px] px-4 md:px-6">
        <div className="flex flex-wrap items-end justify-between gap-4">
          <div className="max-w-2xl">
            <p className="font-mono text-xs font-medium text-action">Documentation</p>
            <h2 className="mt-2.5 font-display text-[clamp(2rem,4vw,3.25rem)] leading-[0.98] font-semibold tracking-[-0.04em]">
              Guides and help
            </h2>
            <p className="mt-3 text-base leading-7 text-muted-foreground">{guidesLead}</p>
          </div>
          <Link className="text-sm font-medium text-action underline underline-offset-4" href="/guides">
            All {guides.length} guides
          </Link>
        </div>

        <div className="mt-8 grid gap-x-10 lg:grid-cols-2">
          {guideTopics.slice(0, 2).map((topic) => (
            <GuideTopic compact key={topic.title} topic={topic} />
          ))}
        </div>
      </div>
    </section>
  );
}

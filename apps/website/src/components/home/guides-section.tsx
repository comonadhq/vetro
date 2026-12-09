import Link from "next/link";

import { GuideTopic } from "@/components/guide-topic";
import { guideTopics } from "@/lib/guide-topics";
import { guides } from "@/lib/guides";
import { guidesLead } from "@/lib/page-copy";

export function GuidesSection() {
  return (
    <section className="border-b border-border py-16 md:py-24" id="guides">
      <div className="mx-auto max-w-6xl px-4 md:px-6">
        <div className="flex flex-wrap items-end justify-between gap-4">
          <div className="max-w-2xl">
            <h2 className="text-3xl leading-[1.08] font-semibold tracking-tight sm:text-5xl">Guides and help</h2>
            <p className="mt-3 text-base leading-7 text-muted-foreground sm:text-lg">{guidesLead}</p>
          </div>
          <Link className="text-sm font-medium underline underline-offset-4" href="/guides">
            All {guides.length} guides
          </Link>
        </div>

        <div className="mt-8 grid gap-x-10 lg:grid-cols-2">
          {guideTopics.slice(0, 2).map((topic) => <GuideTopic compact key={topic.title} topic={topic} />)}
        </div>
      </div>
    </section>
  );
}

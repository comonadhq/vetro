import Link from "next/link";

import { GuideFigure } from "@/components/guide-figure";
import type { guideTopics } from "@/lib/guide-topics";
import { guideBySlug, guidePath } from "@/lib/guides";

export function GuideTopic({ topic, compact = false }: {
  readonly topic: (typeof guideTopics)[number];
  readonly compact?: boolean;
}) {
  const featured = guideBySlug(topic.featured);
  if (!featured) return null;
  const Heading = compact ? "h3" : "h2";

  return (
    <section className="grid items-start gap-5 border-t border-border py-6 sm:grid-cols-[1fr_155px]">
      <div>
        <Heading className="text-lg font-semibold tracking-tight">{topic.title}</Heading>
        <Link className="mt-2 block font-medium underline underline-offset-4" href={guidePath(featured.slug)}>
          {featured.title}
        </Link>
        <p className="mt-1 text-sm leading-6 text-muted-foreground">{featured.description}</p>
        {compact ? null : (
          <ul className="mt-3 space-y-2 text-sm">
            {topic.slugs.map((slug) => {
              const guide = guideBySlug(slug);
              return guide ? (
                <li key={slug}>
                  <Link className="underline underline-offset-4" href={guidePath(slug)}>{guide.title}</Link>
                </li>
              ) : null;
            })}
          </ul>
        )}
      </div>
      <div className="w-full max-w-[155px]">
        <GuideFigure screen={topic.screen} sizes="155px" />
      </div>
    </section>
  );
}

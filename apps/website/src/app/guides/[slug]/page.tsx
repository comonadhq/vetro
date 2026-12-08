import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";

import { DownloadForMac } from "@/components/download-for-mac";
import { JsonLd } from "@/components/json-ld";
import { RichText } from "@/components/rich-text";
import {
  formatUpdated,
  guideBySlug,
  guideLimitsHeading,
  guidePath,
  guideStepsHeading,
  guideUpdated,
  guides,
  type GuideBlock,
} from "@/lib/guides";
import { guideJsonLd } from "@/lib/json-ld";
import { socialMetadata } from "@/lib/metadata";

type GuidePageProps = {
  readonly params: Promise<{ slug: string }>;
};

export function generateStaticParams() {
  return guides.map((guide) => ({ slug: guide.slug }));
}

export async function generateMetadata({ params }: GuidePageProps): Promise<Metadata> {
  const { slug } = await params;
  const guide = guideBySlug(slug);
  if (!guide) {
    return {};
  }
  return socialMetadata({
    title: guide.documentTitle,
    description: guide.description,
    path: guidePath(guide.slug),
    type: "article",
  });
}

function GuideBlockView({ block, slug }: { readonly block: GuideBlock; readonly slug: string }) {
  switch (block.kind) {
    case "answer":
      return (
        <p className="text-base leading-7">
          <RichText runs={block.runs} />
        </p>
      );
    case "prose":
      return (
        <div>
          {block.heading ? <h2 className="text-2xl tracking-tight">{block.heading}</h2> : null}
          <p className={`text-base leading-7 text-muted-foreground ${block.heading ? "mt-3" : ""}`}>
            <RichText runs={block.runs} />
          </p>
        </div>
      );
    case "steps":
      return (
        <div>
          <h2 className="text-2xl tracking-tight">{guideStepsHeading(slug)}</h2>
          <ol className="mt-4 list-decimal space-y-4 pl-5 text-base leading-7 text-muted-foreground">
            {block.items.map((runs, index) => (
              <li key={index}>
                <RichText runs={runs} />
              </li>
            ))}
          </ol>
        </div>
      );
    case "limits":
      return (
        <div>
          <h2 className="text-2xl tracking-tight">{guideLimitsHeading(slug)}</h2>
          <p className="mt-3 text-base leading-7 text-muted-foreground">
            <RichText runs={block.runs} />
          </p>
        </div>
      );
    case "next":
      return (
        <div>
          <h2 className="text-2xl tracking-tight">Related guides</h2>
          <ul className="mt-3 space-y-2 text-base leading-7">
            {block.links.map((item) => (
              <li key={item.href}>
                <Link className="underline underline-offset-4" href={item.href}>
                  {item.label}
                </Link>
              </li>
            ))}
          </ul>
        </div>
      );
    default: {
      const exhaustive: never = block;
      return exhaustive;
    }
  }
}

export default async function GuidePage({ params }: GuidePageProps) {
  const { slug } = await params;
  const guide = guideBySlug(slug);
  if (!guide) {
    notFound();
  }

  return (
    <main className="mx-auto max-w-3xl px-4 py-16 md:px-6 md:py-20" id="content">
      <JsonLd data={guideJsonLd(guide)} />
      <p className="font-mono text-xs text-muted-foreground">
        <Link className="underline underline-offset-4" href="/guides">
          Guides
        </Link>
      </p>
      <h1 className="mt-3 text-4xl tracking-tight text-balance">{guide.title}</h1>
      <p className="mt-3 text-sm text-muted-foreground">Updated {formatUpdated(guideUpdated(guide))}</p>
      <div className="mt-8 space-y-8">
        {guide.blocks.map((block, index) => (
          <GuideBlockView block={block} key={index} slug={guide.slug} />
        ))}
      </div>
      <div className="mt-10">
        <DownloadForMac />
      </div>
    </main>
  );
}

import type { Metadata } from "next";
import Link from "next/link";
import { notFound } from "next/navigation";

import { DownloadForMac } from "@/components/download-for-mac";
import { guideBySlug, guidePath, guides } from "@/lib/guides";
import { site } from "@/lib/site";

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
  return {
    title: guide.title,
    description: guide.description,
    alternates: { canonical: `${site.url}${guidePath(guide.slug)}` },
  };
}

export default async function GuidePage({ params }: GuidePageProps) {
  const { slug } = await params;
  const guide = guideBySlug(slug);
  if (!guide) {
    notFound();
  }

  return (
    <main className="mx-auto max-w-3xl px-4 py-16 md:px-6 md:py-20" id="content">
      <p className="font-mono text-xs text-muted-foreground">
        <Link className="underline underline-offset-4" href="/guides">
          Guides
        </Link>
      </p>
      <h1 className="mt-3 text-4xl tracking-tight text-balance">{guide.title}</h1>
      <div className="mt-8 space-y-4">
        {guide.paragraphs.map((paragraph) => (
          <p className="text-base leading-7 text-muted-foreground" key={paragraph}>
            {paragraph}
          </p>
        ))}
      </div>
      {guide.slug === "build-vetro-yourself" ? (
        <p className="mt-8 text-base leading-7">
          <a className="underline underline-offset-4" href={site.selfBuildUrl}>
            Self-building guide
          </a>
        </p>
      ) : (
        <div className="mt-10">
          <DownloadForMac />
        </div>
      )}
    </main>
  );
}

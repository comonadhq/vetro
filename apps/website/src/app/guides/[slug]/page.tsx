import type { Metadata } from "next";
import { notFound } from "next/navigation";

import { GuideArticle } from "@/components/guide-article";
import { guideBySlug, guidePath, guides } from "@/lib/guides";
import { loadNewestMacRelease } from "@/lib/mac-release";
import { socialMetadata } from "@/lib/metadata";
import { releaseGuide } from "@/lib/release-copy";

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

export default async function GuidePage({ params }: GuidePageProps) {
  const { slug } = await params;
  const guide = guideBySlug(slug);
  if (!guide) {
    notFound();
  }
  return <GuideArticle guide={releaseGuide(guide, await loadNewestMacRelease())} />;
}

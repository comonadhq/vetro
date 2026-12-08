import Link from "next/link";

import { JsonLd } from "@/components/json-ld";
import { guidePath, guides } from "@/lib/guides";
import { guidesIndexJsonLd } from "@/lib/json-ld";
import { socialMetadata } from "@/lib/metadata";
import { guidesLead } from "@/lib/page-copy";

export const metadata = socialMetadata({
  title: "Mac remote control guides | Vetro for Mac",
  description: guidesLead,
  path: "/guides",
});

export default function GuidesIndexPage() {
  return (
    <main className="mx-auto max-w-6xl px-4 py-16 md:px-6 md:py-20" id="content">
      <JsonLd data={guidesIndexJsonLd()} />
      <h1 className="text-4xl tracking-tight">Mac remote control guides</h1>
      <p className="mt-4 max-w-2xl text-base leading-7 text-muted-foreground">{guidesLead}</p>
      <ul className="mt-10 border-t border-border">
        {guides.map((guide) => (
          <li className="border-b border-border" key={guide.slug}>
            <Link className="block py-6 hover:bg-muted" href={guidePath(guide.slug)}>
              <span className="text-base font-medium">{guide.title}</span>
              <span className="mt-1 block text-base leading-7 text-muted-foreground">{guide.description}</span>
            </Link>
          </li>
        ))}
      </ul>
    </main>
  );
}

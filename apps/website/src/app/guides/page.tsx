import Link from "next/link";

import { guidePath, guides } from "@/lib/guides";
import { socialMetadata } from "@/lib/metadata";
import { guidesLead } from "@/lib/page-copy";

export const metadata = socialMetadata({
  title: "Guides | Vetro for Mac",
  description: guidesLead,
  path: "/guides",
});

export default function GuidesIndexPage() {
  return (
    <main className="mx-auto max-w-6xl px-4 py-16 md:px-6 md:py-20" id="content">
      <h1 className="text-4xl tracking-tight">Guides</h1>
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

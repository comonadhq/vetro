import type { Metadata } from "next";
import Link from "next/link";

import { guidePath, guides } from "@/lib/guides";
import { site } from "@/lib/site";

export const metadata: Metadata = {
  title: "Guides",
  description: "Install Vetro for Mac, pair an iPhone or iPad, and reach the Mac from home or away.",
  alternates: { canonical: `${site.url}/guides` },
};

export default function GuidesIndexPage() {
  return (
    <main className="mx-auto max-w-6xl px-4 py-16 md:px-6 md:py-20" id="content">
      <p className="font-mono text-xs text-muted-foreground">Guides</p>
      <h1 className="mt-3 text-4xl tracking-tight">How to set Vetro up.</h1>
      <p className="mt-4 max-w-2xl text-base leading-7 text-muted-foreground">
        Installing Vetro for Mac, pairing Vetro for iPhone and iPad, and what happens to the session on the way.
      </p>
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

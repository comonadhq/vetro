import Link from "next/link";

import { guidePath, guides } from "@/lib/guides";

export function GuidesSection() {
  return (
    <section className="border-t border-border" id="guides">
      <div className="mx-auto max-w-6xl px-4 py-16 md:px-6 md:py-20">
        <p className="font-mono text-xs text-muted-foreground">Guides</p>
        <h2 className="mt-3 text-3xl tracking-tight md:text-4xl">How to set it up.</h2>
        <p className="mt-4 max-w-2xl text-base leading-7 text-muted-foreground">
          Short pages for installing, pairing, connecting away from home, and how a session stays private.
        </p>
      </div>
      <ul className="mx-auto max-w-6xl border-t border-border">
        {guides.map((guide) => (
          <li className="border-b border-border" key={guide.slug}>
            <Link className="block px-4 py-6 hover:bg-muted md:px-6" href={guidePath(guide.slug)}>
              <span className="text-base font-medium">{guide.title}</span>
              <span className="mt-1 block text-base leading-7 text-muted-foreground">{guide.description}</span>
            </Link>
          </li>
        ))}
      </ul>
    </section>
  );
}

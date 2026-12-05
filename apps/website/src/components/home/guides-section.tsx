import Link from "next/link";

import { guidePath, guides } from "@/lib/guides";
import { guidesHeading, guidesLead } from "@/lib/page-copy";

export function GuidesSection() {
  return (
    <section className="border-b border-border" id="guides">
      <div className="mx-auto max-w-6xl px-4 py-16 md:px-6 md:py-20">
        <h2 className="text-3xl tracking-tight md:text-4xl">{guidesHeading}</h2>
        <p className="mt-4 max-w-2xl text-base leading-7 text-muted-foreground">{guidesLead}</p>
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

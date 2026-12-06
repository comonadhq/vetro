import Link from "next/link";

import { guidePath, guides } from "@/lib/guides";
import { trademarkCredit } from "@/lib/page-copy";
import { site } from "@/lib/site";

export function SiteFooter() {
  return (
    <footer className="border-t border-border">
      <div className="mx-auto grid max-w-6xl gap-10 px-4 py-14 md:grid-cols-4 md:px-6">
        <div>
          <p className="text-sm font-semibold tracking-tight">Vetro</p>
          <p className="mt-3 text-base leading-7 text-muted-foreground">
            Vetro is a{" "}
            <a className="underline underline-offset-4 hover:text-foreground" href={site.comonadUrl}>
              Comonad
            </a>{" "}
            product. The source is MIT.
          </p>
          <p className="mt-4 text-sm text-muted-foreground">© 2026 Comonad Limited.</p>
        </div>
        <div>
          <p className="font-mono text-xs tracking-wide text-muted-foreground uppercase">Download</p>
          <ul className="mt-3 space-y-2 text-sm">
            <li>
              <a className="hover:underline" href={site.dmgUrl}>
                Vetro for Mac
              </a>
            </li>
            <li>
              <a className="hover:underline" href={site.releaseUrl}>
                GitHub release {site.version}
              </a>
            </li>
            <li>
              <a className="hover:underline" href={site.appcastUrl}>
                Sparkle appcast
              </a>
            </li>
          </ul>
        </div>
        <div>
          <p className="font-mono text-xs tracking-wide text-muted-foreground uppercase">Guides</p>
          <ul className="mt-3 space-y-2 text-sm">
            {guides.map((guide) => (
              <li key={guide.slug}>
                <Link className="hover:underline" href={guidePath(guide.slug)}>
                  {guide.title}
                </Link>
              </li>
            ))}
          </ul>
        </div>
        <div>
          <p className="font-mono text-xs tracking-wide text-muted-foreground uppercase">Project</p>
          <ul className="mt-3 space-y-2 text-sm">
            <li>
              <a className="hover:underline" href={site.githubUrl}>
                Source
              </a>
            </li>
            <li>
              <a className="hover:underline" href={site.licenseUrl}>
                Licence
              </a>
            </li>
            <li>
              <Link className="hover:underline" href="/guides/build-vetro-yourself">
                Build from source
              </Link>
            </li>
            <li>
              <a className="hover:underline" href={site.securityUrl}>
                Security policy
              </a>
            </li>
            <li>
              <a className="hover:underline" href={`mailto:${site.securityEmail}`}>
                {site.securityEmail}
              </a>
            </li>
          </ul>
        </div>
      </div>
      <div className="mx-auto max-w-6xl border-t border-border px-4 py-6 md:px-6">
        <p className="text-xs leading-5 text-muted-foreground">{trademarkCredit}</p>
      </div>
    </footer>
  );
}

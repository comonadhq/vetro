import Link from "next/link";

import { VetroMark } from "@/components/vetro-mark";
import { guidePath, guides, selfBuildGuideSlug } from "@/lib/guides";
import { companyDetails } from "@/lib/company";
import { trademarkCredit, websiteAnalyticsNote } from "@/lib/page-copy";
import { site } from "@/lib/site";

const footerGuides = guides.filter((guide) => guide.slug !== selfBuildGuideSlug);

export function SiteFooter() {
  return (
    <footer className="border-t border-border bg-background">
      <div className="mx-auto grid max-w-[1200px] gap-10 px-4 py-14 md:grid-cols-4 md:px-6">
        <div>
          <Link className="inline-flex items-center gap-2 text-sm font-semibold tracking-tight" href="/">
            <VetroMark className="size-6" />
            Vetro
          </Link>
          <p className="mt-3 text-sm leading-6 text-muted-foreground">{site.entityDefinition}</p>
          <p className="mt-3 text-sm leading-6 text-muted-foreground">
            Vetro for Mac by{" "}
            <a className="underline underline-offset-4 hover:text-foreground" href={site.comonadUrl}>
              Comonad Limited
            </a>
            . Not related to other apps that use the name Vetro.
          </p>
          <p className="mt-3 text-xs leading-5 text-muted-foreground">{companyDetails}</p>
          <p className="mt-4 text-xs text-muted-foreground">© 2026 Comonad Limited.</p>
        </div>
        <div>
          <p className="font-mono text-xs tracking-wide text-muted-foreground uppercase">Download</p>
          <ul className="mt-3 space-y-2 text-sm text-muted-foreground">
            <li>
              <a className="transition-colors hover:text-foreground hover:underline" href={site.downloadPath}>
                Vetro for Mac
              </a>
            </li>
            <li>
              <Link className="transition-colors hover:text-foreground hover:underline" href="/changelog">
                What&apos;s new
              </Link>
            </li>
            <li>
              <a className="transition-colors hover:text-foreground hover:underline" href={site.releasesUrl}>
                GitHub releases
              </a>
            </li>
            <li>
              <a className="transition-colors hover:text-foreground hover:underline" href={site.appcastUrl}>
                Sparkle appcast
              </a>
            </li>
          </ul>
        </div>
        <div>
          <p className="font-mono text-xs tracking-wide text-muted-foreground uppercase">Guides</p>
          <ul className="mt-3 space-y-2 text-sm text-muted-foreground">
            {footerGuides.map((guide) => (
              <li key={guide.slug}>
                <Link className="transition-colors hover:text-foreground hover:underline" href={guidePath(guide.slug)}>
                  {guide.title}
                </Link>
              </li>
            ))}
          </ul>
        </div>
        <div>
          <p className="font-mono text-xs tracking-wide text-muted-foreground uppercase">Project</p>
          <ul className="mt-3 space-y-2 text-sm text-muted-foreground">
            <li>
              <a className="transition-colors hover:text-foreground hover:underline" href={site.githubUrl}>
                Source on GitHub
              </a>
            </li>
            <li>
              <a className="transition-colors hover:text-foreground hover:underline" href={site.licenseUrl}>
                MIT Licence
              </a>
            </li>
            <li>
              <Link className="transition-colors hover:text-foreground hover:underline" href="/support">
                Help
              </Link>
            </li>
            <li>
              <Link
                className="transition-colors hover:text-foreground hover:underline"
                href="/privacy"
              >
                Privacy policy
              </Link>
            </li>
            <li>
              <Link className="transition-colors hover:text-foreground hover:underline" href="/terms">
                Terms of Use
              </Link>
            </li>
            <li>
              <a className="transition-colors hover:text-foreground hover:underline" href={site.securityUrl}>
                Security policy
              </a>
            </li>
            <li>
              <a
                className="transition-colors hover:text-foreground hover:underline"
                href={`mailto:${site.securityEmail}`}
              >
                {site.securityEmail}
              </a>
            </li>
          </ul>
        </div>
      </div>
      <div className="mx-auto max-w-[1200px] border-t border-border px-4 py-6 md:px-6">
        <p className="text-xs leading-5 text-muted-foreground">{websiteAnalyticsNote}</p>
        <p className="mt-3 text-xs leading-5 text-muted-foreground">{trademarkCredit}</p>
      </div>
    </footer>
  );
}

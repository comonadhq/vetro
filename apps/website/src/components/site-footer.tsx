import { site } from "@/lib/site";

export function SiteFooter() {
  return (
    <footer className="border-t border-border">
      <div className="mx-auto grid max-w-6xl gap-10 px-4 py-14 md:grid-cols-4 md:px-6">
        <div className="md:col-span-2">
          <p className="text-sm font-semibold tracking-tight">Vetro</p>
          <p className="mt-3 max-w-sm text-sm leading-6 text-muted-foreground">
            Vetro is a{" "}
            <a className="underline underline-offset-4 hover:text-foreground" href={site.comonadUrl}>
              Comonad
            </a>{" "}
            product.
          </p>
          <p className="mt-4 text-sm text-muted-foreground">© 2026 Comonad Limited. MIT License.</p>
        </div>
        <div>
          <p className="font-mono text-xs tracking-wide text-muted-foreground uppercase">Download</p>
          <ul className="mt-3 space-y-2 text-sm">
            <li>
              <a className="hover:underline" href={site.dmgUrl}>
                {site.dmgName}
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
          <p className="font-mono text-xs tracking-wide text-muted-foreground uppercase">Project</p>
          <ul className="mt-3 space-y-2 text-sm">
            <li>
              <a className="hover:underline" href={site.githubUrl}>
                Source
              </a>
            </li>
            <li>
              <a className="hover:underline" href={site.licenseUrl}>
                License
              </a>
            </li>
            <li>
              <a className="hover:underline" href={site.selfBuildUrl}>
                Build from source
              </a>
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
    </footer>
  );
}

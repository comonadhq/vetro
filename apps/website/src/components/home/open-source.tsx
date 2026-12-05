import { Button } from "@/components/ui/button";
import { site } from "@/lib/site";

export function OpenSource() {
  return (
    <section className="border-t border-border" id="open-source">
      <div className="mx-auto grid max-w-6xl md:grid-cols-2">
        <div className="px-4 py-16 md:px-6 md:py-20">
          <p className="font-mono text-xs text-muted-foreground">05</p>
          <h2 className="mt-3 text-3xl tracking-tight md:text-4xl">MIT, and meant to be read.</h2>
          <p className="mt-5 text-sm leading-7 text-muted-foreground">
            CryptoNoise, CoreProtocol, RateControl, and TransportCore are pure Swift 6. CryptoNoise implements
            Noise on Apple CryptoKit, checks official test vectors, and the repo fuzzes the parsers. Copyright 2026
            Comonad Limited.
          </p>
          <div className="mt-8 flex flex-col gap-3 sm:flex-row">
            <Button asChild>
              <a href={site.githubUrl}>View on GitHub</a>
            </Button>
            <Button asChild variant="outline">
              <a href={site.selfBuildUrl}>Build from source</a>
            </Button>
          </div>
        </div>
        <div className="border-t border-border px-4 py-16 md:border-t-0 md:border-l md:px-6 md:py-20">
          <ul className="space-y-4 text-sm leading-6">
            <li className="border-b border-border pb-4">
              <a className="underline underline-offset-4" href={site.licenseUrl}>
                MIT License
              </a>
              <p className="mt-1 text-muted-foreground">Use, modify, and redistribute the source.</p>
            </li>
            <li className="border-b border-border pb-4">
              <a className="underline underline-offset-4" href={site.securityUrl}>
                Security model
              </a>
              <p className="mt-1 text-muted-foreground">
                Report a vulnerability by email at {site.securityEmail}, or through GitHub Security Advisories. Do
                not open a public issue for that.
              </p>
            </li>
            <li>
              <a className="underline underline-offset-4" href={site.advisoriesUrl}>
                Private advisory
              </a>
              <p className="mt-1 text-muted-foreground">
                Reports are acknowledged within 48 hours. Disclosure waits until a fix is available.
              </p>
            </li>
          </ul>
        </div>
      </div>
    </section>
  );
}

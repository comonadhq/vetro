import { CopyCommand } from "@/components/copy-command";
import { Button } from "@/components/ui/button";
import { site } from "@/lib/site";

export function Hero() {
  return (
    <section className="relative overflow-hidden border-b border-border" id="install">
      <div
        aria-hidden
        className="pointer-events-none absolute inset-0 text-foreground/15 [background-image:linear-gradient(to_right,currentColor_1px,transparent_1px),linear-gradient(to_bottom,currentColor_1px,transparent_1px)] [background-size:72px_72px] [mask-image:radial-gradient(ellipse_at_top,black,transparent_72%)]"
      />
      <div className="relative mx-auto max-w-6xl px-4 py-20 md:px-6 md:py-28">
        <p className="rise font-mono text-xs tracking-wide text-muted-foreground uppercase">
          Open source beta · Vetro Host {site.version}
        </p>
        <h1 className="rise rise-delay-1 mt-5 max-w-3xl text-4xl leading-[1.05] font-semibold tracking-tight text-balance md:text-6xl">
          {site.pitch}
        </h1>
        <p className="rise rise-delay-2 mt-6 max-w-2xl text-base leading-7 text-muted-foreground md:text-lg">
          From iPhone or iPad. On your local network, over Tailscale, or through a Cloudflare Tunnel you run
          yourself. The Mac host is a free, notarized pre-release.
        </p>
        <div className="rise rise-delay-3 mt-10 max-w-3xl" id="install-command">
          <CopyCommand command={site.brewCommand} />
          <div className="mt-4 flex flex-col gap-3 sm:flex-row sm:items-center">
            <Button asChild>
              <a href={site.dmgUrl}>Download {site.dmgName}</a>
            </Button>
            <Button asChild variant="outline">
              <a href={site.releaseUrl}>GitHub release</a>
            </Button>
          </div>
          <p className="mt-4 text-sm leading-6 text-muted-foreground">
            The command and disk image install Vetro Host on macOS 26 or later. The iPhone and iPad client is in
            the same repository. Local network is in the free client tier. Tailscale and your own tunnel are in
            Vetro Personal, and in builds compiled with billing disabled.
          </p>
        </div>
        <dl className="mt-14 grid grid-cols-2 border-t border-l border-border lg:grid-cols-4">
          {[
            ["Host", "macOS 26+"],
            ["Client", "iOS 26 and iPadOS 26"],
            ["Session", "Noise_IKpsk2"],
            ["License", "MIT"],
          ].map(([term, value]) => (
            <div className="border-r border-b border-border px-4 py-4" key={term}>
              <dt className="font-mono text-xs text-muted-foreground uppercase">{term}</dt>
              <dd className="mt-1 text-sm">{value}</dd>
            </div>
          ))}
        </dl>
      </div>
    </section>
  );
}

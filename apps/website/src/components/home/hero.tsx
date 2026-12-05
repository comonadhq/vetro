import type { ReactNode } from "react";

import { DownloadForMac } from "@/components/download-for-mac";
import { HomebrewDetails } from "@/components/homebrew-details";
import { site } from "@/lib/site";
import { cn } from "@/lib/utils";

export function Hero({ media }: { readonly media?: ReactNode }) {
  return (
    <section className="relative overflow-hidden border-b border-border" id="install">
      <div
        aria-hidden
        className="pointer-events-none absolute inset-0 text-foreground/15 [background-image:linear-gradient(to_right,currentColor_1px,transparent_1px),linear-gradient(to_bottom,currentColor_1px,transparent_1px)] [background-size:72px_72px] [mask-image:radial-gradient(ellipse_at_top,black,transparent_72%)]"
      />
      <div
        className={cn(
          "relative mx-auto max-w-6xl px-4 py-16 md:px-6 md:py-24",
          media && "lg:grid lg:grid-cols-[minmax(0,1fr)_minmax(0,28rem)] lg:items-center lg:gap-12",
        )}
      >
        <div>
          <p className="font-mono text-xs tracking-wide text-muted-foreground uppercase">Vetro for Mac</p>
          <h1 className="mt-4 max-w-3xl text-4xl leading-[1.05] font-semibold tracking-tight text-balance md:text-6xl">
            {site.pitch}
          </h1>
          <p className="mt-6 max-w-2xl text-base leading-7 text-muted-foreground">
            Use your iPhone or iPad to see the screen and control it. At home, that runs on your Wi-Fi, on the free
            tier. Away from that network, Vetro Personal uses your Tailscale network or a Cloudflare Tunnel you run
            yourself.
          </p>
          <p className="mt-4 max-w-2xl text-base leading-7 text-muted-foreground">
            Vetro for Mac is free. This public beta needs macOS 26, and iOS 26 or iPadOS 26. The session is
            end-to-end encrypted.
          </p>
          <div className="mt-8">
            <DownloadForMac />
            <p className="mt-3 text-sm leading-7 text-muted-foreground">
              {site.version} · {site.dmgSize} · Needs macOS 26
            </p>
            <p className="mt-2 text-sm leading-7">
              <a className="underline underline-offset-4" href={site.releaseUrl}>
                GitHub release
              </a>
            </p>
            <HomebrewDetails showDiskNote />
          </div>
          <dl className="mt-12 grid grid-cols-2 border-t border-l border-border lg:grid-cols-4">
            {[
              ["Vetro for Mac", "macOS 26+"],
              ["iPhone and iPad", "iOS 26 and iPadOS 26"],
              ["Connects over", "Home Wi-Fi, or further with Personal"],
              ["Licence", "MIT"],
            ].map(([term, value]) => (
              <div className="border-r border-b border-border px-4 py-4" key={term}>
                <dt className="font-mono text-xs text-muted-foreground uppercase">{term}</dt>
                <dd className="mt-1 text-sm leading-6">{value}</dd>
              </div>
            ))}
          </dl>
        </div>
        {media ? <div className="mt-10 lg:mt-0">{media}</div> : null}
      </div>
    </section>
  );
}

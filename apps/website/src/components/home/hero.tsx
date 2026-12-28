import { ArrowDown, ArrowUpRight, Check, SlidersHorizontal } from "lucide-react";

import { DownloadForMac } from "@/components/download-for-mac";
import { HeroPaneStage } from "@/components/home/hero-pane-stage";
import { HomebrewDetails } from "@/components/homebrew-details";
import { RichText } from "@/components/rich-text";
import { Button } from "@/components/ui/button";
import { WaitlistForm } from "@/components/ui/waitlist-form";
import type { MacRelease } from "@/lib/mac-release";
import { heroBeta, heroEyebrow, heroFinePrint, heroLead, heroProofPoints } from "@/lib/page-copy";
import { fact, releaseText } from "@/lib/release-copy";
import { site } from "@/lib/site";

export function Hero({ release }: { readonly release: MacRelease }) {
  return (
    <section className="relative overflow-hidden border-b border-border bg-background" id="top">
      <div aria-hidden className="vetro-edge-prism h-[2px] w-full" />

      <div className="relative mx-auto max-w-[1200px] px-4 pt-14 pb-20 md:px-6 md:pt-24 md:pb-28">
        <div className="mx-auto flex max-w-4xl flex-col items-center text-center">
          <p className="inline-flex max-w-full flex-wrap items-center justify-center gap-2 rounded-full border border-border bg-surface-elevated px-3.5 py-1.5 font-mono text-xs leading-5 font-medium text-badge-foreground">
            <span aria-hidden className="size-1.5 rounded-full bg-cobalt" />
            <span>{releaseText(heroEyebrow, release)}</span>
          </p>

          <h1
            className="mt-6 font-display text-[clamp(3rem,8vw,6.75rem)] leading-[0.9] font-bold tracking-[-0.055em] text-balance"
            style={{ fontVariationSettings: '"wdth" 104' }}
          >
            {site.h1}
          </h1>

          <p className="mt-6 max-w-[58ch] text-[17px] leading-7 text-balance text-muted-foreground sm:text-lg sm:leading-8">
            <RichText runs={heroLead} />
          </p>

          <div className="mt-8 w-full max-w-xl">
            <WaitlistForm
              buttonLabel="Notify me for v1.0"
              placeholder="you@domain.com"
              source="hero"
              tone="mineral"
            />
          </div>

          <div className="mt-6 flex flex-wrap items-center justify-center gap-3">
            <DownloadForMac />
            <Button
              className="h-12 rounded-xl px-5 text-sm font-semibold"
              render={<a href="#blueprint" />}
              variant="outline"
            >
              <SlidersHorizontal aria-hidden className="size-4 text-action" />
              <span>Build your setup plate</span>
            </Button>
            <Button
              className="h-12 rounded-xl px-4 text-sm text-muted-foreground"
              render={<a href={site.githubUrl} rel="noopener noreferrer" target="_blank" />}
              variant="ghost"
            >
              <span>Read the source</span>
              <ArrowUpRight aria-hidden className="size-4" />
            </Button>
            <Button
              className="h-12 rounded-xl px-4 text-sm text-muted-foreground"
              render={<a href="#models" />}
              variant="ghost"
            >
              <span>Interactive demos</span>
              <ArrowDown aria-hidden className="size-4" />
            </Button>
          </div>

          <p className="mt-4 max-w-2xl text-sm text-muted-foreground">{releaseText(heroFinePrint, release)}</p>
          <p className="mt-1 max-w-xl text-xs leading-5 text-muted-foreground">{heroBeta}</p>

          <div className="w-full max-w-lg text-left">
            <HomebrewDetails command={releaseText(fact.brewCommand, release)} summary="Or install with Homebrew" />
          </div>
        </div>

        <HeroPaneStage />

        <ul className="mx-auto mt-12 grid max-w-4xl grid-cols-1 gap-3 border-t border-border pt-7 sm:grid-cols-2 lg:grid-cols-4">
          {heroProofPoints.map((point) => (
            <li className="flex items-center justify-center gap-2 text-sm text-muted-foreground sm:justify-start" key={point}>
              <Check aria-hidden className="size-4 shrink-0 text-action" />
              <span>{point}</span>
            </li>
          ))}
        </ul>
      </div>
    </section>
  );
}

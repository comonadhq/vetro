import { ArrowUpRight, Check, SlidersHorizontal } from "lucide-react";

import { DownloadForMac } from "@/components/download-for-mac";
import { HeroOpticalSlabs } from "@/components/home/hero-optical-slabs";
import { HeroPaneStage } from "@/components/home/hero-pane-stage";
import { RichText } from "@/components/rich-text";
import { Button } from "@/components/ui/button";
import { WaitlistForm } from "@/components/ui/waitlist-form";
import type { MacRelease } from "@/lib/mac-release";
import { heroBeta, heroEyebrow, heroFinePrint, heroLead, heroProofPoints } from "@/lib/page-copy";
import { releaseText } from "@/lib/release-copy";
import { site } from "@/lib/site";

export function Hero({ release }: { readonly release: MacRelease }) {
  return (
    <section className="relative overflow-hidden border-b border-border bg-background" id="top">
      <div aria-hidden className="vetro-edge-prism h-[2px] w-full" />
      <HeroOpticalSlabs />

      <div className="relative z-10 mx-auto max-w-[1200px] px-4 pt-7 pb-14 md:px-6 md:pt-11 md:pb-20">
        <div className="mx-auto flex max-w-3xl flex-col items-center text-center">
          <p className="inline-flex max-w-full flex-wrap items-center justify-center gap-2 rounded-full border border-border bg-surface-elevated px-3.5 py-1 font-mono text-xs leading-5 font-medium text-badge-foreground">
            <span aria-hidden className="size-1.5 rounded-full bg-cobalt" />
            <span>{releaseText(heroEyebrow, release)}</span>
          </p>

          <h1
            className="mt-4 font-display text-[clamp(2.35rem,5.8vw,4.65rem)] leading-[0.97] font-bold tracking-[-0.045em] text-balance"
            style={{ fontVariationSettings: '"wdth" 102' }}
          >
            {site.h1}
          </h1>

          <p className="mt-3.5 max-w-[54ch] text-base leading-7 text-balance text-muted-foreground sm:text-lg sm:leading-8">
            <RichText runs={heroLead} />
          </p>

          <div className="mt-5 w-full max-w-lg">
            <WaitlistForm
              buttonLabel="Tell me at launch"
              placeholder="you@domain.com"
              source="hero"
              tone="mineral"
            />
          </div>

          <div className="mt-4 flex flex-wrap items-center justify-center gap-2.5">
            <DownloadForMac className="h-10 px-4 text-sm" variant="outline" />
            <Button
              className="h-10 rounded-xl px-4 text-sm font-medium"
              render={<a href="#blueprint" />}
              variant="outline"
            >
              <SlidersHorizontal aria-hidden className="size-4 text-action" />
              <span>Setup guide</span>
            </Button>
            <Button
              className="h-10 rounded-xl px-3 text-sm text-muted-foreground"
              render={<a href={site.githubUrl} rel="noopener noreferrer" target="_blank" />}
              variant="ghost"
            >
              <span>GitHub</span>
              <ArrowUpRight aria-hidden className="size-4" />
            </Button>
          </div>

          <p className="mt-2.5 max-w-[66ch] text-xs leading-5 text-muted-foreground">
            {releaseText(heroFinePrint, release)} {heroBeta}
          </p>
        </div>

        <HeroPaneStage />

        <ul className="mx-auto mt-9 grid max-w-4xl grid-cols-2 gap-3 border-t border-border pt-6 lg:grid-cols-4">
          {heroProofPoints.map((point) => (
            <li
              className="flex items-center justify-center gap-2 text-xs font-medium text-muted-foreground sm:text-sm"
              key={point}
            >
              <Check aria-hidden className="size-4 shrink-0 text-action" />
              <span>{point}</span>
            </li>
          ))}
        </ul>
      </div>
    </section>
  );
}

import { ArrowDown, ArrowUpRight, Check } from "lucide-react";

import { DownloadForMac } from "@/components/download-for-mac";
import { HomebrewDetails } from "@/components/homebrew-details";
import { RichText } from "@/components/rich-text";
import { MacWindowFrame, PhoneFrame, ThemeScreen } from "@/components/theme-screen";
import { Button } from "@/components/ui/button";
import type { MacRelease } from "@/lib/mac-release";
import { heroBeta, heroEyebrow, heroFinePrint, heroLead, heroProofPoints, workspaceScreenNote } from "@/lib/page-copy";
import { fact, releaseText } from "@/lib/release-copy";
import { site } from "@/lib/site";

export function Hero({ release }: { readonly release: MacRelease }) {
  return (
    <section className="relative overflow-hidden border-b border-border" id="top">
      <div
        aria-hidden
        className="pointer-events-none absolute inset-x-0 top-0 h-[34rem] bg-[radial-gradient(ellipse_70%_55%_at_50%_0%,rgba(59,130,246,0.11),transparent_70%)] dark:bg-[radial-gradient(ellipse_70%_55%_at_50%_0%,rgba(96,165,250,0.16),transparent_70%)]"
      />
      <div className="relative mx-auto max-w-6xl px-4 pt-12 pb-16 md:px-6 md:pt-18 md:pb-24">
        <div className="mx-auto flex max-w-4xl flex-col items-center text-center">
          <p className="inline-flex max-w-full flex-wrap items-center justify-center rounded-full border border-border bg-surface px-3.5 py-1.5 text-center font-mono text-xs leading-5 tracking-wide text-muted-foreground">
            {releaseText(heroEyebrow, release)}
          </p>
          <h1 className="mt-5 text-4xl leading-[0.98] font-bold tracking-[-0.045em] text-balance sm:text-6xl lg:text-[4.5rem]">
            {site.h1}
          </h1>
          <p className="mt-5 max-w-xl text-base leading-7 text-balance text-muted-foreground sm:text-lg sm:leading-8">
            <RichText runs={heroLead} />
          </p>
          <div className="mt-7 flex flex-wrap items-center justify-center gap-3">
            <DownloadForMac />
            <Button
              className="h-12 px-5 text-base"
              render={<a href={site.githubUrl} rel="noopener noreferrer" target="_blank" />}
              variant="outline"
            >
              <span>Read the source</span>
              <ArrowUpRight aria-hidden className="size-4" />
            </Button>
            <Button className="h-12 px-4 text-base text-muted-foreground" render={<a href="#screens" />} variant="ghost">
              <span>See the app</span>
              <ArrowDown aria-hidden className="size-4" />
            </Button>
          </div>
          <p className="mt-4 max-w-2xl text-sm text-muted-foreground">{releaseText(heroFinePrint, release)}</p>
          <p className="mt-1 max-w-xl text-xs leading-5 text-muted-foreground/85">{heroBeta}</p>
          <div className="w-full max-w-lg text-left">
            <HomebrewDetails command={releaseText(fact.brewCommand, release)} summary="Or install with Homebrew" />
          </div>
        </div>

        <div className="relative mx-auto mt-12 max-w-5xl md:mt-14">
          <div className="relative grid items-center gap-8 md:grid-cols-[1.2fr_0.8fr]">
            <div className="hidden md:block">
              <MacWindowFrame>
                <ThemeScreen
                  alt="Vetro for Mac Remote Access settings showing Studio Mac hosting over Tailscale with paired devices"
                  darkSrc="/screens/host-remote-access-dark.webp"
                  height={1586}
                  lightSrc="/screens/host-remote-access-light.webp"
                  sizes="(min-width: 768px) 620px, 100vw"
                  width={1280}
                />
              </MacWindowFrame>
            </div>
            <div className="relative mx-auto flex w-full max-w-[18.5rem] justify-center sm:max-w-[20rem] md:-ml-10 md:max-w-[19rem] lg:-ml-12 lg:max-w-[20.5rem]">
              <PhoneFrame className="w-full">
                <ThemeScreen
                  alt="Vetro on iPhone controlling a Mac desktop with the on-screen trackpad and local Predicted Cursor"
                  darkSrc="/screens/client-workspace-trackpad-dark.webp"
                  height={1631}
                  lightSrc="/screens/client-workspace-trackpad-light.webp"
                  priority
                  sizes="(min-width: 768px) 328px, 300px"
                  width={750}
                />
              </PhoneFrame>
            </div>
          </div>
          <p className="mt-4 text-center text-xs text-muted-foreground">{workspaceScreenNote}</p>
        </div>

        <ul className="mx-auto mt-12 grid max-w-4xl grid-cols-1 gap-3 border-t border-border pt-7 sm:grid-cols-2 lg:grid-cols-4">
          {heroProofPoints.map((point) => (
            <li className="flex items-center justify-center gap-2 text-sm text-muted-foreground sm:justify-start" key={point}>
              <Check aria-hidden className="size-4 shrink-0 text-foreground" />
              <span>{point}</span>
            </li>
          ))}
        </ul>
      </div>
    </section>
  );
}

import { ArrowUpRight } from "lucide-react";
import Image from "next/image";
import Link from "next/link";

import { DownloadForMac } from "@/components/download-for-mac";
import { HomebrewDetails } from "@/components/homebrew-details";
import { Button } from "@/components/ui/button";
import { WaitlistForm } from "@/components/ui/waitlist-form";
import type { MacRelease } from "@/lib/mac-release";
import {
  downloadBody,
  downloadHeading,
  downloadMacNeeds,
  downloadPhoneNeeds,
  downloadSubheading,
  heroBeta,
} from "@/lib/page-copy";
import { fact, releaseText } from "@/lib/release-copy";
import { releasePageUrl, site } from "@/lib/site";

export function DownloadBand({ release }: { readonly release: MacRelease }) {
  return (
    <section className="vetro-obsidian relative overflow-hidden py-20 md:py-36" id="download">
      <div aria-hidden className="vetro-edge-prism absolute inset-x-0 top-0 h-[2px]" />

      <div className="mx-auto max-w-[1200px] px-4 md:px-6">
        <div className="mx-auto max-w-2xl text-center">
          <p className="font-mono text-xs font-medium text-obsidian-cobalt">Vetro 1.0 launch list &amp; Mac app</p>
          <h2 className="mt-3 font-display text-[clamp(2.25rem,5vw,4.5rem)] leading-[0.94] font-semibold tracking-[-0.045em] text-balance text-obsidian-foreground">
            {downloadHeading}
          </h2>
          <p className="mt-3 text-xl leading-snug font-medium text-balance text-obsidian-muted sm:text-2xl">
            {downloadSubheading}
          </p>
          <p className="mt-3 text-base leading-7 text-obsidian-muted">{releaseText(downloadBody, release)}</p>

          <div className="mx-auto mt-8 max-w-xl">
            <WaitlistForm
              buttonLabel="Join v1.0 release list"
              placeholder="you@domain.com"
              source="footer"
              tone="obsidian"
            />
          </div>
        </div>

        <div className="mt-12 grid gap-px overflow-hidden rounded-[20px] border border-obsidian-border bg-obsidian-border md:grid-cols-2">
          <article className="flex flex-col items-center justify-between bg-obsidian-1 p-8 text-center sm:p-10">
            <div className="flex flex-col items-center">
              <Image
                alt=""
                className="size-20 rounded-[22%] ring-1 ring-obsidian-border"
                height={80}
                src="/icons/vetro-appicon-macos.svg"
                width={80}
              />
              <h3 className="mt-5 text-2xl font-semibold tracking-tight text-obsidian-foreground">Vetro for Mac</h3>
              <p className="mt-2 text-sm text-obsidian-muted">{releaseText(downloadMacNeeds, release)}</p>
            </div>

            <div className="mt-7 flex w-full flex-col items-center">
              <DownloadForMac className="bg-white text-[#16171a] hover:bg-white/90" />
              <div className="mt-4 flex flex-wrap items-center justify-center gap-x-5 gap-y-2 text-sm">
                <a
                  className="text-obsidian-cobalt underline underline-offset-4 hover:text-obsidian-foreground"
                  href={releasePageUrl(release.version)}
                >
                  GitHub release
                </a>
              </div>
              <div className="mt-1 w-full max-w-md text-left">
                <HomebrewDetails
                  command={releaseText(fact.brewCommand, release)}
                  summary="Or install with Homebrew"
                />
              </div>
            </div>
          </article>

          <article className="flex flex-col items-center justify-between bg-obsidian-1 p-8 text-center sm:p-10">
            <div className="flex flex-col items-center">
              <Image
                alt=""
                className="size-20 rounded-[22%] ring-1 ring-obsidian-border"
                height={80}
                src="/icons/vetro-appicon-ios.svg"
                width={80}
              />
              <h3 className="mt-5 text-2xl font-semibold tracking-tight text-obsidian-foreground">
                Vetro for iPhone and iPad
              </h3>
              <p className="mt-2 max-w-sm text-sm leading-6 text-obsidian-muted">
                {releaseText(downloadPhoneNeeds, release)}
              </p>
            </div>

            <div className="mt-7 flex flex-col items-center">
              <div className="flex flex-wrap items-center justify-center gap-3">
                <Button
                  className="h-11 rounded-xl border-obsidian-border bg-obsidian-2 px-5 text-obsidian-foreground hover:bg-obsidian-border"
                  render={<Link href="/changelog" />}
                  variant="outline"
                >
                  <span>What&apos;s new</span>
                </Button>
                <Button
                  className="h-11 rounded-xl px-4 text-obsidian-muted hover:bg-obsidian-2 hover:text-obsidian-foreground"
                  render={<a href={site.githubUrl} rel="noopener noreferrer" target="_blank" />}
                  variant="ghost"
                >
                  <span>GitHub</span>
                  <ArrowUpRight aria-hidden className="size-4" />
                </Button>
              </div>
            </div>
          </article>
        </div>

        <p className="mx-auto mt-6 max-w-xl text-center text-sm leading-6 text-obsidian-muted">{heroBeta}</p>
      </div>
    </section>
  );
}

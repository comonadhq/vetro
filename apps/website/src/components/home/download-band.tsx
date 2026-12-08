import { ArrowUpRight } from "lucide-react";
import Image from "next/image";
import Link from "next/link";

import { DownloadForMac } from "@/components/download-for-mac";
import { HomebrewDetails } from "@/components/homebrew-details";
import { Button } from "@/components/ui/button";
import { downloadBody, downloadHeading, downloadSubheading, heroBeta } from "@/lib/page-copy";
import { site } from "@/lib/site";

export function DownloadBand() {
  return (
    <section className="py-16 md:py-24" id="download">
      <div className="mx-auto max-w-6xl px-4 md:px-6">
        <div className="mx-auto max-w-2xl text-center">
          <h2 className="text-3xl leading-[1.08] font-semibold tracking-tight text-balance sm:text-5xl">
            {downloadHeading}
          </h2>
          <p className="mt-2 text-xl leading-snug font-medium text-balance text-muted-foreground sm:text-2xl">
            {downloadSubheading}
          </p>
          <p className="mt-3 text-base leading-7 text-muted-foreground">{downloadBody}</p>
        </div>

        <div className="mt-10 grid gap-5 md:grid-cols-2">
          <article className="flex flex-col items-center justify-between rounded-3xl border border-border bg-surface p-8 text-center sm:p-10">
            <div className="flex flex-col items-center">
              <Image
                alt=""
                className="size-20 rounded-[22%] shadow-[0_12px_32px_rgba(0,0,0,0.28)] ring-1 ring-border"
                height={80}
                src="/icons/vetro-appicon-macos.svg"
                width={80}
              />
              <h3 className="mt-5 text-2xl font-semibold tracking-tight">Vetro for Mac</h3>
              <p className="mt-2 text-sm text-muted-foreground">
                Public beta {site.version} · macOS 26+ · Apple silicon &amp; Intel
              </p>
            </div>

            <div className="mt-7 flex w-full flex-col items-center">
              <DownloadForMac />
              <div className="mt-4 flex flex-wrap items-center justify-center gap-x-5 gap-y-2 text-sm">
                <a className="underline underline-offset-4 hover:text-foreground" href={site.releaseUrl}>
                  GitHub release
                </a>
              </div>
              <div className="mt-1 w-full max-w-md text-left">
                <HomebrewDetails summary="Or install with Homebrew" />
              </div>
            </div>
          </article>

          <article className="flex flex-col items-center justify-between rounded-3xl border border-border bg-surface p-8 text-center sm:p-10">
            <div className="flex flex-col items-center">
              <Image
                alt=""
                className="size-20 rounded-[22%] shadow-[0_12px_32px_rgba(0,0,0,0.28)] ring-1 ring-border"
                height={80}
                src="/icons/vetro-appicon-ios.svg"
                width={80}
              />
              <h3 className="mt-5 text-2xl font-semibold tracking-tight">Vetro for iPhone &amp; iPad</h3>
              <p className="mt-2 text-sm text-muted-foreground">
                iOS 26 or iPadOS 26+ · Free for 1 Mac (Wi-Fi + Tailscale)
              </p>
            </div>

            <div className="mt-7 flex flex-col items-center">
              <span className="inline-flex items-center rounded-full border border-dashed border-border bg-surface-elevated px-4 py-2 text-sm font-medium text-muted-foreground">
                Coming to the App Store
              </span>
              <div className="mt-5 flex flex-wrap items-center justify-center gap-3">
                <Button
                  className="h-11 px-5"
                  render={<Link href="/guides/build-vetro-yourself" />}
                  variant="outline"
                >
                  <span>Build from source</span>
                  <ArrowUpRight aria-hidden className="size-4" />
                </Button>
                <Button
                  className="h-11 px-4 text-muted-foreground"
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

        <p className="mx-auto mt-6 max-w-xl text-center text-sm leading-6 text-muted-foreground">{heroBeta}</p>
      </div>
    </section>
  );
}

import { DownloadForMac } from "@/components/download-for-mac";
import { HomebrewDetails } from "@/components/homebrew-details";
import { RichText } from "@/components/rich-text";
import { heroBeta, heroFinePrint, heroLead } from "@/lib/page-copy";
import { site } from "@/lib/site";

export function Hero() {
  return (
    <section className="relative overflow-hidden border-b border-border">
      <div
        aria-hidden
        className="pointer-events-none absolute inset-0 text-foreground/15 [background-image:linear-gradient(to_right,currentColor_1px,transparent_1px),linear-gradient(to_bottom,currentColor_1px,transparent_1px)] [background-size:72px_72px] [mask-image:radial-gradient(ellipse_at_top,black,transparent_72%)]"
      />
      <div className="relative mx-auto max-w-6xl px-4 py-16 md:px-6 md:py-24">
        <p className="font-mono text-xs tracking-wide text-muted-foreground uppercase">Vetro for Mac</p>
        <h1 className="mt-4 max-w-4xl text-4xl leading-[1.05] font-semibold tracking-tight text-balance md:text-6xl">
          {site.h1}
        </h1>
        <p className="mt-6 max-w-2xl text-base leading-7 text-muted-foreground">
          <RichText runs={heroLead} />
        </p>
        <p className="mt-4 max-w-2xl text-base leading-7 text-muted-foreground">{heroBeta}</p>
        <div className="mt-8 flex flex-wrap items-center gap-x-5 gap-y-3">
          <DownloadForMac />
          <a className="text-sm text-muted-foreground underline underline-offset-4" href="#how-it-works">
            How it works
          </a>
        </div>
        <p className="mt-3 max-w-2xl text-sm leading-7 text-muted-foreground">{heroFinePrint}</p>
        <HomebrewDetails summary="Prefer Homebrew?" />
      </div>
    </section>
  );
}

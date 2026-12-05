import { DownloadForMac } from "@/components/download-for-mac";
import { HomebrewDetails } from "@/components/homebrew-details";
import { downloadBody, downloadHeading, heroBeta } from "@/lib/page-copy";
import { site } from "@/lib/site";

export function DownloadBand() {
  return (
    <section id="download">
      <div className="mx-auto max-w-6xl px-4 py-16 md:px-6 md:py-20">
        <h2 className="max-w-xl text-3xl tracking-tight md:text-4xl">{downloadHeading}</h2>
        <p className="mt-4 max-w-2xl text-base leading-7 text-muted-foreground">{downloadBody}</p>
        <div className="mt-8">
          <DownloadForMac />
          <p className="mt-3 text-sm leading-7">
            <a className="underline underline-offset-4" href={site.releaseUrl}>
              GitHub release
            </a>
          </p>
          <HomebrewDetails summary="Or install with Homebrew" />
          <p className="mt-4 max-w-2xl text-sm leading-7 text-muted-foreground">{heroBeta}</p>
        </div>
      </div>
    </section>
  );
}

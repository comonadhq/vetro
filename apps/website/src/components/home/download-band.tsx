import { DownloadForMac } from "@/components/download-for-mac";
import { HomebrewDetails } from "@/components/homebrew-details";
import { site } from "@/lib/site";

export function DownloadBand({
  id,
  heading = "Install Vetro for Mac",
}: {
  readonly id?: string;
  readonly heading?: string;
}) {
  return (
    <section className="border-t border-border" id={id}>
      <div className="mx-auto max-w-6xl px-4 py-16 md:px-6 md:py-20">
        <h2 className="max-w-xl text-3xl tracking-tight md:text-4xl">{heading}</h2>
        <p className="mt-4 max-w-2xl text-base leading-7 text-muted-foreground">
          Version {site.version}, {site.dmgSize}, for macOS 26 or later. Pair it with Vetro for iPhone and iPad.
          Allow Screen Recording. Allow Accessibility if you want to control the Mac, not only view it.
        </p>
        <div className="mt-8">
          <DownloadForMac />
          <p className="mt-3 text-sm leading-7 text-muted-foreground">
            {site.version} · {site.dmgSize} · Needs macOS 26
          </p>
          <HomebrewDetails />
        </div>
      </div>
    </section>
  );
}

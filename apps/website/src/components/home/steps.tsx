import { site } from "@/lib/site";

export function Steps() {
  return (
    <section className="border-b border-border">
      <ol className="mx-auto grid max-w-6xl md:grid-cols-2">
        <li className="border-b border-border px-4 py-10 md:border-r md:border-b-0 md:px-6">
          <p className="font-mono text-xs text-muted-foreground">1</p>
          <h2 className="mt-3 text-2xl tracking-tight">Install on your Mac</h2>
          <p className="mt-4 text-base leading-7 text-muted-foreground">
            Download Vetro for Mac. It is free, and it needs macOS 26. Allow Screen Recording. If you want to
            control the Mac, not only view it, allow Accessibility as well.
          </p>
        </li>
        <li className="px-4 py-10 md:px-6">
          <p className="font-mono text-xs text-muted-foreground">2</p>
          <h2 className="mt-3 text-2xl tracking-tight">Open on your iPhone or iPad</h2>
          <p className="mt-4 text-base leading-7 text-muted-foreground">
            Vetro for iPhone and iPad is not a download on this site. Official builds use StoreKit 2. The app is in
            the same open-source repository.{" "}
            <a className="underline underline-offset-4" href={site.selfBuildUrl}>
              Self-building guide
            </a>
            .
          </p>
        </li>
      </ol>
    </section>
  );
}

import type { Metadata } from "next";

import { MacDownloadStart } from "@/components/mac-download-start";
import { PlainFrame } from "@/components/site-frame";
import { site } from "@/lib/site";

export const metadata: Metadata = {
  title: { absolute: "Get Vetro for Mac" },
  description: "Open this address on your Mac to download Vetro for Mac.",
  alternates: { canonical: `${site.url}/mac` },
  robots: { index: false, follow: false },
};

export default function MacDownloadPage() {
  return (
    <PlainFrame>
      <MacDownloadStart />
      <main className="mx-auto max-w-2xl px-4 py-24 text-center md:px-6" id="content">
        <h1 className="text-4xl tracking-tight text-balance">Get Vetro for Mac</h1>
        <p className="mt-5 text-lg leading-8 text-muted-foreground">
          Open this address on your Mac. The download starts there.
        </p>
        <p className="mt-6 font-mono text-xl break-words select-all">{new URL(site.url).host}/mac</p>
        <p className="mt-6 text-sm leading-6 text-muted-foreground">
          Vetro for Mac is free. If you use a Mac now and nothing happens,{" "}
          <a className="underline underline-offset-4 hover:text-foreground" href={site.downloadPath}>
            download it here
          </a>
          .
        </p>
      </main>
    </PlainFrame>
  );
}

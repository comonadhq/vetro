import type { Metadata } from "next";
import Link from "next/link";

import { SiteFrame } from "@/components/site-frame";
import { Button } from "@/components/ui/button";
import { site } from "@/lib/site";

export const metadata: Metadata = {
  title: { absolute: "Page not found | Vetro for Mac" },
  description: "This page is not on the site.",
  robots: { index: false, follow: false },
  openGraph: {
    title: "Page not found | Vetro for Mac",
    description: "This page is not on the site.",
    siteName: site.productName,
    images: [{ url: "/opengraph-image", width: 1200, height: 630, alt: "Page not found | Vetro for Mac" }],
  },
  twitter: {
    card: "summary_large_image",
    title: "Page not found | Vetro for Mac",
    description: "This page is not on the site.",
    images: ["/twitter-image"],
  },
};

export default function NotFound() {
  return (
    <SiteFrame>
      <main className="mx-auto max-w-6xl px-4 py-24 md:px-6" id="content">
        <p className="font-mono text-xs text-muted-foreground">404</p>
        <h1 className="mt-3 text-4xl tracking-tight">This page is not on the site.</h1>
        <div className="mt-8">
          <Button render={<Link href="/" />}>Back to Vetro</Button>
        </div>
      </main>
    </SiteFrame>
  );
}

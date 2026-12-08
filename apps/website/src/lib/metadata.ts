import type { Metadata } from "next";

import { site } from "@/lib/site";

export function socialMetadata({
  title,
  description,
  path,
  type = "website",
}: {
  readonly title: string;
  readonly description: string;
  readonly path: string;
  readonly type?: "website" | "article";
}): Metadata {
  const url = path === "/" ? site.url : `${site.url}${path}`;
  const imagePath = path === "/" ? "/opengraph-image" : `${path}/opengraph-image`;
  const twitterPath = path === "/" ? "/twitter-image" : `${path}/twitter-image`;
  return {
    title: { absolute: title },
    description,
    alternates: { canonical: url },
    openGraph: {
      type,
      url,
      siteName: site.productName,
      title,
      description,
      locale: "en_GB",
      images: [{ url: imagePath, width: 1200, height: 630, alt: title }],
    },
    twitter: {
      card: "summary_large_image",
      title,
      description,
      images: [twitterPath],
    },
  };
}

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
    },
    twitter: {
      card: "summary_large_image",
      title,
      description,
    },
  };
}

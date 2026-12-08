import type { MetadataRoute } from "next";

import { guidePath, guideUpdated, guides } from "@/lib/guides";
import { site } from "@/lib/site";

export default function sitemap(): MetadataRoute.Sitemap {
  const homeUpdated = new Date(site.homeUpdated);
  return [
    {
      url: site.url,
      lastModified: homeUpdated,
    },
    {
      url: `${site.url}/guides`,
      lastModified: homeUpdated,
    },
    ...guides.map((guide) => ({
      url: `${site.url}${guidePath(guide.slug)}`,
      lastModified: new Date(guideUpdated(guide)),
    })),
  ];
}

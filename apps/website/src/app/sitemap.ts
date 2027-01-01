import type { MetadataRoute } from "next";

import { guidePath, guideUpdated, guides } from "@/lib/guides";
import { privacyPolicy } from "@/lib/privacy-policy";
import { site } from "@/lib/site";
import { support } from "@/lib/support";
import { termsOfUse } from "@/lib/terms-of-use";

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
    {
      url: `${site.url}/changelog`,
      lastModified: homeUpdated,
    },
    {
      url: `${site.url}${privacyPolicy.path}`,
      lastModified: new Date(privacyPolicy.updated),
    },
    {
      url: `${site.url}${support.path}`,
      lastModified: new Date(support.updated),
    },
    {
      url: `${site.url}${termsOfUse.path}`,
      lastModified: new Date(termsOfUse.updated),
    },
    ...guides.map((guide) => ({
      url: `${site.url}${guidePath(guide.slug)}`,
      lastModified: new Date(guideUpdated(guide)),
    })),
  ];
}

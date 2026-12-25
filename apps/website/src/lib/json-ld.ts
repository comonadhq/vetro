import { faqs, faqAnswerText } from "@/lib/faq";
import { guideIndexSlugs } from "@/lib/guide-topics";
import { guideBySlug, guidePath, guidePublished, guideUpdated, type Guide } from "@/lib/guides";
import type { MacRelease } from "@/lib/mac-release";
import { releaseText } from "@/lib/release-copy";
import { site } from "@/lib/site";

export const organizationId = "https://comonad.co.uk/#org";
export const websiteId = `${site.url}/#website`;
export const appId = `${site.url}/#app`;

const isoDate = (day: string) => `${day}T00:00:00+00:00`;

export function organizationJsonLd() {
  return {
    "@context": "https://schema.org",
    "@type": "Organization",
    "@id": organizationId,
    name: "Comonad Limited",
    url: site.comonadUrl,
    description: site.entityDefinition,
    logo: `${site.url}/apple-icon.png`,
    sameAs: ["https://github.com/comonadhq"],
  };
}

export function websiteJsonLd() {
  return {
    "@context": "https://schema.org",
    "@type": "WebSite",
    "@id": websiteId,
    name: "Vetro",
    alternateName: ["Vetro for Mac", site.appStoreName],
    url: site.url,
    inLanguage: "en-GB",
    description: site.entityDefinition,
    publisher: { "@id": organizationId },
  };
}

export function softwareApplicationJsonLd(release: MacRelease) {
  return {
    "@context": "https://schema.org",
    "@type": "SoftwareApplication",
    "@id": appId,
    name: site.productName,
    alternateName: [site.name, site.appStoreName],
    applicationCategory: "UtilitiesApplication",
    applicationSubCategory: "Remote desktop",
    operatingSystem: `macOS ${release.minimumMacOS} or later`,
    softwareVersion: release.version,
    url: site.url,
    image: `${site.url}/opengraph-image`,
    screenshot: [
      `${site.url}/screens/client-workspace-trackpad-light.webp`,
      `${site.url}/screens/host-remote-access-light.webp`,
      `${site.url}/screens/ipad-workspace-keyboard-light.webp`,
    ],
    description: site.entityDefinition,
    downloadUrl: `${site.url}${site.downloadPath}`,
    license: "https://opensource.org/licenses/MIT",
    offers: [
      {
        "@type": "Offer",
        name: "Vetro for Mac",
        price: "0",
        priceCurrency: "USD",
        url: site.url,
        availability: "https://schema.org/InStock",
      },
      {
        "@type": "Offer",
        name: "Vetro for iPhone and iPad, yearly, after 3 free days",
        price: "24.99",
        priceCurrency: "USD",
        url: site.url,
        availability: "https://schema.org/InStock",
        priceSpecification: {
          "@type": "UnitPriceSpecification",
          price: "24.99",
          priceCurrency: "USD",
          billingDuration: "P1Y",
          unitCode: "ANN",
        },
      },
      {
        "@type": "Offer",
        name: "Vetro for iPhone and iPad, one-time purchase",
        price: "49.99",
        priceCurrency: "USD",
        url: site.url,
        availability: "https://schema.org/InStock",
      },
    ],
    featureList: [
      "Open-source Mac remote for iPhone and iPad",
      "MIT licence, with both apps and the protocol in one repository",
      "Wi-Fi, Tailscale built into Vetro, and your own Cloudflare Tunnel",
      "End-to-end encrypted with the Noise protocol",
      "One plan for all your Macs, with 3 free days in the yearly plan",
      "Trackpad, keyboard, dictation, Mac audio, clipboard and file drop",
      "CPU, memory and disk readings, clean-up and app removal",
      "Keep awake, sleep and lock",
    ],
    author: { "@id": organizationId },
    publisher: { "@id": organizationId },
  };
}

export function faqPageJsonLd(release: MacRelease) {
  return {
    "@context": "https://schema.org",
    "@type": "FAQPage",
    mainEntity: faqs.map((item) => ({
      "@type": "Question",
      name: item.question,
      acceptedAnswer: {
        "@type": "Answer",
        text: releaseText(faqAnswerText(item), release),
      },
    })),
  };
}

export function homeJsonLd(release: MacRelease) {
  return [organizationJsonLd(), websiteJsonLd(), softwareApplicationJsonLd(release), faqPageJsonLd(release)];
}

export function guidesIndexJsonLd() {
  return [
    {
      "@context": "https://schema.org",
      "@type": "CollectionPage",
      name: "Mac remote control guides",
      description: site.entityDefinition,
      url: `${site.url}/guides`,
      inLanguage: "en-GB",
      isPartOf: { "@id": websiteId },
      mainEntity: {
        "@type": "ItemList",
        itemListElement: guideIndexSlugs.map(guideBySlug).filter((guide) => guide !== undefined).map((guide, index) => ({
          "@type": "ListItem",
          position: index + 1,
          name: guide.title,
          url: `${site.url}${guidePath(guide.slug)}`,
        })),
      },
    },
    {
      "@context": "https://schema.org",
      "@type": "BreadcrumbList",
      itemListElement: [
        {
          "@type": "ListItem",
          position: 1,
          name: site.productName,
          item: site.url,
        },
        {
          "@type": "ListItem",
          position: 2,
          name: "Guides",
          item: `${site.url}/guides`,
        },
      ],
    },
  ];
}

export function guideJsonLd(guide: Guide) {
  const url = `${site.url}${guidePath(guide.slug)}`;
  return [
    {
      "@context": "https://schema.org",
      "@type": "TechArticle",
      headline: guide.title,
      description: guide.description,
      datePublished: isoDate(guidePublished(guide)),
      dateModified: isoDate(guideUpdated(guide)),
      inLanguage: "en-GB",
      image: `${url}/opengraph-image`,
      url,
      mainEntityOfPage: url,
      about: { "@id": appId },
      author: { "@id": organizationId },
      publisher: { "@id": organizationId },
      isPartOf: { "@id": websiteId },
    },
    {
      "@context": "https://schema.org",
      "@type": "BreadcrumbList",
      itemListElement: [
        {
          "@type": "ListItem",
          position: 1,
          name: site.productName,
          item: site.url,
        },
        {
          "@type": "ListItem",
          position: 2,
          name: "Guides",
          item: `${site.url}/guides`,
        },
        {
          "@type": "ListItem",
          position: 3,
          name: guide.title,
          item: url,
        },
      ],
    },
  ];
}

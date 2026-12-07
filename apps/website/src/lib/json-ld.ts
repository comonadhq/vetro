import { faqs, faqAnswerText } from "@/lib/faq";
import { guidePath, type Guide } from "@/lib/guides";
import { site } from "@/lib/site";

const published = "2026-12-05T00:00:00+00:00";

export function softwareApplicationJsonLd() {
  return {
    "@context": "https://schema.org",
    "@type": "SoftwareApplication",
    name: site.productName,
    alternateName: site.name,
    applicationCategory: "UtilitiesApplication",
    operatingSystem: "macOS 26 or later",
    softwareVersion: site.version,
    url: site.url,
    description: site.description,
    downloadUrl: site.dmgUrl,
    license: "https://opensource.org/licenses/MIT",
    isAccessibleForFree: true,
    offers: [
      {
        "@type": "Offer",
        name: "Vetro for Mac, free tier",
        price: "0",
        priceCurrency: "USD",
      },
      {
        "@type": "Offer",
        name: "Vetro Personal, yearly",
        price: "15.99",
        priceCurrency: "USD",
        priceSpecification: {
          "@type": "UnitPriceSpecification",
          price: "15.99",
          priceCurrency: "USD",
          billingDuration: "P1Y",
          unitCode: "ANN",
        },
      },
      {
        "@type": "Offer",
        name: "Vetro Personal, one-off",
        price: "39.99",
        priceCurrency: "USD",
      },
    ],
    featureList: [
      "Control your Mac from iPhone or iPad",
      "Works on home Wi-Fi with no router port",
      "Built-in Tailscale with no separate Tailscale app",
      "End-to-end encrypted on your Mac",
      "Vetro Display virtual Retina screen and Focus Window",
      "Open source under the MIT licence",
    ],
    author: {
      "@type": "Organization",
      name: "Comonad Limited",
      url: site.comonadUrl,
    },
    publisher: {
      "@type": "Organization",
      name: "Comonad Limited",
      url: site.comonadUrl,
    },
    sameAs: [site.githubUrl],
  };
}

export function faqPageJsonLd() {
  return {
    "@context": "https://schema.org",
    "@type": "FAQPage",
    mainEntity: faqs.map((item) => ({
      "@type": "Question",
      name: item.question,
      acceptedAnswer: {
        "@type": "Answer",
        text: faqAnswerText(item),
      },
    })),
  };
}

export function homeJsonLd() {
  return [softwareApplicationJsonLd(), faqPageJsonLd()];
}

export function guideJsonLd(guide: Guide) {
  const url = `${site.url}${guidePath(guide.slug)}`;
  return [
    {
      "@context": "https://schema.org",
      "@type": "TechArticle",
      headline: guide.title,
      description: guide.description,
      datePublished: published,
      dateModified: published,
      inLanguage: "en-GB",
      url,
      mainEntityOfPage: url,
      author: {
        "@type": "Organization",
        name: "Comonad Limited",
        url: site.comonadUrl,
      },
      publisher: {
        "@type": "Organization",
        name: "Comonad Limited",
        url: site.comonadUrl,
      },
      isPartOf: {
        "@type": "WebSite",
        name: site.productName,
        url: site.url,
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

import { site } from "@/lib/site";

export function softwareApplicationJsonLd() {
  return {
    "@context": "https://schema.org",
    "@type": "SoftwareApplication",
    name: site.name,
    applicationCategory: "UtilitiesApplication",
    operatingSystem: "macOS 26, iOS 26, iPadOS 26",
    softwareVersion: site.version,
    url: site.url,
    description: site.description,
    downloadUrl: site.dmgUrl,
    installUrl: site.releaseUrl,
    license: "https://opensource.org/licenses/MIT",
    isAccessibleForFree: true,
    offers: {
      "@type": "Offer",
      price: "0",
      priceCurrency: "USD",
      description:
        "Vetro for Mac is free. Vetro for iPhone and iPad has a free local-network tier and a paid Personal tier.",
    },
    featureList: [
      "Local network remote control over QUIC",
      "Tailscale remote control over QUIC",
      "Cloudflare Tunnel remote control over dual WebSockets",
      "Noise_IKpsk2 end-to-end encryption on Apple CryptoKit",
      "QR and manual pairing",
      "View-only kill switch and per-device revocation",
      "Virtual display, display switcher, and Focus Window",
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
    softwareRequirements:
      "macOS 26 or later for Vetro for Mac. iOS 26 or iPadOS 26 or later for Vetro for iPhone and iPad.",
  };
}

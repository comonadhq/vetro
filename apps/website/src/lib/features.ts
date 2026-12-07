import { link, text, type TextRun } from "@/lib/rich-text";
import { site } from "@/lib/site";
import { encryptionRuns, reportingRuns, routeRuns } from "@/lib/technical-copy";

export type PlanCard = {
  readonly title: string;
  readonly price: string;
  readonly cadence: string;
  readonly featured?: boolean;
  readonly body: readonly TextRun[];
  readonly highlights: readonly string[];
};

export const plansHeading = "Free for one Mac. Fair when you grow.";

export const plansSubheading = "No Vetro account. Upgrade only for multiple Macs or Cloudflare Tunnels.";

export const plans: readonly PlanCard[] = [
  {
    title: "Free.",
    price: "$0",
    cadence: "Vetro for Mac is always free",
    body: [
      text("Full controls for one paired Mac—at home on your Wi-Fi and away over built-in Tailscale."),
    ],
    highlights: [
      "1 paired Mac with every version 1.0 control",
      "Home Wi-Fi and built-in Tailscale included",
      "Vetro Display, Focus Window and Mac care",
    ],
  },
  {
    title: "Vetro Personal.",
    price: "$15.99/yr",
    cadence: "or $39.99 once (USD)",
    featured: true,
    body: [
      text(
        "$15.99 a year or $39.99 once in US dollars for unlimited Macs, Device Groups, and your own Cloudflare Tunnel or Quick Tunnel.",
      ),
    ],
    highlights: [
      "Unlimited Macs at home or over Tailscale",
      "Custom Device Groups (Home, Work, Servers)",
      "Your own Cloudflare Tunnel or opt-in Quick Tunnel",
    ],
  },
  {
    title: "Build it yourself.",
    price: "MIT",
    cadence: "Open source on GitHub",
    body: [
      text("Read every line, audit the encryption, or compile both apps from the "),
      link("repository", site.selfBuildUrl),
      text("."),
    ],
    highlights: [
      "Full Swift 6 source for macOS, iOS and iPadOS",
      "Official Noise test vectors and parser fuzzing",
      "Use, modify and share under MIT",
    ],
  },
];

export const curious = [
  { heading: "Encryption", runs: encryptionRuns },
  { heading: "Routes", runs: routeRuns },
  {
    heading: "Updates and releases",
    runs: [
      text(
        "The Mac app checks an Ed25519-signed Sparkle feed. Tagged releases are notarised and carry build provenance. Install with the disk image or Homebrew.",
      ),
    ],
  },
  { heading: "Reporting a problem", runs: reportingRuns },
];

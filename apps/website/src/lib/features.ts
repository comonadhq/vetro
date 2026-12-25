import { link, text, type TextRun } from "@/lib/rich-text";
import { site } from "@/lib/site";

export type PlanCard = {
  readonly title: string;
  readonly price: string;
  readonly cadence: string;
  readonly featured?: boolean;
  readonly body: readonly TextRun[];
  readonly highlights: readonly string[];
};

export const plansHeading = "What it costs";

export const plansSubheading = "No Vetro account for any of these.";

export const plans: readonly PlanCard[] = [
  {
    title: "Vetro for Mac",
    price: "Free",
    cadence: "The Mac app",
    body: [
      text(
        "Vetro for Mac is free to install on each of your Macs. To see and control a Mac, you need the plan in the iPhone and iPad app.",
      ),
    ],
    highlights: [
      "Pair a device and run Connection Check before you pay",
      "Vetro Display, Focus Window and Mac care",
      "Signed and notarised updates",
    ],
  },
  {
    title: "Vetro for iPhone and iPad",
    price: "$24.99/yr",
    cadence: "after 3 free days, or $49.99 once, in US dollars",
    featured: true,
    body: [
      text(
        "Try everything for 3 days, then pay $24.99 a year or $49.99 once, in US dollars, in the iPhone and iPad app. The 3 free days come with the yearly plan. The one-time purchase has no trial.",
      ),
    ],
    highlights: [
      "All your Macs",
      "Your Wi-Fi, Tailscale and your own Cloudflare Tunnel",
      "Every function, and later ones that run on your own devices",
    ],
  },
  {
    title: "The source",
    price: "MIT",
    cadence: "Read it, change it, build both apps",
    body: [
      text("MIT licence. Read it, change it, and build both apps yourself from the "),
      link("repository", site.selfBuildUrl),
      text("."),
    ],
    highlights: [
      "Mac app, iPhone and iPad app, and the protocol",
      "Official Noise test vectors and parser fuzzing",
      "The Mac app is free either way",
    ],
  },
];

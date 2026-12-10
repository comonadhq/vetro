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
    cadence: "One paired Mac",
    body: [
      text(
        "Vetro for Mac is free. One paired Mac is free, with every version 1.0 control, over your Wi-Fi or Tailscale.",
      ),
    ],
    highlights: [
      "Every version 1.0 control",
      "Your Wi-Fi or Tailscale",
      "Vetro Display, Focus Window and Mac care",
    ],
  },
  {
    title: "Vetro Personal",
    price: "$15.99/yr",
    cadence: "or $39.99 once, in US dollars",
    featured: true,
    body: [
      text(
        "$15.99 a year or $39.99 once, in US dollars, bought in the iPhone and iPad app. It adds unlimited Macs, Device Groups, and your own Cloudflare Tunnel or Quick Tunnel.",
      ),
    ],
    highlights: [
      "Unlimited Macs",
      "Device Groups",
      "Your own Cloudflare Tunnel or Quick Tunnel",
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

import { websiteAnalyticsNote } from "@/lib/page-copy";
import { link, text, type TextRun } from "@/lib/rich-text";
import { site } from "@/lib/site";

export type SupportAnswer = {
  readonly id: string;
  readonly question: string;
  readonly answer: readonly TextRun[];
};

export const support = {
  path: "/support",
  title: "Help with Vetro",
  documentTitle: "Help with Vetro | Vetro",
  description: "Write to the people who make Vetro, or find a short answer about pairing, connections and your plan.",
  updated: "2027-01-01",
  contact: [
    text("Write to us at "),
    link(site.supportEmail, `mailto:${site.supportEmail}`),
    text(". Tell us which iPhone or iPad and which Mac you use, and what you see on both screens. Never send a password or a pairing code."),
  ],
  answers: [
    {
      id: "get-vetro-for-mac",
      question: "Where is Vetro for Mac?",
      answer: [
        text("On your Mac, open "),
        link("vetro.comonad.co.uk/mac", "/mac"),
        text(". The download is free, and it starts by itself."),
      ],
    },
    {
      id: "pair",
      question: "How do I connect my iPhone or iPad to my Mac?",
      answer: [
        text("Open Vetro for Mac and go through its setup. If you see no code after that, choose Pair Device. In Vetro on your iPhone or iPad, tap Scan the Code and point the camera at the code. A new code appears every two minutes."),
      ],
    },
    {
      id: "no-connection-at-home",
      question: "Why does Vetro not find my Mac at home?",
      answer: [
        text("Both devices must be on the same Wi-Fi, and the Mac must be awake. On your iPhone or iPad, open the Settings app, then Privacy & Security, then Local Network, and turn on Vetro. On your Mac, open the same page in System Settings and turn on Vetro for Mac."),
      ],
    },
    {
      id: "away-from-home",
      question: "How do I reach my Mac away from home?",
      answer: [
        text("Sign in to the same Tailscale account in Vetro on both devices. Your Mac must be awake. The connection stays encrypted from end to end."),
      ],
    },
    {
      id: "plan",
      question: "How do I cancel or restore my plan?",
      answer: [
        text("To cancel the yearly plan, open Settings on your iPhone or iPad, tap your name, then Subscriptions. To restore a purchase, open Vetro, then Settings, then Plan. Tap the one that you see: Restore Purchases, See Prices or Pay Once Instead. On the page that opens, tap Restore Purchases. Apple handles payments and refunds."),
      ],
    },
    {
      id: "privacy",
      question: "What does Vetro know about me?",
      answer: [
        text(`The Vetro apps have no account, no ads and no tracking. ${websiteAnalyticsNote} The `),
        link("privacy policy", "/privacy"),
        text(" has the details."),
      ],
    },
  ] satisfies readonly SupportAnswer[],
} as const;

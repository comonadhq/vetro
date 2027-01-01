import { fact, whilePhoneBeta } from "@/lib/release-copy";
import { code, link, plainText, text, type TextRun } from "@/lib/rich-text";
import { site } from "@/lib/site";
import { lockScreenRule, nextConnection, setUpMac } from "@/lib/technical-copy";

export type FaqItem = {
  readonly question: string;
  readonly answer: readonly TextRun[];
};

export const faqs = [
  {
    question: "Where can I get the iPhone and iPad app?",
    answer: [
      text(
        `${whilePhoneBeta(`It will be listed as ${site.appStoreName}. It isn't on the App Store yet.`, `It is on the App Store as ${site.appStoreName}.`)} Vetro for Mac is free to download now.`,
      ),
    ],
  },
  {
    question: "What do I need to start?",
    answer: [
      text(
        `A Mac with ${fact.macNeeds}, and an iPhone or iPad with ${fact.phoneNeeds}. Install Vetro for Mac, then ${setUpMac}. Scan the QR code with Vetro on your phone.`,
      ),
    ],
  },
  {
    question: "Do I have to open a router port?",
    answer: [
      text(
        "No. At home, Vetro connects over your Wi-Fi. Away from home it uses Tailscale built into Vetro, or your own Cloudflare Tunnel. Neither needs a router port.",
      ),
    ],
  },
  {
    question: "Can I reach my Mac away from home without the Tailscale app?",
    answer: [
      text(
        "Yes. Sign in to Tailscale inside Vetro, on the Mac and then on your phone, with the same account. You need a Tailscale account, but not the Tailscale app.",
      ),
    ],
  },
  {
    question: "What does Vetro cost?",
    answer: [
      text(
        `Vetro for Mac is free. The iPhone and iPad app has one plan with every function for all your Macs. Pay $24.99 a year or $49.99 once, in US dollars. Prices shown in US dollars; the App Store shows the price in your local currency. It includes any applicable taxes, except in the United States and Canada, where any tax is added to the price. The 3 free days come with the yearly plan, for new subscribers. The one-time purchase has no trial. Before you pay, you can ${whilePhoneBeta("pair a Mac and run Connection Check", "try a Sample Mac, then pair your own Mac and check that Vetro can reach it")}. If your plan ends, your paired Macs stay in the app.`,
      ),
    ],
  },
  {
    question: "Can Tailscale or Cloudflare see my session?",
    answer: [
      text(
        "No. Vetro encrypts every frame and keystroke on your Mac with the Noise protocol before it leaves, on every route, including your Wi-Fi. Tailscale and Cloudflare carry encrypted traffic but can't read it.",
      ),
    ],
  },
  {
    question: "Is Vetro really open source?",
    answer: [
      text(
        "Yes. It is MIT-licensed, and the Mac app, the iPhone and iPad app and the protocol are in one repository on ",
      ),
      link("GitHub", site.githubUrl),
      text(". You can read all of it, and follow each change."),
    ],
  },
  {
    question: "Does Vetro get past the Lock Screen?",
    answer: [
      text(
        `No, not on its own. ${lockScreenRule} Vetro's own app lock only hides the Mac preview on your phone.`,
      ),
    ],
  },
  {
    question: "Can I use a Mac mini that has no monitor?",
    answer: [
      text("Yes. "),
      link("Vetro Display", "/guides/control-mac-mini-without-a-monitor"),
      text(
        " creates a Retina virtual screen sized to your phone or iPad. The Mac must be awake and signed in.",
      ),
    ],
  },
  {
    question: "What can I send between my phone and my Mac?",
    answer: [
      text(
        "Dictated text, which is transcribed on your phone. Mac audio while Vetro is in the foreground. Copied text and images, in both directions. Photos, videos and files of up to 2 GB each, which land in Downloads. Sending a file, a photo or the clipboard needs a session with control access.",
      ),
    ],
  },
  {
    question: "Can I check disk space and clean my Mac from my phone?",
    answer: [
      text(
        "Yes. Mac Resources shows CPU, memory, free disk space and the open apps. Free Up Space lists the junk in groups with sizes. You choose what goes, and nothing goes before you confirm.",
      ),
    ],
  },
  {
    question: "What can I do about sleep, lock and keeping the Mac awake?",
    answer: [
      text(
        `During a session, Vetro keeps the Mac awake. To keep it awake between sessions too, while it has power, turn on Stay Awake for Your Phone in Remote Access on the Mac. On a MacBook, leave the lid open. In a session with control access, you can lock the Mac or put it to sleep.`,
      ),
    ],
  },
  {
    question: "What state does the Mac need to be in?",
    answer: [
      text(
        `Awake and signed in, with Vetro for Mac open. ${nextConnection} If the Mac has restarted, log in at the Mac before you connect. Vetro doesn't do that for you.`,
      ),
    ],
  },
  {
    question: "Which devices work?",
    answer: [
      text(
        `Vetro for Mac ${fact.macRelease} needs ${fact.macNeeds}. Install it from the disk image or with Homebrew: `,
      ),
      code(fact.brewCommand),
      text(
        `. The phone app needs ${fact.phoneNeeds}, and foldable layouts need iOS 27.1 or later. Vetro is built for the Mac.`,
      ),
    ],
  },
  {
    question: "Do I need a Vetro account?",
    answer: [
      text(
        "No. Pairing uses a QR code, or typed details and a 6-digit code. You may need a Tailscale or Cloudflare account for those routes.",
      ),
    ],
  },
  {
    question: "How do I report a security problem?",
    answer: [
      text("Write to "),
      link("the security address in the footer", `mailto:${site.securityEmail}`),
      text(", or open a private "),
      link("GitHub Security Advisory", site.advisoriesUrl),
      text(". Please don't file a public issue. We acknowledge reports within 48 hours."),
    ],
  },
] satisfies readonly FaqItem[];

export function faqAnswerText(item: FaqItem): string {
  return plainText(item.answer);
}

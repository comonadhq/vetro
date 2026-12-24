import { code, link, plainText, text, type TextRun } from "@/lib/rich-text";
import { site } from "@/lib/site";

export type FaqItem = {
  readonly question: string;
  readonly answer: readonly TextRun[];
};

export const faqs = [
  {
    question: "Where can I get the iPhone and iPad app?",
    answer: [
      text(
        `It will be listed as ${site.appStoreName}. It isn't on the App Store yet. Vetro for Mac is free to download now, and you can `,
      ),
      link("build the iPhone and iPad app yourself", "/guides/build-vetro-yourself"),
      text(" from GitHub."),
    ],
  },
  {
    question: "What do I need to start?",
    answer: [
      text(
        "A Mac on macOS 26 or later, and an iPhone or iPad on iOS or iPadOS 26 or later. Install Vetro for Mac, allow Screen Recording and Accessibility, click Start Hosting, and scan the QR code with Vetro on your phone.",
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
        "Vetro for Mac is free. The iPhone and iPad app has one plan with every function for all your Macs. Try everything for 3 days, then pay $24.99 a year or $49.99 once, in US dollars. The 3 free days come with the yearly plan. Before you pay, you can pair a Mac and run Connection Check. If your plan ends, your paired Macs stay in the app.",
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
      text(". You can read the code and build both apps yourself."),
    ],
  },
  {
    question: "Does Vetro get past the Lock Screen?",
    answer: [
      text(
        "No. macOS keeps the Lock Screen, Secure Input fields and FileVault protected, and Vetro doesn't bypass them. Vetro's own app lock only hides the Mac preview on your phone.",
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
        "Dictated text, which is transcribed on your phone. Mac audio while Vetro is in the foreground. The clipboard, in both directions. Files of up to 100 MB, which land in Downloads. Sending a file or the clipboard needs a session with control access.",
      ),
    ],
  },
  {
    question: "Can I check disk space and clear caches from my phone?",
    answer: [
      text(
        "Yes. Mac Resources shows CPU, memory and free disk space. Vetro shows a preview before it clears caches or moves an app to Trash.",
      ),
    ],
  },
  {
    question: "What can I do about sleep, lock and keeping the Mac awake?",
    answer: [
      text(
        "During a session, Vetro keeps the Mac awake. In a session with control access, use More to lock the Mac or put it to sleep.",
      ),
    ],
  },
  {
    question: "What state does the Mac need to be in?",
    answer: [
      text(
        "Signed in, with Start Hosting on. Launch at Startup opens Vetro for Mac, but you still click Start Hosting. If the Mac has restarted, log in at the Mac before you connect. Vetro doesn't do that for you.",
      ),
    ],
  },
  {
    question: "Which devices work?",
    answer: [
      text(
        `Vetro for Mac ${site.version} needs macOS 26 or later, on Apple silicon or Intel. Install it from the disk image or with Homebrew: `,
      ),
      code(site.brewCommand),
      text(
        ". The phone app needs iOS 26 or iPadOS 26 or later, and foldable layouts need iOS 27.1 or later. Vetro is built for the Mac.",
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

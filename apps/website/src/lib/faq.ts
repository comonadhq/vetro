import { code, link, plainText, text, type TextRun } from "@/lib/rich-text";
import { site } from "@/lib/site";

export type FaqItem = {
  readonly question: string;
  readonly answer: readonly TextRun[];
};

export const faqs = [
  {
    question: "Where is the iPhone and iPad app?",
    answer: [
      text(`It will be listed as ${site.appStoreName}. It isn't on the App Store yet. Vetro for Mac is free to download now, and you can `),
      link("build the iPhone and iPad app yourself", "/guides/build-vetro-yourself"),
      text(" from GitHub."),
    ],
  },
  {
    question: "How do I control my Mac from my iPhone?",
    answer: [
      text(
        "Install Vetro for Mac, which is free and needs macOS 26 or later. Allow Screen Recording and Accessibility, click Start Hosting, and scan the QR code with Vetro on your iPhone. You see your Mac's screen and control it with a Mac trackpad and keyboard. ",
      ),
      link("How to control your Mac from your iPhone", "/guides/control-mac-from-iphone"),
      text("."),
    ],
  },
  {
    question: "Can I use my Mac from an iPad without port forwarding?",
    answer: [
      text(
        "Yes. At home the iPad finds your Mac on Wi-Fi. Away from home, sign in to Tailscale inside Vetro, or with Vetro Personal use a Cloudflare Tunnel that only makes outbound connections. You don't open a router port.",
      ),
    ],
  },
  {
    question: "Do I need to open a router port or install Tailscale?",
    answer: [
      text(
        "No. At home, Vetro connects directly over your Wi-Fi with zero router changes. Away from home, sign in to Tailscale inside Vetro—no Tailscale app needed. With Vetro Personal, you can also use your own Cloudflare Tunnel or a Quick Tunnel.",
      ),
    ],
  },
  {
    question: "Is Vetro free?",
    answer: [
      text(
        "Vetro for Mac is free, and the free tier covers one paired Mac with full controls on Wi-Fi and over Tailscale. Vetro Personal is $15.99 a year or $39.99 once in US dollars for more Macs, Device Groups, and your own Cloudflare Tunnel or Quick Tunnel. No Vetro account.",
      ),
    ],
  },
  {
    question: "Is it end-to-end encrypted, and what does Cloudflare see?",
    answer: [
      text(
        "Yes. Every frame and keystroke is encrypted on your Mac with Noise before it leaves—on Wi-Fi, Tailscale and Cloudflare Tunnels. Cloudflare only sees encrypted data, never your screen or typing.",
      ),
    ],
  },
  {
    question: "Can Vetro unlock my Mac or see password fields?",
    answer: [
      text(
        "No. macOS keeps the Lock Screen, Secure Input fields and FileVault protected. Vetro's app lock hides Mac previews on your iPhone or iPad. ",
      ),
      link("Set up Privacy Lock", "/guides/protect-vetro-with-privacy-lock"),
      text("."),
    ],
  },
  {
    question: "Can I control a Mac mini with no monitor?",
    answer: [
      text(
        "Yes. Vetro Display creates a crisp Retina virtual screen sized to your iPhone or iPad when no monitor is plugged in, and both touch controls and physical keyboards or mice work on iPhone and iPad. ",
      ),
      link("Headless Mac mini guide", "/guides/control-mac-mini-without-a-monitor"),
      text("."),
    ],
  },
  {
    question: "Can I dictate, hear Mac sound, share the clipboard or send files?",
    answer: [
      text(
        "Yes. Vetro transcribes dictation on your iPhone or iPad, plays Mac sound while in the foreground and sends files up to 100 MB to Downloads. Use a session with control access to send a file or the clipboard to the Mac. ",
      ),
      link("Use audio, file drop, the clipboard and dictation", "/guides/mac-audio-files-and-dictation"),
      text("."),
    ],
  },
  {
    question: "Can I check Mac load or clear caches safely?",
    answer: [
      text(
        "Yes. Open Mac Resources for live CPU, memory and free disk space. Vetro shows a preview before it clears caches or moves an app to Trash. ",
      ),
      link("Clear caches or move an app to Trash", "/guides/clear-caches-and-remove-apps"),
      text("."),
    ],
  },
  {
    question: "Can I keep my Mac awake, or sleep or lock it?",
    answer: [
      text(
        "Yes. Vetro keeps the Mac awake during an active session. To lock the Mac or put it to sleep, use the More menu during a session with control access. ",
      ),
      link("Use Mac Resources and power controls", "/guides/mac-power-and-resources"),
      text("."),
    ],
  },
  {
    question: "Does my Mac need to be on?",
    answer: [
      text(
        "Your Mac must be signed in with Start Hosting enabled. Launch at Startup opens Vetro for Mac, and you still click Start Hosting before devices connect.",
      ),
    ],
  },
  {
    question: "Which devices and systems are supported?",
    answer: [
      text(
        `Vetro for Mac (${site.version}) requires macOS 26 or later on Apple silicon or Intel. Install via DMG or Homebrew: `,
      ),
      code(site.brewCommand),
      text(". The Client requires iOS 26 or iPadOS 26+, with foldable layouts on iOS 27.1+."),
    ],
  },
  {
    question: "Is Vetro safe to use?",
    answer: [
      text(
        "Every frame and keystroke is encrypted on your Mac with the Noise protocol before it leaves, on every route. Pairing needs a QR code or a 6-digit code, you can revoke a paired device from the Mac, and the code is open source under the MIT licence. Vetro does not bypass the Lock Screen, Secure Input or FileVault.",
      ),
    ],
  },
  {
    question: "Is there a free app to control a Mac from an iPhone?",
    answer: [
      text(
        "Vetro for Mac is free, and the free tier covers one Mac with full controls on Wi-Fi and over Tailscale. No Vetro account. The iPhone and iPad app isn't on the App Store yet.",
      ),
    ],
  },
  {
    question: "Is Vetro open source, and how do I report a security issue?",
    answer: [
      text("Yes, under the MIT licence on "),
      link("GitHub", site.githubUrl),
      text(". Report vulnerabilities privately to "),
      link(site.securityEmail, `mailto:${site.securityEmail}`),
      text(" or via a GitHub Security Advisory; we acknowledge reports within 48 hours."),
    ],
  },
] satisfies readonly FaqItem[];

export function faqAnswerText(item: FaqItem): string {
  return plainText(item.answer);
}

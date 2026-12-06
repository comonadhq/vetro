import { code, coming, later, link, plainText, text, type TextRun } from "@/lib/rich-text";
import { site } from "@/lib/site";

export type FaqItem = {
  readonly question: string;
  readonly answer: readonly TextRun[];
};

export const faqs = [
  {
    question: "Can I control my Mac from my iPhone or iPad with Vetro?",
    answer: [
      text(
        "Yes. Vetro is remote control for your Mac. It shows your Mac's screen on your iPhone or iPad and lets you control it with an on-screen trackpad and keyboard, or a physical keyboard or mouse. You need Vetro for Mac on macOS 26 or later, on Apple silicon or Intel, and iOS 26 or iPadOS 26 or later.",
      ),
    ],
  },
  {
    question: "Where is the iPhone and iPad app?",
    answer: [text("It isn't on the App Store yet. Vetro for Mac is a free download now.")],
  },
  {
    question: "Do I need to open a port on my router?",
    answer: [
      text(
        "No. At home your iPhone or iPad finds the Mac on your Wi-Fi. Away from home, Tailscale or a Cloudflare Tunnel makes the connection. The Mac doesn't open a port on your router.",
      ),
    ],
  },
  {
    question: "Do I need Tailscale?",
    answer: [
      text("Not at home. At home, Vetro runs on your Wi-Fi. "),
      text(
        "When you're away, sign in to Tailscale in Vetro. You don't need the Tailscale app. With Vetro Personal, you can also use your own Cloudflare Tunnel, or switch on a Quick Tunnel.",
      ),
    ],
  },
  {
    question: "Can I use Vetro away from home?",
    answer: [
      text("Yes. "),
      text(
        "Sign in to Tailscale in Vetro. The free tier reaches one Mac this way. With Vetro Personal you can reach more Macs, or use a Cloudflare Tunnel. You don't need the Tailscale app, and you don't install Cloudflare's tunnel tool yourself. Vetro fetches a pinned copy. ",
      ),
      later("If the Mac is asleep, you can wake it. "),
      text("After a restart, sign in on the Mac first."),
    ],
  },
  {
    question: "Is Vetro free?",
    answer: [
      text(
        "Vetro for Mac is free. The free tier gives you one Mac with full controls, at home on your Wi-Fi or away from home over Tailscale. Personal is $15.99 a year or $39.99 once, in US dollars, and adds more than one Mac, Device Groups, and your own Cloudflare Tunnel or a Quick Tunnel. There's no Vetro account. A hosted relay from Comonad is planned for later and isn't in this beta.",
      ),
    ],
  },
  {
    question: "Is it end-to-end encrypted?",
    answer: [
      text(
        "Yes. What you see and type is encrypted on the Mac before it leaves, on Wi-Fi, on Tailscale and through a Cloudflare Tunnel. A tunnel carries encrypted data only.",
      ),
    ],
  },
  {
    question: "What does Cloudflare see?",
    answer: [
      text(
        "Only encrypted data. Cloudflare ends ordinary web encryption at its edge, but Vetro doesn't rely on that layer, so your picture and keystrokes aren't exposed there.",
      ),
    ],
  },
  {
    question: "Can it unlock my Mac or see Secure Input?",
    answer: [
      text(
        "No. Vetro doesn't bypass the Lock Screen, Secure Input fields or FileVault. Missing Accessibility permission leaves Vetro view-only. Face ID in Vetro locks the app on your phone, so the picture of your Mac stays hidden. It doesn't unlock the Mac.",
      ),
    ],
  },
  {
    question: "Can I use it with a Mac mini that has no monitor?",
    answer: [
      text(
        "Yes. Vetro can open a virtual display sized for your iPhone or iPad. If that isn't available, it stays on a physical display. ",
      ),
      link("Control a Mac mini with no monitor", "/guides/control-mac-mini-without-a-monitor"),
      text("."),
    ],
  },
  {
    question: "How do I report a security issue?",
    answer: [
      text("Email "),
      link(site.securityEmail, `mailto:${site.securityEmail}`),
      text(
        ", or open a private GitHub Security Advisory. Don't file a public issue for a vulnerability. Reports are acknowledged within 48 hours.",
      ),
    ],
  },
  {
    question: "Is Vetro open source?",
    answer: [
      text("Yes. It's under the MIT licence. You can read it, change it and build it. "),
      link("Source on GitHub", site.githubUrl),
      text(". "),
      link("Build Vetro yourself", "/guides/build-vetro-yourself"),
      text("."),
    ],
  },
  {
    question: "Does it work on a regular iPhone?",
    answer: [text("Yes. You don't need a foldable. On a foldable iPhone with iOS 27.1 or later, the layout adapts.")],
  },
  {
    question: "Can I use a keyboard or a mouse?",
    answer: [
      text(
        "Yes. Connect a keyboard, or use a mouse, and control your Mac with it. You can also use the on-screen trackpad and Mac keyboard.",
      ),
    ],
  },
  {
    question: "Which systems does it need?",
    answer: [
      text(
        "Vetro for Mac needs macOS 26 or later, and it runs on Apple silicon and Intel. The iPhone and iPad app needs iOS 26 or iPadOS 26 or later.",
      ),
    ],
  },
  {
    question: "Can I see how busy my Mac is?",
    answer: [coming("Yes. From your iPhone or iPad you can see the Mac's CPU, memory and free disk space.")],
  },
  {
    question: "Can it delete things without asking?",
    answer: [
      coming(
        "No. You can clear caches and junk, or uninstall an app, from your iPhone or iPad. Every clean-up shows a preview first, and asks you to confirm.",
      ),
    ],
  },
  {
    question: "Can I dictate into the Mac?",
    answer: [
      coming("Yes. Use the microphone on your iPhone or iPad. The audio stays on your device and isn't sent to Vetro."),
    ],
  },
  {
    question: "Can I hear the Mac?",
    answer: [coming("Yes. The sound from your Mac plays on your phone or iPad.")],
  },
  {
    question: "Can I send files?",
    answer: [
      coming(
        "Yes. Send a file or a photo to your Mac. It arrives in your Downloads folder, and each file can be up to 100 MB.",
      ),
    ],
  },
  {
    question: "Does the clipboard work between the devices?",
    answer: [
      coming(
        "Yes. Copy on the Mac is ready to paste on your phone. To copy from your phone onto the Mac, you tap to send it. In view-only, the clipboard isn't shared.",
      ),
    ],
  },
  {
    question: "Can I wake, sleep or lock the Mac?",
    answer: [
      coming("Yes. You can put your Mac to sleep, or lock it, from your iPhone or iPad. "),
      later("You can wake it from your iPhone or iPad. "),
      text(
        "After a restart, sign in on the Mac first. Vetro doesn't sign in for you, and it doesn't unlock the Mac with a saved password.",
      ),
    ],
  },
  {
    question: "Does it keep the Mac awake?",
    answer: [coming("Yes. Vetro can keep your Mac awake while you're connected.")],
  },
  {
    question: "Does my Mac need to be on?",
    answer: [
      text("Your Mac needs to be signed in. "),
      later("If it's asleep, you can wake it from your phone or iPad. "),
      text("After a restart, sign in on the Mac first. Vetro doesn't sign in for you."),
    ],
  },
  {
    question: "Does Vetro open when my Mac starts?",
    answer: [
      text(
        "Yes, if you turn on Launch at Startup. It opens Vetro for Mac. You still click Start Hosting before a phone or iPad can connect.",
      ),
    ],
  },
  {
    question: "What do I install on the Mac?",
    answer: [
      text(
        `Vetro for Mac, version ${site.version}. It's the current public beta. Download it from this page, or install it with Homebrew: `,
      ),
      code(site.brewCommand),
      text(". It needs macOS 26 or later, on Apple silicon or Intel, and it updates itself."),
    ],
  },
] satisfies readonly FaqItem[];

export function faqAnswerText(item: FaqItem): string {
  return plainText(item.answer);
}

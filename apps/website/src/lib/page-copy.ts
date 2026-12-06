import { coming, later, link, text, type Availability, type TextRun } from "@/lib/rich-text";
import { site } from "@/lib/site";

export const heroLead: readonly TextRun[] = [
  text(
    "Vetro for Mac is free remote control for your Mac. At home it runs on your Wi-Fi. Away from home, ",
  ),
  text("sign in to Tailscale in Vetro"),
  text(" for one Mac at no cost. Vetro Personal adds more Macs and Cloudflare Tunnels. "),
  text("You don't need the Tailscale app."),
];

export const heroBeta = "This is a public beta, and the iPhone and iPad app isn't on the App Store yet.";

export const heroFinePrint = `Free Mac app. Public beta, version ${site.version}. Needs macOS 26 or later, on Apple silicon or Intel.`;

export const scenesHeading = "Where you might use it.";

export type Scene = {
  readonly title: string;
  readonly availability?: Availability;
  readonly body: readonly TextRun[];
};

export const scenes: readonly Scene[] = [
  {
    title: "From the sofa",
    body: [
      text(
        "The Mac is in the study. You're in the other room with your iPad. Open Vetro and carry on. At home, it runs on your own Wi-Fi, and your router stays as it is. ",
      ),
      coming("Vetro can keep the Mac awake while you're connected."),
    ],
  },
  {
    title: "From the train",
    body: [
      text("You started something on your Mac and left. From your phone, check how it's getting on. "),
      later("If the Mac is asleep, you can wake it. "),
      text("Away from home, "),
      text("sign in to Tailscale in Vetro. You don't need the Tailscale app. "),
      text("With Vetro Personal, you can also use a Cloudflare Tunnel."),
    ],
  },
  {
    title: "Check on your Mac and tidy it up",
    availability: "1.0",
    body: [
      text(
        "From your iPhone or iPad, see how busy the Mac is: its CPU, memory and free disk space. You can clear caches and junk to free up space, or uninstall an app. Every clean-up shows a preview first, and asks you to confirm.",
      ),
    ],
  },
  {
    title: "Talk it in",
    availability: "1.0",
    body: [
      text(
        "Dictate into your Mac with the microphone on your iPhone or iPad. The audio stays on your device. It isn't sent to Vetro.",
      ),
    ],
  },
  {
    title: "Hear the Mac",
    availability: "1.0",
    body: [text("Hear the sound from your Mac on your phone or iPad.")],
  },
  {
    title: "Send a file",
    availability: "1.0",
    body: [text("Send a file or a photo to your Mac. It arrives in your Downloads folder.")],
  },
  {
    title: "Copy here, paste there",
    availability: "1.0",
    body: [
      text("Copy on your Mac and paste on your phone. To copy from your phone onto the Mac, you tap to send it."),
    ],
  },
  {
    title: "Put it to sleep, or lock it",
    availability: "1.0",
    body: [text("Put your Mac to sleep, or lock it, from your iPhone or iPad.")],
  },
  {
    title: "Wake it",
    availability: "later",
    body: [text("Wake a sleeping Mac from your iPhone or iPad.")],
  },
  {
    title: "A Mac with no screen",
    body: [
      text(
        "A Mac on a shelf with nothing plugged in? Vetro can open a sharp display sized to your phone or iPad. If your Mac can't do that, it keeps to a physical display.",
      ),
    ],
  },
  {
    title: "One window, nothing else",
    body: [
      text(
        "Show just the window you need. If it moves, resizes or closes, Vetro lets go of the click. Nothing underneath gets hit by mistake.",
      ),
    ],
  },
  {
    title: "A keyboard on the iPad",
    body: [
      text(
        "Connect a keyboard, or use a mouse, and work on your Mac the way you would at a desk. Or use the on-screen trackpad and Mac keyboard. Both work in the same session.",
      ),
    ],
  },
  {
    title: "Just watching",
    body: [
      text("Keep an eye on something without touching it. View-only shows the picture and ignores input."),
    ],
  },
];

export const stepsHeading = "How to control your Mac from your iPhone or iPad";

export const stepsIntro =
  "Install Vetro for Mac, allow two ordinary permissions, click Start Hosting, and pair your iPhone or iPad. That's the whole path.";

export type Step = {
  readonly title: string;
  readonly paragraphs: readonly (readonly TextRun[])[];
};

export const steps: readonly Step[] = [
  {
    title: "Install Vetro for Mac",
    paragraphs: [
      [
        text("Download it and open it. It's free, and it needs macOS 26 or later. It runs on Apple silicon and Intel. "),
        link("Download for Mac", site.dmgUrl),
        text(". "),
        link("Install Vetro on a Mac", "/guides/install-vetro-on-mac"),
        text("."),
      ],
    ],
  },
  {
    title: "Allow two permissions, then start hosting",
    paragraphs: [
      [
        text(
          "When your Mac asks, allow Screen Recording and Accessibility. These are ordinary Mac permissions. If you leave Accessibility off, Vetro stays view-only.",
        ),
      ],
      [
        text(
          'Then click Start Hosting. Pairing is only offered once the Mac is already hosting. There\'s no second "share" step after you pair.',
        ),
      ],
      [
        text(
          "The next time you open Vetro for Mac, click Start Hosting again before a paired phone or iPad can connect. There's a Launch at Startup option if you want the app to open when your Mac starts. It opens the app. It doesn't start hosting by itself.",
        ),
      ],
    ],
  },
  {
    title: "Pair your iPhone or iPad",
    paragraphs: [
      [
        text(
          "Scan the QR code on your Mac with Vetro for iPhone and iPad. Or type the details in by hand. If you type them, you'll confirm a 6-digit code, and the pairing offer runs out after two minutes. Then connect. ",
        ),
        link("Pair your iPhone or iPad with your Mac", "/guides/pair-iphone-and-mac"),
        text(
          ". The iPhone and iPad app isn't on the App Store yet. The code is open, and you can build the app yourself. ",
        ),
        link("Build Vetro yourself", "/guides/build-vetro-yourself"),
        text("."),
      ],
    ],
  },
];

export const specsLine =
  "Mac: macOS 26 or later, on Apple silicon and Intel. iPhone and iPad: iOS 26 or iPadOS 26 or later. Free for one Mac at home or over Tailscale, Vetro Personal for more Macs and Cloudflare Tunnels. End-to-end encrypted. Open source, MIT. Vetro for Mac is free. No Vetro account.";

export const specsComing =
  "Dictate into the Mac, hear its sound, send files, and copy between devices. Sleep or lock the Mac, and keep it awake while you're connected. See CPU, memory and free disk space. Clear caches and junk, or uninstall an app, with a preview first.";

export const specsLater = "Wake a sleeping Mac from your iPhone or iPad.";

export const trademarkCredit =
  "Apple, iPhone, iPad, iPadOS, Mac, Mac mini, macOS, Face ID, FileVault, Bonjour and CryptoKit are trademarks of Apple Inc., registered in the U.S. and other countries and regions. App Store is a service mark of Apple Inc. Cloudflare, Cloudflare Tunnel and Cloudflare Access are trademarks of Cloudflare, Inc. Tailscale is a trademark of Tailscale Inc. WireGuard is a registered trademark of Jason A. Donenfeld. Vetro is not made or endorsed by these companies or people.";

export const downloadHeading = "Download Vetro for Mac";

export const downloadBody = `It's free. This is the public beta, version ${site.version}, and it needs macOS 26 or later, on Apple silicon or Intel. Then pair your iPhone or iPad.`;

export const guidesHeading = "Guides";

export const guidesLead = "How to set Vetro up, and what happens to the session on the way.";

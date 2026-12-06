import { link, text, type Availability, type TextRun } from "@/lib/rich-text";
import { site } from "@/lib/site";
import { encryptionRuns, reportingRuns, routeRuns } from "@/lib/technical-copy";

export type FeatureItem = {
  readonly title: string;
  readonly availability?: Availability;
  readonly body?: readonly TextRun[];
};

export type FeatureGroup = {
  readonly id?: string;
  readonly heading: string;
  readonly items: readonly FeatureItem[];
};

export type Standout = {
  readonly title: string;
  readonly availability?: Availability;
  readonly body: readonly TextRun[];
};

export const featuresHeading = "What you can do from your phone";

export const standouts: readonly Standout[] = [
  {
    title: "A built-in tunnel. No Tailscale app.",
    body: [
      text(
        "Away from home, sign in to Tailscale once on your Mac and scan a code. You don't need the Tailscale app. With Vetro Personal, you can also use your own Cloudflare Tunnel, or switch on a Quick Tunnel. A Quick Tunnel stays off until you turn it on, asks for your approval on the Mac, and closes when it's idle. You don't install Cloudflare's tunnel tool yourself. Vetro fetches a pinned copy. Vetro tries your home Wi-Fi first, then Tailscale, then a tunnel, and starts again if your network changes.",
      ),
    ],
  },
  {
    title: "Open source, under the MIT licence",
    body: [
      text(
        "You can read every line of the code and build the apps yourself. The MIT licence lets you use it, change it and share it. The encryption is written in the open, checked against official test vectors, and has no third-party crypto library behind it. The parts that read data off the network are fuzz-tested. ",
      ),
      link("Build Vetro yourself", "/guides/build-vetro-yourself"),
      text(". "),
      link("Source on GitHub", site.githubUrl),
      text("."),
    ],
  },
  {
    title: "Encrypted on your Mac, even through a tunnel",
    body: [
      text(
        "What you see and type is encrypted on your Mac before it leaves. That holds on your Wi-Fi, on Tailscale, and through a Cloudflare Tunnel. A tunnel still ends its own ordinary encryption at Cloudflare's edge, so Vetro doesn't rely on it. What reaches Cloudflare is already scrambled, so the picture and the typing don't arrive in the clear. ",
      ),
      link("How Vetro keeps a session private", "/guides/how-vetro-encryption-works"),
      text("."),
    ],
  },
];

export const featureGroups: readonly FeatureGroup[] = [
  {
    heading: "Seeing and controlling the Mac",
    items: [
      {
        title: "See your Mac and use it from your iPhone or iPad.",
        body: [text("It works on a regular iPhone. You don't need a foldable.")],
      },
      {
        title: "Touch the picture.",
        body: [text("Tap, right-click, scroll, and hold then drag. Pinch to zoom, from 1× to 8×.")],
      },
      {
        title: "On-screen trackpad and Mac keyboard.",
        body: [text("Both work in the same session.")],
      },
      {
        title: "A pointer that keeps up.",
        body: [
          text(
            "Vetro draws the pointer on your phone, ahead of the picture, so it stays under your finger while the picture catches up.",
          ),
        ],
      },
      {
        title: "Keyboard and mouse.",
        body: [text("Connect a keyboard, or use a mouse, and control the Mac with them.")],
      },
      { title: "More room on iPad." },
      {
        title: "A layout for foldable iPhones.",
        body: [text("It switches on with iOS 27.1 or later.")],
      },
      {
        title: "Watch without touching.",
        body: [
          text(
            "View-only shows the picture and ignores input. If Accessibility isn't allowed on the Mac, view-only is on whether you want it or not.",
          ),
        ],
      },
    ],
  },
  {
    heading: "Screens and windows",
    items: [
      {
        title: "Pick which screen you see.",
        body: [
          text(
            "If your Mac has more than one display, choose between them. Vetro closes input before it switches, then opens it on the new screen.",
          ),
        ],
      },
      {
        title: "Follow one window.",
        body: [text("If it moves, resizes or closes, or the switch fails, Vetro lets go of the click.")],
      },
      {
        title: "A display sized to your phone or iPad.",
        body: [
          text("If your Mac has no screen, it can open a sharp one. If it can't, it keeps to a physical display."),
        ],
      },
    ],
  },
  {
    heading: "Sound, files and the clipboard",
    items: [
      {
        title: "Dictate into the Mac.",
        availability: "1.0",
        body: [
          text(
            "Use the microphone on your iPhone or iPad. The audio stays on your device and isn't sent to Vetro.",
          ),
        ],
      },
      {
        title: "Hear the Mac.",
        availability: "1.0",
        body: [text("The sound from your Mac plays on your phone or iPad.")],
      },
      {
        title: "Send a file or a photo.",
        availability: "1.0",
        body: [text("It arrives in the Downloads folder on your Mac, up to 100 MB.")],
      },
      {
        title: "Copy on one device and paste on the other.",
        availability: "1.0",
        body: [
          text(
            "Copy on the Mac is ready to paste on your phone. To copy from your phone onto the Mac, you tap to send it. In view-only, the clipboard isn't shared.",
          ),
        ],
      },
    ],
  },
  {
    heading: "Check on the Mac, and tidy it up",
    items: [
      {
        title: "See how busy the Mac is.",
        availability: "1.0",
        body: [text("From your iPhone or iPad, you can see CPU, memory and free disk space.")],
      },
      {
        title: "Clear caches and junk, or uninstall an app.",
        availability: "1.0",
        body: [text("Every clean-up shows a preview first, and asks you to confirm.")],
      },
    ],
  },
  {
    heading: "Wake, sleep and lock",
    items: [
      {
        title: "Sleep or lock your Mac",
        availability: "1.0",
        body: [text("From your iPhone or iPad.")],
      },
      {
        title: "Wake your Mac",
        availability: "later",
        body: [text("From your iPhone or iPad, on the same network.")],
      },
      {
        title: "Keep the Mac awake",
        availability: "1.0",
        body: [text("While you're connected.")],
      },
    ],
  },
  {
    id: "at-home-or-away",
    heading: "At home or away: do you need to open a router port?",
    items: [
      {
        title: "At home, your Wi-Fi is enough.",
        body: [
          text("Your iPhone or iPad finds your Mac on the network. Your router doesn't need a port opened."),
        ],
      },
      {
        title: "Away from home, sign in to Tailscale in Vetro.",
        body: [
          text(
            "You don't need the Tailscale app. The free tier reaches one Mac over Tailscale. You can also use your own Cloudflare Tunnel, or switch on a Quick Tunnel. Both tunnels are part of Vetro Personal.",
          ),
        ],
      },
      {
        title: "It picks the route for you.",
        body: [
          text("Home first, then Tailscale, then a tunnel. If your network changes, it starts again at the top."),
        ],
      },
      {
        title: "You don't install Cloudflare's tunnel tool yourself.",
        body: [text("Vetro fetches a pinned copy.")],
      },
    ],
  },
  {
    id: "privacy",
    heading: "Privacy and control",
    items: [
      { title: "A badge on your Mac while someone's connected." },
      { title: "Disconnect any paired device from the Mac menu." },
      {
        title: "Pair once.",
        body: [
          text(
            "Scan a QR code, or type the details and confirm a 6-digit code. The pairing offer runs out after two minutes.",
          ),
        ],
      },
      {
        title: "Lock the app with Face ID.",
        body: [
          text(
            "The picture of your Mac stays hidden until you unlock the app. This locks Vetro on your phone. It doesn't unlock your Mac.",
          ),
        ],
      },
      {
        title: "It doesn't get around your Mac's own protection.",
        body: [
          text(
            "Vetro doesn't bypass the Lock Screen, Secure Input fields or FileVault. After a restart, sign in on the Mac first.",
          ),
        ],
      },
      {
        title: "Launch at Startup.",
        body: [
          text(
            "You can have Vetro for Mac open when your Mac starts. You still click Start Hosting before a phone or iPad can connect.",
          ),
        ],
      },
      { title: "No Vetro account." },
      {
        title: "Updates come signed.",
        body: [text("Vetro for Mac checks a signed update feed. Releases are notarised.")],
      },
    ],
  },
];

export const plansHeading = "Free for Mac, with a Personal plan";

export const plans: readonly { readonly title: string; readonly body: readonly TextRun[] }[] = [
  { title: "Vetro for Mac is free.", body: [] },
  {
    title: "Free for one Mac.",
    body: [
      text(
        "Vetro for iPhone and iPad is free for one paired Mac, with full controls. Reach it at home on your Wi-Fi, or away from home over Tailscale.",
      ),
    ],
  },
  {
    title: "Vetro Personal.",
    body: [
      text(
        "$15.99 a year, or $39.99 once. It adds more than one Mac, at home or over Tailscale, Device Groups that you name yourself, and your own Cloudflare Tunnel or a Quick Tunnel. Prices are in US dollars.",
      ),
    ],
  },
  {
    title: "Build it yourself.",
    body: [
      text("The source is MIT. The steps are in the "),
      link("repository", site.selfBuildUrl),
      text("."),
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
        "The Mac app checks an Ed25519-signed Sparkle feed. Tagged releases are notarised and carry build provenance. You can install with the disk image or with Homebrew.",
      ),
    ],
  },
  { heading: "Reporting a problem", runs: reportingRuns },
];

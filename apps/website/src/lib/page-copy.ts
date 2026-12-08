import { link, text, type Availability, type TextRun } from "@/lib/rich-text";
import { site } from "@/lib/site";

export const heroEyebrow = "macOS 26 · iOS 26 · Open source (MIT)";

export const heroLead: readonly TextRun[] = [
  text(
    "A fast trackpad, Mac keyboard and screen for the Mac at your desk. Free on home Wi-Fi and built-in Tailscale, with no router ports, no Tailscale app and no Vetro account.",
  ),
];

export const heroBeta =
  "Public beta: Vetro for Mac is ready today. The iPhone and iPad app isn't on the App Store yet, or you can build it from source.";

export const heroFinePrint = `Free Mac app · v${site.version} · macOS 26 or later (Apple silicon & Intel)`;

export const heroProofPoints = [
  "Free for 1 Mac (Wi-Fi + Tailscale)",
  "Noise end-to-end encrypted",
  "Open source (MIT)",
  "No Vetro account",
] as const;

export type ProblemCard = {
  readonly id: string;
  readonly pain: string;
  readonly solution: string;
  readonly body: readonly TextRun[];
  readonly icon: "route" | "shield" | "hand" | "monitor";
};

export const problemsHeading = "Why remote Mac apps feel broken.";

export const problemsLead = "Four daily frustrations, fixed in Vetro 1.0.";

export const problems: readonly ProblemCard[] = [
  {
    id: "routes",
    pain: "Leaving home means opening router ports or running another VPN app.",
    solution: "Direct on Wi-Fi. Built-in Tailscale away.",
    icon: "route",
    body: [
      text(
        "Sign in to Tailscale inside Vetro on your Mac and iPhone or iPad and scan a QR code—no Tailscale app needed. Vetro Personal adds your own Cloudflare Tunnel or Quick Tunnel with automatic failover.",
      ),
    ],
  },
  {
    id: "privacy",
    pain: "Hosted relays and closed binaries ask you to take privacy on faith.",
    solution: "Encrypted on your Mac. Open source.",
    icon: "shield",
    body: [
      text(
        "Every frame and keystroke is encrypted on your Mac before it leaves, even through a tunnel. MIT source, Face ID app lock, no Vetro account, and no Lock Screen bypass.",
      ),
    ],
  },
  {
    id: "controls",
    pain: "Controlling macOS from a phone feels laggy and cramped.",
    solution: "Native speed with real Mac gestures and keys.",
    icon: "hand",
    body: [
      text(
        "Local Predicted Cursor, three- and four-finger Mac swipes, momentum scroll, 1×–8× zoom, a full Mac keyboard with media keys, plus physical keyboard and mouse support.",
      ),
    ],
  },
  {
    id: "displays",
    pain: "Headless Mac minis and quick checks shouldn't wait for your desk.",
    solution: "Retina virtual screens and built-in Mac care.",
    icon: "monitor",
    body: [
      text(
        "Vetro Display opens a sharp screen with no monitor attached, Focus Window isolates one app, plus dictation, audio, clipboard, file drop, CPU and disk checks, sleep and lock.",
      ),
    ],
  },
];

export type ShowcaseSlide = {
  readonly id: string;
  readonly eyebrow: string;
  readonly title: string;
  readonly body: string;
  readonly lightSrc: string;
  readonly darkSrc: string;
  readonly width: number;
  readonly height: number;
  readonly alt: string;
};

export const showcaseHeading = "See Vetro up close.";

export const showcaseSubheading = "Native iOS 26 screens built for speed and one-handed control.";

export const showcaseSlides: readonly ShowcaseSlide[] = [
  {
    id: "trackpad",
    eyebrow: "Trackpad & gestures",
    title: "A Mac trackpad under your thumb.",
    body: "Local Predicted Cursor, momentum scroll, direct touch, and three- or four-finger macOS swipes.",
    lightSrc: "/screens/client-workspace-trackpad-light.webp",
    darkSrc: "/screens/client-workspace-trackpad-dark.webp",
    width: 750,
    height: 1631,
    alt: "Vetro on iPhone showing a Mac desktop above the on-screen trackpad with a touch indicator",
  },
  {
    id: "keyboard",
    eyebrow: "Mac keyboard",
    title: "Every Mac modifier, one tap away.",
    body: "Command, Option, Control, Escape, Spotlight and arrows—plus physical keyboard and mouse support.",
    lightSrc: "/screens/client-workspace-keyboard-light.webp",
    darkSrc: "/screens/client-workspace-keyboard-dark.webp",
    width: 750,
    height: 1631,
    alt: "Vetro on iPhone showing a Mac terminal and checklist above the full Mac keyboard",
  },
  {
    id: "media-keys",
    eyebrow: "Media & brightness",
    title: "Playback, volume and brightness keys.",
    body: "Tap fn on the Mac keyboard for brightness, play, pause, skip, mute and volume from anywhere.",
    lightSrc: "/screens/client-workspace-media-keys-light.webp",
    darkSrc: "/screens/client-workspace-media-keys-dark.webp",
    width: 750,
    height: 1631,
    alt: "Vetro on iPhone showing a Mac editing timeline above the brightness and media keys row",
  },
  {
    id: "routes",
    eyebrow: "Connection Check",
    title: "Three encrypted routes. Checked live.",
    body: "See reachability and latency for Wi-Fi, Tailscale and Cloudflare Tunnel, then choose a route. Automatic failover tries routes in priority order.",
    lightSrc: "/screens/client-connection-check-light.webp",
    darkSrc: "/screens/client-connection-check-dark.webp",
    width: 750,
    height: 1631,
    alt: "Vetro Connection Check screen showing Local Network at 8 ms, Tailscale at 24 ms, and Cloudflare Tunnel",
  },
  {
    id: "tailscale",
    eyebrow: "Built-in Tailscale",
    title: "Away from home, with no VPN app.",
    body: "Sign in to the same Tailscale account inside Vetro on your Mac and iPhone or iPad to reach one Mac anywhere at no cost.",
    lightSrc: "/screens/client-tailscale-page-light.webp",
    darkSrc: "/screens/client-tailscale-page-dark.webp",
    width: 750,
    height: 1631,
    alt: "Vetro Tailscale settings screen showing signed-in tailnet status and paired Macs",
  },
  {
    id: "display-focus",
    eyebrow: "Displays & Focus Window",
    title: "Headless display or one focused window.",
    body: "Create a Retina Vetro Display for a monitor-free Mac mini, switch monitors, or follow one window.",
    lightSrc: "/screens/client-display-focus-light.webp",
    darkSrc: "/screens/client-display-focus-dark.webp",
    width: 750,
    height: 1631,
    alt: "Vetro Display and Focus screen showing Vetro Display toggle, physical displays, and Focus Window list",
  },
  {
    id: "privacy-lock",
    eyebrow: "Privacy Lock",
    title: "Hidden behind Face ID.",
    body: "Lock Vetro on your phone so desktop previews clear immediately until Face ID unlocks the app.",
    lightSrc: "/screens/client-privacy-lock-light.webp",
    darkSrc: "/screens/client-privacy-lock-dark.webp",
    width: 750,
    height: 1631,
    alt: "Vetro Locked screen hiding the desktop preview behind Face ID",
  },
];

export const workspaceScreenNote = "Illustrative Mac screen composited into iPhone and iPad app captures.";

export const ipadHeading = "Your Mac, on iPad.";

export const ipadSubheading =
  "More room for code, timelines and terminals—with touch, Mac keys, or a physical keyboard and mouse.";

export type MacTab = {
  readonly id: string;
  readonly label: string;
  readonly caption: string;
  readonly lightSrc: string;
  readonly darkSrc: string;
  readonly width: number;
  readonly height: number;
  readonly alt: string;
};

export const macAppHeading = "A native Mac app you can inspect.";

export const macAppSubheading = "Quiet in your menu bar, ordinary macOS permissions, instant device revoke.";

export const macAppTabs: readonly MacTab[] = [
  {
    id: "remote-access",
    label: "Remote Access",
    caption: "Start hosting, generate a two-minute QR code, check Direct vs Relay status, and configure Cloudflare Tunnels.",
    lightSrc: "/screens/host-remote-access-light.webp",
    darkSrc: "/screens/host-remote-access-dark.webp",
    width: 1280,
    height: 1586,
    alt: "Vetro for Mac Remote Access settings showing Studio Mac hosting over Tailscale with paired devices",
  },
  {
    id: "devices",
    label: "Paired Devices",
    caption: "See every paired iPhone and iPad and revoke access in one click. Revoked devices must pair again.",
    lightSrc: "/screens/host-devices-light.webp",
    darkSrc: "/screens/host-devices-dark.webp",
    width: 1200,
    height: 764,
    alt: "Vetro for Mac Paired Devices settings listing paired iPhones and iPads with Revoke buttons",
  },
  {
    id: "permissions",
    label: "Permissions",
    caption: "Screen Recording and Accessibility, plus Local Network access for LAN pairing. Leave Accessibility off and Vetro stays view-only.",
    lightSrc: "/screens/host-permissions-light.webp",
    darkSrc: "/screens/host-permissions-dark.webp",
    width: 1200,
    height: 764,
    alt: "Vetro for Mac Permissions settings showing Screen Recording and Accessibility status",
  },
];

export const stepsHeading = "Connect to your Mac.";

export const stepsAccentHeading = "Three steps. Once.";

export const stepsIntro = "No router changes, no account signup, no separate VPN app.";

export type Step = {
  readonly accent: "blue" | "amber" | "teal";
  readonly title: string;
  readonly emphasis: string;
  readonly paragraphs: readonly (readonly TextRun[])[];
  readonly guideLabel: string;
  readonly guideHref: string;
};

export const steps: readonly Step[] = [
  {
    accent: "blue",
    title: "Install Vetro for Mac and ",
    emphasis: "start hosting",
    paragraphs: [
      [
        text("Download the free Mac app, allow Screen Recording, Accessibility and Local Network access, and click Start Hosting. "),
        link("Download for Mac", site.dmgUrl),
        text("."),
      ],
    ],
    guideLabel: "Mac install guide",
    guideHref: "/guides/install-vetro-on-mac",
  },
  {
    accent: "amber",
    title: "Scan one code to ",
    emphasis: "pair on Wi-Fi",
    paragraphs: [
      [
        text(
          "Scan the two-minute QR code on your Mac (or enter manual details and confirm 6 digits) for direct encrypted control on your Wi-Fi.",
        ),
      ],
    ],
    guideLabel: "Pairing guide",
    guideHref: "/guides/pair-iphone-and-mac",
  },
  {
    accent: "teal",
    title: "Sign in to Tailscale and ",
    emphasis: "take it anywhere",
    paragraphs: [
      [
        text(
          "Optional. Sign in to the same Tailscale account inside Vetro on your Mac and your iPhone or iPad—no Tailscale app needed, free for one Mac. Vetro Personal adds more Macs and Cloudflare Tunnels.",
        ),
      ],
    ],
    guideLabel: "Do I need Tailscale?",
    guideHref: "/guides/do-i-need-tailscale",
  },
];

export type SpecRow = {
  readonly label: string;
  readonly value: string;
  readonly availability?: Availability;
};

export const specsLater = "Wake a sleeping Mac on the same network from your iPhone or iPad.";

export const specsHeading = "Version 1.0 specifications";

export const specsRows: readonly SpecRow[] = [
  {
    label: "Devices",
    value: "macOS 26+ (Apple silicon & Intel). iPhone or iPad on iOS / iPadOS 26+. Foldable poses on iOS 27.1+.",
  },
  {
    label: "Routes",
    value:
      "Home Wi-Fi with no router port, built-in Tailscale with no Tailscale app (free for 1 Mac), plus your own Cloudflare Tunnel or Quick Tunnel with Vetro Personal.",
  },
  {
    label: "Encryption",
    value: "End-to-end encrypted on your Mac with Noise on Apple CryptoKit across every route, including inside tunnels.",
  },
  {
    label: "Controls",
    value:
      "Local Predicted Cursor, trackpad with 3- and 4-finger Mac swipes, direct touch, 1×–8× zoom, Mac keyboard with media keys, hide-deck full screen, and physical keyboard or mouse.",
  },
  {
    label: "Displays",
    value: "Vetro Display virtual Retina screen for headless Macs, multi-monitor switching, Focus Window, and view-only mode.",
  },
  {
    label: "Audio & files",
    value: "On-device voice dictation, live Mac audio, two-way clipboard, and file drops up to 100 MB to Downloads.",
  },
  {
    label: "Mac care & power",
    value:
      "Live CPU, memory and free disk view, preview-first cache cleanup and app uninstall, keep awake while connected, sleep and lock.",
  },
  {
    label: "Privacy & source",
    value: "MIT open source. No Vetro account, no telemetry, Face ID app lock, instant revoke, and no Lock Screen or FileVault bypass.",
  },
  {
    label: "Price",
    value: "Free for 1 Mac at home or over Tailscale. Vetro Personal is $15.99 a year or $39.99 once (USD). Vetro for Mac is free.",
  },
  {
    label: "Planned later",
    availability: "later",
    value: specsLater,
  },
];

export const trademarkCredit =
  "Apple, iPhone, iPad, iPadOS, Mac, Mac mini, macOS, Face ID, FileVault, Bonjour and CryptoKit are trademarks of Apple Inc., registered in the U.S. and other countries and regions. App Store is a service mark of Apple Inc. Cloudflare, Cloudflare Tunnel and Cloudflare Access are trademarks of Cloudflare, Inc. Tailscale is a trademark of Tailscale Inc. WireGuard is a registered trademark of Jason A. Donenfeld. Vetro is not made or endorsed by these companies or people.";

export const downloadHeading = "Get Vetro.";

export const downloadSubheading = "Free on Mac today. Open source all the way down.";

export const downloadBody = `Vetro for Mac ${site.version} (public beta) for macOS 26 or later. Pair your iPhone or iPad on Wi-Fi or built-in Tailscale.`;

export const guidesHeading = "Popular guides";

export const guidesLead = "Short setup walkthroughs and technical explainers.";

export const featuredGuideSlugs = [
  "install-vetro-on-mac",
  "do-i-need-tailscale",
  "control-mac-mini-without-a-monitor",
  "how-vetro-encryption-works",
] as const;

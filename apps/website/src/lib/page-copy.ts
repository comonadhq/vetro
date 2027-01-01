import { fact, whilePhoneBeta } from "@/lib/release-copy";
import { link, text, type Availability, type TextRun } from "@/lib/rich-text";
import { site } from "@/lib/site";

export const heroEyebrow = "Open-source Mac remote for iPhone and iPad";

export const heroLead: readonly TextRun[] = [
  text(
    "See the shell command your coding agent wants to run, then approve or deny it. Back at your Mac, say the next step and click to confirm. $24.99 a year with 3 free days, or $49.99 once.",
  ),
];

export const heroBeta = whilePhoneBeta(
  `The iPhone and iPad app will be listed as ${site.appStoreName}. It isn't on the App Store yet.`,
  `The iPhone and iPad app is on the App Store as ${site.appStoreName}.`,
);

export const heroFinePrint = `Vetro for Mac ${fact.macRelease} is free and needs ${fact.macNeeds}. You can use voice control without a phone.`;

export const heroProofPoints = [
  "End-to-end encrypted",
  "No Vetro servers in between",
  "No Vetro account",
  "MIT licence",
] as const;

export type CopyBlock = {
  readonly title: string;
  readonly body: readonly TextRun[];
};

export const codeHeading = "Code you can read and check";

export const codeLead: readonly TextRun[] = [
  text(
    "Vetro is MIT-licensed. The Mac app, the iPhone and iPad app, and the protocol between them are in one public repository on ",
  ),
  link("GitHub", site.githubUrl),
  text("."),
];

export const codePoints: readonly CopyBlock[] = [
  {
    title: "Read how it works.",
    body: [
      text(
        "Sessions use the Noise protocol on Apple CryptoKit, and the repository holds the official test vectors and parser fuzzing.",
      ),
    ],
  },
  {
    title: "Follow each change.",
    body: [
      text("Each change has a public pull request that says what changed and how it was tested. The page "),
      link("What's new", "/changelog"),
      text(" gives the short version."),
    ],
  },
  {
    title: "Report a problem in private.",
    body: [
      text("Use the "),
      link("security address", `mailto:${site.securityEmail}`),
      text(" in the footer or a "),
      link("GitHub Security Advisory", site.advisoriesUrl),
      text(". We acknowledge reports within 48 hours."),
    ],
  },
  {
    title: "Updates you can verify.",
    body: [
      text("Mac releases are notarised, downloaded update archives are cryptographically verified, and Vetro for Mac fetches its "),
      link("update feed over HTTPS", site.appcastUrl),
      text("."),
    ],
  },
];

export const routesHeading = "Reach your Mac the way you prefer";

export const routesLead =
  "Vetro offers three routes. Every one carries the same end-to-end encrypted session.";

export const routeCards: readonly CopyBlock[] = [
  {
    title: "On your Wi-Fi.",
    body: [
      text(
        "Your phone finds the Mac on the same network and connects directly. You don't change anything on your router.",
      ),
    ],
  },
  {
    title: "Tailscale, built into Vetro.",
    body: [
      text(
        "Away from home, sign in to Tailscale inside Vetro for Mac, under Settings, then Remote Access, and finish in your browser. Pair your iPhone or iPad, then sign in to the same Tailscale account there. You don't need the Tailscale app.",
      ),
    ],
  },
  {
    title: "Your own Cloudflare Tunnel.",
    body: [
      text(
        "Use a Cloudflare Tunnel from your own account, or switch on a Quick Tunnel and approve it on the Mac.",
      ),
    ],
  },
];

export const routesClosing =
  "Vetro checks each route to your Mac and lets you connect on the one you choose. Tailscale and Cloudflare carry the encrypted traffic, but they can't read it.";

export const abilitiesHeading = "What your phone can do";

export const abilityBlocks: readonly CopyBlock[] = [
  {
    title: "Point and type.",
    body: [
      text(
        "A trackpad with three- and four-finger Mac swipes, momentum scroll and zoom from 1× to 8×. A Mac keyboard with media keys that you can arrange yourself. A physical keyboard or mouse also works. Hide the keyboard or trackpad for a full-screen view and direct touch.",
      ),
    ],
  },
  {
    title: "See the right screen.",
    body: [
      text(
        "Switch between monitors, fill the screen with one window or show two together, or turn on view-only to watch without sending input. If the Mac has no monitor, Vetro Display gives it a Retina virtual screen sized to your phone.",
      ),
    ],
  },
  {
    title: "Sound, text and files.",
    body: [
      text(
        "Dictate on your phone, and your speech stays on the device. Hear Mac audio while Vetro is in the foreground. Copy text and images in both directions. Photos, videos and files of up to 2 GB each go to the Mac's Downloads folder.",
      ),
    ],
  },
  {
    title: "Look after the Mac.",
    body: [
      text(
        "Mac Resources shows CPU, memory and free disk space. Clean-up shows a preview before it clears caches or moves an app to Trash. During a session Vetro keeps the Mac awake, and you can sleep or lock it.",
      ),
    ],
  },
  {
    title: "Lock Vetro itself.",
    body: [
      text(
        "Turn on App Lock, and Vetro asks for Face ID before it shows your Mac. App Lock locks only Vetro. It doesn't unlock your Mac.",
      ),
    ],
  },
];

export const workspaceScreenNote = "The workspace screenshots show an example Mac desktop.";

export const whereHeading = "Where people use it";

export const whereItems: readonly CopyBlock[] = [
  {
    title: "From the sofa, with an iPad.",
    body: [
      text(
        "An iPad gives you a bigger view, and touch, Mac keys, or a physical keyboard and mouse all work.",
      ),
    ],
  },
  {
    title: "With a Mac mini that has no monitor.",
    body: [
      text(
        "Vetro Display creates a Retina virtual screen sized to your iPhone or iPad. The Mac needs to be awake and signed in, and Vetro can't get past FileVault. A paired iPhone can unlock the Lock Screen only if you turn that on at the Mac.",
      ),
    ],
  },
  {
    title: "Away from home.",
    body: [
      text(
        "Sign in to Tailscale in Vetro, or use your own Cloudflare Tunnel. One plan covers all your Macs.",
      ),
    ],
  },
];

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

export const macAppHeading = "You set the rules on the Mac.";

export const macAppSubheading =
  "Choose who can connect, what they can control, and what may ask for approval. It all lives in your menu bar.";

export const macSharingNote = "A visible indicator shows while a session is active.";

export const macAppTabs: readonly MacTab[] = [
  {
    id: "approvals",
    label: "Approvals",
    caption:
      "Review one exact command or Ask step on your phone while connected, send a Test Request, or set up Claude Code approvals.",
    lightSrc: "/screens/host-approvals-light.webp",
    darkSrc: "/screens/host-approvals-dark.webp",
    width: 1200,
    height: 764,
    alt: "Vetro for Mac Approvals settings showing Approve With Face ID or Touch ID, Test Request, Unlock With iPhone, and Commands of Claude Code",
  },
  {
    id: "remote-access",
    label: "Remote Access",
    caption:
      "Turn sharing or View-Only on or off, sign in to Tailscale inside Vetro for Mac, or attach your own Cloudflare Tunnel.",
    lightSrc: "/screens/host-remote-access-signed-out-light.webp",
    darkSrc: "/screens/host-remote-access-signed-out-dark.webp",
    width: 1200,
    height: 764,
    alt: "Vetro for Mac Remote Access settings showing Sharing, View-Only, the Tailscale sign-in, and Cloudflare Tunnel",
  },
  {
    id: "devices",
    label: "Devices",
    caption: "See each paired iPhone and iPad, and take its access away at any time. Its session ends at once.",
    lightSrc: "/screens/host-devices-light.webp",
    darkSrc: "/screens/host-devices-dark.webp",
    width: 1200,
    height: 764,
    alt: "Vetro for Mac Devices settings listing paired iPhones and iPads with Remove buttons",
  },
  {
    id: "permissions",
    label: "Permissions",
    caption:
      "See what macOS allows: Screen Recording and Accessibility, and the optional App Management and Full Disk Access.",
    lightSrc: "/screens/host-permissions-light.webp",
    darkSrc: "/screens/host-permissions-dark.webp",
    width: 1200,
    height: 764,
    alt: "Vetro for Mac Permissions settings showing Screen & System Audio Recording, Accessibility, Local Network, Microphone, App Management, and Full Disk Access",
  },
];

export const stepsHeading = "Getting started";

export type Step = {
  readonly id: string;
  readonly runs: readonly TextRun[];
  readonly screen?: "permissions" | "pairing" | "remoteSignIn";
};

export const steps: readonly Step[] = [
  {
    id: "download",
    runs: [link("Download", site.downloadPath), text(" Vetro for Mac and open it.")],
  },
  {
    id: "host",
    runs: [
      text(
        "Follow the setup. It explains Screen Recording, Accessibility and Local Network, one step at a time.",
      ),
    ],
    screen: "permissions",
  },
  {
    id: "pair",
    runs: [
      text(
        "On your iPhone or iPad, scan the QR code that the Mac shows. The code lasts two minutes. Or type in the details and confirm the 6-digit code on both devices.",
      ),
    ],
    screen: "pairing",
  },
  {
    id: "away",
    runs: [
      text(
        "To use the Mac away from home, add a route. Sign in to Tailscale in Vetro, or set up your own Cloudflare Tunnel. See the guides below.",
      ),
    ],
    screen: "remoteSignIn",
  },
];

export const stepLinks = [
  { href: "/guides/install-vetro-on-mac", label: "Mac install guide" },
  { href: "/guides/pair-iphone-and-mac", label: "Pairing guide" },
  { href: "/guides/use-mac-when-away", label: "Reach your Mac when you're not at home" },
] as const;

export type SpecRow = {
  readonly label: string;
  readonly value: string;
  readonly availability?: Availability;
};

export const specsHeading = "At a glance";

export const specsRows: readonly SpecRow[] = [
  {
    label: "Works with",
    value:
      `${fact.macNeeds}. iPhone or iPad with ${fact.phoneNeeds}. Foldable layouts on iOS 27.1 or later.`,
  },
  {
    label: "Routes",
    value:
      "Your Wi-Fi, Tailscale built in, and your own Cloudflare Tunnel or Quick Tunnel.",
  },
  {
    label: "Encryption",
    value: "End-to-end, with the Noise protocol, on every route.",
  },
  {
    label: "Source",
    value: "MIT licence, on GitHub.",
  },
  {
    label: "Account",
    value: "None for Vetro.",
  },
  {
    label: "Price",
    value:
      "Mac app free. One plan for all your Macs in the iPhone and iPad app. $24.99 a year with 3 free days, or $49.99 once, in US dollars.",
  },
  {
    label: "Release",
    value: `Vetro for Mac ${fact.macRelease}.`,
  },
];

export const websiteAnalyticsNote =
  "This site counts page views, outbound link clicks and file downloads with Plausible Analytics. Plausible uses no cookies and does not store information on your device. To count visits it processes your IP address and browser user agent to create a daily identifier, then discards the raw values. Plausible acts as our processor.";

export const usdPriceNote =
  "Prices shown in US dollars; the App Store shows the price in your local currency. It includes any applicable taxes, except in the United States and Canada, where any tax is added to the price.";

export const planDisclosure: readonly TextRun[] = [
  text(
    "Vetro plan. Yearly subscription (US App Store price): $24.99 a year after 3 free days for eligible users. Your free days end 3 days after you start the trial. Unless you cancel at least 24 hours before then, Apple charges the yearly price, and the subscription renews automatically every year until you cancel. One-time purchase (US App Store price): $49.99, paid once, never renews, no trial. It does not cancel a yearly subscription that you already have. Cancel the subscription any time in your Apple Account under Subscriptions, or with Cancel Subscription in Vetro. ",
  ),
  link("See how to cancel", "/terms#cancel"),
  text(". Refunds are handled by Apple at "),
  link("reportaproblem.apple.com", "https://reportaproblem.apple.com"),
  text(" and do not affect your statutory rights."),
];

export const trademarkCredit =
  "Apple, iPhone, iPhone Duo, iPad, iPadOS, Mac, Mac mini, macOS, Face ID, Touch ID, FileVault, Bonjour, CryptoKit, Mission Control, Retina, Safari and Siri are trademarks of Apple Inc., registered in the U.S. and other countries and regions. App Store is a service mark of Apple Inc. Cloudflare, Cloudflare Tunnel and Cloudflare Access are trademarks of Cloudflare, Inc. Tailscale is a trademark of Tailscale Inc. WireGuard is a registered trademark of Jason A. Donenfeld. Vetro is not made or endorsed by these companies or people.";

export const downloadHeading = "Be ready when your Mac asks.";

export const downloadSubheading = "Vetro for Mac is free to download now.";

export const downloadBody =
  `${whilePhoneBeta("The iPhone and iPad app isn't on the App Store yet. It will cost", "The iPhone and iPad app is on the App Store. It costs")} $24.99 a year with 3 free days, or $49.99 once. One plan covers all your Macs.`;

export const downloadMacNeeds = `Version ${fact.macRelease}. It needs ${fact.macNeeds}.`;

export const downloadPhoneNeeds = `It needs ${fact.phoneNeeds}. ${whilePhoneBeta("Listed at launch", "On the App Store")} as ${site.appStoreName}.`;

export const guidesLead = "Set up Vetro, choose a route to your Mac, and fix a connection.";

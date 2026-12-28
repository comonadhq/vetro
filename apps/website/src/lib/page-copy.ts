import { fact, since27 } from "@/lib/release-copy";
import { link, text, type Availability, type TextRun } from "@/lib/rich-text";
import { site } from "@/lib/site";

export const heroEyebrow = `Open source (MIT) · ${fact.systems}`;

export const heroLead: readonly TextRun[] = [
  text(
    "See your Mac on your iPhone or iPad. Point, type and dictate. Try everything for 3 days with the yearly plan, $24.99 a year. Or pay $49.99 once.",
  ),
];

export const heroBeta = `The iPhone and iPad app will be listed as ${site.appStoreName}. It isn't on the App Store yet.`;

export const heroFinePrint = `Vetro for Mac ${fact.macRelease} is free. It needs ${fact.macNeeds}.`;

export const heroProofPoints = [
  "MIT licence",
  "End-to-end encrypted",
  "Yearly plan: 3 free days",
  "No Vetro account",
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
      text("Mac releases are notarised, and the Mac app checks a "),
      link("signed update feed", site.appcastUrl),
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
  "Connection Check lists the routes you can reach and lets you connect on one. Tailscale and Cloudflare carry the encrypted traffic, but they can't read it.";

export type RouteScreen = {
  readonly id: string;
  readonly lightSrc: string;
  readonly darkSrc: string;
  readonly width: number;
  readonly height: number;
  readonly alt: string;
  readonly caption: string;
};

export const routeScreens: readonly RouteScreen[] = [
  {
    id: "connection-check",
    lightSrc: "/screens/client-connection-check-light.webp",
    darkSrc: "/screens/client-connection-check-dark.webp",
    width: 750,
    height: 1631,
    alt: "Vetro Connection Check screen listing Local Network, Tailscale and Cloudflare Tunnel",
    caption: "Connection Check lists the routes you can reach and lets you connect on one.",
  },
  {
    id: "tailscale",
    lightSrc: "/screens/client-tailscale-page-light.webp",
    darkSrc: "/screens/client-tailscale-page-dark.webp",
    width: 750,
    height: 1631,
    alt: "Vetro Tailscale settings showing a signed-in account and paired Macs",
    caption: "Sign in to the same Tailscale account on your iPhone or iPad. You don't need the Tailscale app.",
  },
];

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
        "Dictate on your phone, and the transcription stays on the device. Hear Mac audio while Vetro is in the foreground. Copy text and images in both directions. Photos, videos and files of up to 2 GB each go to the Mac's Downloads folder.",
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
        "App Lock hides the Mac preview behind Face ID until you unlock the app. It locks Vetro. It doesn't unlock your Mac.",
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

export const showcaseSlides: readonly ShowcaseSlide[] = [
  {
    id: "trackpad",
    eyebrow: "Trackpad",
    title: "Point and type.",
    body: "Three- and four-finger Mac swipes, momentum scroll and zoom from 1× to 8×.",
    lightSrc: "/screens/client-workspace-trackpad-light.webp",
    darkSrc: "/screens/client-workspace-trackpad-dark.webp",
    width: 750,
    height: 1631,
    alt: "Vetro on iPhone showing a Mac desktop above the dot-matrix trackpad",
  },
  {
    id: "keyboard",
    eyebrow: "Keyboard",
    title: "A Mac keyboard.",
    body: "A Mac keyboard with media keys that you can arrange yourself. A physical keyboard or mouse also works.",
    lightSrc: "/screens/client-workspace-keyboard-light.webp",
    darkSrc: "/screens/client-workspace-keyboard-dark.webp",
    width: 750,
    height: 1631,
    alt: "Vetro on iPhone showing a Mac terminal above the full Mac keyboard",
  },
  {
    id: "media-keys",
    eyebrow: "Full screen",
    title: "Hide the keyboard or trackpad.",
    body: "The Mac screen fills the phone for direct touch. A button brings the keyboard or trackpad back.",
    lightSrc: "/screens/client-workspace-media-keys-light.webp",
    darkSrc: "/screens/client-workspace-media-keys-dark.webp",
    width: 750,
    height: 1631,
    alt: "Vetro on iPhone showing a Mac editing timeline above the brightness and media keys row",
  },
  {
    id: "display-focus",
    eyebrow: "Screens",
    title: "See the right screen.",
    body: "Switch monitors, fill the screen with one window or show two together, or watch in view-only. Vetro Display gives a monitor-free Mac a Retina virtual screen.",
    lightSrc: "/screens/client-display-focus-light.webp",
    darkSrc: "/screens/client-display-focus-dark.webp",
    width: 750,
    height: 1631,
    alt: "Windows sheet with pictures of One and Two, the list of all windows and the displays",
  },
  {
    id: "files",
    eyebrow: "Files",
    title: "Sound, text and files.",
    body: "Vetro dictation stays on the phone. Mac audio plays while Vetro is in the foreground. Photos and files of up to 2 GB each land in Downloads.",
    lightSrc: "/screens/client-workspace-file-drop-light.webp",
    darkSrc: "/screens/client-workspace-file-drop-dark.webp",
    width: 750,
    height: 1631,
    alt: "Vetro workspace confirming that a file was saved to Downloads on the Mac",
  },
  {
    id: "resources",
    eyebrow: "Mac care",
    title: "Look after the Mac.",
    body: "Mac Resources shows CPU, memory and free disk space. During a session Vetro keeps the Mac awake, and you can sleep or lock it.",
    lightSrc: "/screens/client-mac-resources-light.webp",
    darkSrc: "/screens/client-mac-resources-dark.webp",
    width: 750,
    height: 1631,
    alt: "Mac Resources showing CPU, memory, free disk space, uptime and battery",
  },
  {
    id: "privacy-lock",
    eyebrow: "App Lock",
    title: "Lock Vetro itself.",
    body: "App Lock hides the Mac preview behind Face ID. It locks Vetro. It doesn't unlock your Mac.",
    lightSrc: "/screens/client-privacy-lock-light.webp",
    darkSrc: "/screens/client-privacy-lock-dark.webp",
    width: 750,
    height: 1631,
    alt: "Vetro Locked screen hiding the desktop preview behind Face ID",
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

export const macAppHeading = "What runs on the Mac";

export const macAppSubheading =
  "Vetro for Mac sits in your menu bar and asks for ordinary macOS permissions.";

export const macSharingNote = "A visible indicator shows while a session is active.";

export const macAppTabs: readonly MacTab[] = [
  {
    id: "remote-access",
    label: "Remote Access",
    caption: "Let your phone connect, make a QR code that lasts two minutes, and set up a Cloudflare Tunnel.",
    lightSrc: "/screens/host-remote-access-light.webp",
    darkSrc: "/screens/host-remote-access-dark.webp",
    width: 1280,
    height: 1586,
    alt: "Vetro for Mac Remote Access settings showing Studio Mac hosting over Tailscale with paired devices",
  },
  {
    id: "devices",
    label: "Paired Devices",
    caption: "See each paired iPhone and iPad, and revoke one in a click. A revoked device has to pair again.",
    lightSrc: "/screens/host-devices-light.webp",
    darkSrc: "/screens/host-devices-dark.webp",
    width: 1200,
    height: 764,
    alt: "Vetro for Mac Paired Devices settings listing paired iPhones and iPads with Revoke buttons",
  },
  {
    id: "permissions",
    label: "Permissions",
    caption:
      "Check Screen Recording and Accessibility. App Management is used when you remove Mac apps remotely.",
    lightSrc: "/screens/host-permissions-light.webp",
    darkSrc: "/screens/host-permissions-dark.webp",
    width: 1200,
    height: 764,
    alt: "Vetro for Mac Permissions settings showing Screen Recording, Accessibility and App Management",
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
        since27(
          "Confirm the short setup, then allow Screen Recording, Accessibility and Local Network access.",
          "Allow Screen Recording, Accessibility and Local Network access, then click Start Hosting.",
        ),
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
  "This site counts page views, outbound link clicks, and file downloads with Plausible. Plausible uses no cookies and stores no personal data. It derives a daily visitor identifier from the IP address and user agent and discards the raw values.";

export const trademarkCredit =
  "Apple, iPhone, iPad, iPadOS, Mac, Mac mini, macOS, Face ID, Touch ID, FileVault, Bonjour, CryptoKit, Mission Control, Retina, Safari and Siri are trademarks of Apple Inc., registered in the U.S. and other countries and regions. App Store is a service mark of Apple Inc. Cloudflare, Cloudflare Tunnel and Cloudflare Access are trademarks of Cloudflare, Inc. Tailscale is a trademark of Tailscale Inc. WireGuard is a registered trademark of Jason A. Donenfeld. Vetro is not made or endorsed by these companies or people.";

export const downloadHeading = "Download Vetro";

export const downloadSubheading = "Vetro for Mac is free to download now.";

export const downloadBody = `Version ${fact.macRelease}. The iPhone and iPad app isn't on the App Store yet. It will cost $24.99 a year with 3 free days, or $49.99 once.`;

export const downloadMacNeeds = `It needs ${fact.macNeeds}.`;

export const downloadPhoneNeeds = `It needs ${fact.phoneNeeds}. It will be listed as ${site.appStoreName}, and it isn't on the App Store yet.`;

export const guidesLead = "Set up Vetro, choose a route to your Mac, and fix a connection.";

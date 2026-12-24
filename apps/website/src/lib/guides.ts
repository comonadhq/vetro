import { code, link, text } from "@/lib/rich-text";
import { site } from "@/lib/site";
import { encryptionRuns, reportingRuns, routeRuns } from "@/lib/technical-copy";

import { guideScreens } from "@/lib/guide-screens";
import { illustratedStep, type Guide } from "@/lib/guide-types";
import { workspaceGuides } from "@/lib/workspace-guides";

export type { Guide, GuideBlock } from "@/lib/guide-types";

export const guides: readonly Guide[] = [
  {
    slug: "control-mac-from-iphone",
    title: "Use your iPhone to control your Mac",
    documentTitle: "Use your iPhone to control your Mac | Vetro for Mac",
    description:
      "Install Vetro for Mac, allow Screen Recording and Accessibility, then click Start Hosting and pair your iPhone. Free on your home Wi-Fi.",
    updated: "2026-12-10",
    blocks: [
      {
        kind: "answer",
        runs: [
          text(
            "Install Vetro for Mac, allow Screen Recording and Accessibility, then click Start Hosting. Pair your iPhone by scanning a QR code. You see your Mac's screen and control it with an on-screen trackpad and keyboard. It works on your home Wi-Fi for free. This is a public beta, and the iPhone and iPad app isn't on the App Store yet.",
          ),
        ],
      },
      {
        kind: "steps",
        items: [
          illustratedStep(
            guideScreens.permissions,
            "Install Vetro for Mac and allow Screen Recording and Accessibility when macOS asks. With Accessibility off, you can see the screen in view-only mode. Click Start Hosting.",
          ),
          illustratedStep(
            guideScreens.pairing,
            "Click Pair Device on the Mac. In Vetro on your iPhone, tap Scan the Code and point the camera at the code. Your Mac opens right away.",
          ),
          illustratedStep(
            guideScreens.trackpad,
            "Use the input switch to choose the trackpad or Mac keyboard. You can also tap and pinch directly on the Mac picture.",
          ),
        ],
      },
      {
        kind: "prose",
        heading: "What you can do",
        runs: [
          text(
            "You see your Mac's screen and use it from your iPhone. You don't need a foldable. Touch the picture: tap, right-click, scroll, and hold then drag. Pinch to zoom, from 1× to 8×. The on-screen trackpad and Mac keyboard both work in the same session. You can connect a keyboard, or use a mouse. Vetro draws the pointer on your phone, ahead of the picture, so it stays under your finger while the picture catches up. View-only shows the picture and ignores input. If your Mac has more than one display, choose between them. You can follow one window. If your Mac has no screen, Vetro can open a sharp display sized to your phone or iPad.",
          ),
        ],
      },
      {
        kind: "limits",
        runs: [
          text(
            "This is a public beta, and the iPhone and iPad app isn't on the App Store yet. The free tier is one paired Mac, with full controls, at home or over Tailscale. The next time you open Vetro for Mac, click Start Hosting again before a paired phone can connect. If the Mac has restarted, log in at the Mac before you connect. Vetro doesn't do that for you.",
          ),
        ],
      },
      {
        kind: "next",
        links: [
          { href: "/guides/control-mac-from-ipad", label: "Control your Mac from an iPad" },
          { href: "/guides/pair-iphone-and-mac", label: "Pair your iPhone or iPad with your Mac" },
          { href: "/guides/use-iphone-as-mac-trackpad-and-keyboard", label: "Use the trackpad and keyboard" },
        ],
      },
    ],
  },
  {
    slug: "use-mac-without-opening-router-ports",
    title: "Use your Mac remotely without opening a router port",
    documentTitle: "Use your Mac remotely with no router ports | Vetro",
    description:
      "You don't open a router port with Vetro. At home it uses your Wi-Fi. Away from home, Tailscale or a Cloudflare Tunnel makes an outbound connection.",
    updated: "2026-12-10",
    blocks: [
      {
        kind: "answer",
        runs: [
          text(
            "You don't need to open a port on your router to use Vetro. At home, your iPhone or iPad finds your Mac on your Wi-Fi. Away from home, Vetro reaches the Mac through Tailscale. With Vetro Personal, it can also go through a Cloudflare Tunnel that makes an outbound connection. The Mac doesn't wait for connections from the open internet.",
          ),
        ],
      },
      {
        kind: "steps",
        items: [
          illustratedStep(
            guideScreens.hosting,
            "At home, start hosting and pair on Wi-Fi. Vetro connects to the Mac on your local network.",
          ),
          illustratedStep(
            guideScreens.tailscale,
            "Away from home, sign in to the same Tailscale account in Vetro for Mac and Vetro. The free tier includes one Mac over Tailscale.",
          ),
          illustratedStep(
            guideScreens.remote,
            "With Vetro Personal, you can also set up a Cloudflare Tunnel in Remote Access on the Mac. The Mac opens an outbound connection for the tunnel.",
          ),
          illustratedStep(
            guideScreens.connection,
            "If the current route drops, Vetro checks the available routes in order, starting with Local Network, then Tailscale, then a Cloudflare Tunnel. Open Connection Check to see what is reachable.",
          ),
        ],
      },
      {
        kind: "prose",
        runs: [
          text(
            "There's no need to forward a port on your router, including the one macOS Screen Sharing uses.",
          ),
        ],
      },
      {
        kind: "limits",
        runs: [
          text(
            "The free tier is one Mac, at home or over Tailscale. If the Mac has restarted, log in at the Mac before you connect. Vetro doesn't do that for you. The iPhone and iPad app isn't on the App Store yet.",
          ),
        ],
      },
      {
        kind: "next",
        links: [{ href: "/guides/do-i-need-tailscale", label: "Reach your Mac without the Tailscale app" }],
      },
    ],
  },
  {
    slug: "do-i-need-tailscale",
    title: "Reach your Mac without the Tailscale app",
    documentTitle: "Reach your Mac without the Tailscale app | Vetro",
    description:
      "Not at home. Vetro uses your Wi-Fi on your own network. Away from home, sign in to Tailscale in Vetro. Vetro Personal adds a Cloudflare Tunnel.",
    updated: "2026-12-10",
    blocks: [
      {
        kind: "answer",
        runs: [
          text(
            "Not at home. On your own Wi-Fi, Vetro connects directly, with no Tailscale and no change to your router. ",
          ),
          text(
            "To reach your Mac from elsewhere, sign in to Tailscale in Vetro. You don't need the Tailscale app. ",
          ),
          text("With Vetro Personal, you can also use a Cloudflare Tunnel."),
        ],
      },
      {
        kind: "steps",
        items: [
          illustratedStep(
            guideScreens.hosting,
            "For home Wi-Fi, start hosting in Vetro for Mac and pair on the same network.",
          ),
          illustratedStep(
            guideScreens.remoteSignIn,
            "To connect away from home, sign in under Settings → Remote Access on the Mac. On your iPhone or iPad, open the Tailscale sign-in from the prompt on your paired Mac card. Finish with the same account.",
          ),
          illustratedStep(
            guideScreens.tailscale,
            "In Vetro, open Settings → Tailscale. Make sure Remote access is on and look for your Mac under Paired Macs.",
          ),
        ],
      },
      {
        kind: "limits",
        runs: [
          text(
            "The free tier reaches one Mac over Tailscale. More Macs and a Cloudflare Tunnel are part of Vetro Personal. If the Mac has restarted, log in at the Mac before you connect. Vetro doesn't do that for you.",
          ),
        ],
      },
      {
        kind: "next",
        links: [
          {
            href: "/guides/use-mac-without-opening-router-ports",
            label: "Use your Mac remotely without opening a router port",
          },
          { href: "/guides/use-mac-when-away", label: "Reach your Mac when you're not at home" },
        ],
      },
    ],
  },
  {
    slug: "control-mac-from-ipad",
    title: "Control your Mac from an iPad",
    documentTitle: "Control your Mac from an iPad | Vetro for Mac",
    description:
      "Vetro is remote control for your Mac from an iPad. You get a bigger picture, and you can use a keyboard or a mouse, as well as touch.",
    updated: "2026-12-10",
    blocks: [
      {
        kind: "answer",
        runs: [
          text(
            "Yes. Vetro works on iPad as well as iPhone. You see your Mac's screen and control it with touch, an on-screen trackpad and keyboard, or a physical keyboard or mouse. It needs iPadOS 26 or later, and Vetro for Mac on macOS 26 or later, on Apple silicon or Intel.",
          ),
        ],
      },
      {
        kind: "steps",
        items: [
          illustratedStep(
            guideScreens.hosting,
            "Install Vetro for Mac, allow Screen Recording and Accessibility, and click Start Hosting.",
          ),
          illustratedStep(
            guideScreens.pairing,
            "Open Vetro on your iPad and tap Scan the Code. Point the camera at the code under Pair Device on the Mac. Your Mac opens right away.",
          ),
          illustratedStep(
            guideScreens.ipad,
            "Use the input switch for on-screen controls, or connect a physical keyboard or mouse.",
          ),
        ],
      },
      {
        kind: "limits",
        runs: [
          text(
            "The iPhone and iPad app isn't on the App Store yet. If the Mac has restarted, log in at the Mac before you connect. Vetro doesn't do that for you.",
          ),
        ],
      },
      {
        kind: "next",
        links: [
          { href: "/guides/control-mac-from-iphone", label: "Use your iPhone to control your Mac" },
        ],
      },
    ],
  },
  {
    slug: "control-mac-mini-without-a-monitor",
    title: "Control a Mac mini with no monitor",
    documentTitle: "Control a headless Mac mini from iPhone | Vetro",
    description:
      "If your Mac has no screen, Vetro can open a display sized to your iPhone or iPad. Leave the Mac signed in. If the Mac has restarted, log in at the Mac before you connect. Vetro doesn't do that for you.",
    updated: "2026-12-10",
    blocks: [
      {
        kind: "answer",
        runs: [
          text(
            "Yes. If the Mac has no screen attached, Vetro can open a virtual display sized for your iPhone or iPad. If that isn't available, it stays on a physical display. Allow Screen Recording and Accessibility on the Mac, and leave it signed in.",
          ),
        ],
      },
      {
        kind: "steps",
        items: [
          illustratedStep(
            guideScreens.hosting,
            "Install Vetro for Mac, allow Screen Recording and Accessibility, and click Start Hosting.",
          ),
          illustratedStep(
            guideScreens.display,
            "Pair your iPhone or iPad and connect. Tap the Vetro button, open Windows, and turn on Vetro Display.",
          ),
          [text("Leave the Mac signed in and hosting. If the Mac has restarted, log in at the Mac before you connect. Vetro doesn't do that for you.")],
        ],
      },
      {
        kind: "limits",
        runs: [
          text(
            "If the Mac has restarted, log in at the Mac before you connect. Vetro doesn't do that for you, and it doesn't unlock the Mac with a saved password. If the virtual display isn't available, Vetro keeps to a physical display.",
          ),
        ],
      },
      {
        kind: "next",
        links: [
          {
            href: "/guides/vetro-display-and-windows",
            label: "Choose a screen, follow a window, or use a Mac with no screen",
          },
          { href: "/guides/control-mac-from-iphone", label: "Use your iPhone to control your Mac" },
        ],
      },
    ],
  },
  {
    slug: "use-mac-from-another-room",
    title: "Use your Mac from another room",
    documentTitle: "Use your Mac from another room | Vetro for Mac",
    description:
      "At home, one paired Mac is free, with full controls. Your iPhone or iPad finds the Mac on your Wi-Fi, and your router stays as it is.",
    updated: "2026-12-10",
    blocks: [
      {
        kind: "answer",
        runs: [
          text(
            "At home, one paired Mac is free, with full controls. Your iPhone or iPad finds the Mac on your Wi-Fi, and your router stays as it is.",
          ),
        ],
      },
      {
        kind: "steps",
        items: [
          illustratedStep(
            guideScreens.hosting,
            "Install Vetro for Mac, allow Screen Recording and Accessibility, and click Start Hosting.",
          ),
          illustratedStep(
            guideScreens.pairing,
            "With your iPhone or iPad on the same Wi-Fi network, open Pair Device on the Mac. In Vetro, tap Scan the Code and point the camera at the code. Your Mac opens right away.",
          ),
          illustratedStep(
            guideScreens.connection,
            "If the Mac does not connect, open Connection Check for that Mac and look for a reachable Local Network route.",
          ),
        ],
      },
      {
        kind: "limits",
        runs: [
          text(
            "The free tier is one paired Mac, at home or over Tailscale. More Macs and a Cloudflare Tunnel are part of Vetro Personal. If you leave Accessibility off, Vetro stays view-only. The iPhone and iPad app isn't on the App Store yet.",
          ),
        ],
      },
      {
        kind: "next",
        links: [
          {
            href: "/guides/use-mac-without-opening-router-ports",
            label: "Use your Mac remotely without opening a router port",
          },
          { href: "/guides/control-mac-from-iphone", label: "Use your iPhone to control your Mac" },
        ],
      },
    ],
  },
  {
    slug: "use-mac-when-away",
    title: "Reach your Mac when you're not at home",
    documentTitle: "Reach your Mac when you're not at home | Vetro for Mac",
    description:
      "Away from home, the free tier reaches one Mac over Tailscale. Vetro Personal adds more Macs and a Cloudflare Tunnel. A Quick Tunnel stays off until you turn it on.",
    updated: "2026-12-10",
    blocks: [
      {
        kind: "answer",
        runs: [
          text(
            "Away from home, sign in to Tailscale in Vetro. You don't need the Tailscale app. The free tier reaches one Mac this way. ",
          ),
          text(
            "Vetro Personal adds more Macs, your own Cloudflare Tunnel, and a Quick Tunnel.",
          ),
        ],
      },
      {
        kind: "steps",
        items: [
          illustratedStep(
            {
              ...guideScreens.hosting,
              alt: "Remote Access settings in Vetro for Mac with a Sign in to your tailnet button",
              caption: "Sign in to your tailnet under Remote Access on the Mac.",
            },
            "In Vetro for Mac, open Settings → Remote Access. Click Sign in to your tailnet and finish in your browser. Pair your device if you have not already.",
          ),
          illustratedStep(
            guideScreens.remoteSignIn,
            "On your iPhone or iPad, choose Sign in to your tailnet from the prompt on your paired Mac card. Sign in with the same Tailscale account.",
          ),
          illustratedStep(
            guideScreens.remote,
            "For a Cloudflare Tunnel with Vetro Personal, open Cloudflare Tunnel → Configure on the Mac. Enter the hostname and tunnel token from your Cloudflare setup, then click Start Named Tunnel. For a Quick Tunnel, turn it on here and approve pairing on the Mac.",
          ),
          illustratedStep(
            guideScreens.cloudflare,
            "Cloudflare Access may ask you to sign in. Use the browser for an email policy or enter an allowed service token.",
          ),
          illustratedStep(
            guideScreens.connection,
            "Try connecting while away from your home Wi-Fi. Open the paired Mac’s Connection Check to see which route is reachable.",
          ),
        ],
      },
      {
        kind: "limits",
        runs: [
          text(
            "The free tier is one Mac, at home or over Tailscale. More Macs and a Cloudflare Tunnel are part of Vetro Personal. There's no Vetro account. A hosted relay from Comonad is planned for later and isn't in this beta.",
          ),
        ],
      },
      {
        kind: "next",
        links: [
          { href: "/guides/do-i-need-tailscale", label: "Reach your Mac without the Tailscale app" },
          {
            href: "/guides/use-mac-without-opening-router-ports",
            label: "Use your Mac remotely without opening a router port",
          },
        ],
      },
    ],
  },
  {
    slug: "install-vetro-on-mac",
    title: "Install Vetro on a Mac",
    documentTitle: "Install Vetro on a Mac | Vetro for Mac",
    description:
      "Download Vetro for Mac, or install it with Homebrew. It needs macOS 26 or later, and it runs on Apple silicon and Intel.",
    updated: "2026-12-10",
    blocks: [
      {
        kind: "answer",
        runs: [
          text(
            "Download Vetro for Mac, or install it with Homebrew. It needs macOS 26 or later, and it runs on Apple silicon and Intel.",
          ),
        ],
      },
      {
        kind: "steps",
        items: [
          [
            text(
              `Download Vetro for Mac. It's free. This is the public beta, version ${site.version}, and it needs macOS 26 or later, on Apple silicon or Intel. `,
            ),
            link("Download for Mac", site.dmgUrl),
            text("."),
          ],
          [
            text("Or install it with Homebrew: "),
            code(site.brewCommand),
            text("."),
          ],
          illustratedStep(
            guideScreens.permissions,
            "Open Vetro for Mac and allow Screen Recording and Accessibility when macOS asks. With Accessibility off, sessions are view-only. Choose Permissions in the app to check their status.",
          ),
          [
            text(
              'Click Start Hosting. Pairing is only offered once the Mac is already hosting. There\'s no second "share" step after you pair.',
            ),
          ],
          [
            text(
              "Launch at Startup opens Vetro for Mac when your Mac starts. It opens the app. It doesn't start hosting by itself. The next time you open Vetro for Mac, click Start Hosting again before a paired phone or iPad can connect.",
            ),
          ],
          [
            text("Vetro for Mac checks a signed update feed. Releases are notarised."),
          ],
        ],
      },
      {
        kind: "limits",
        runs: [
          text(
            "The iPhone and iPad app isn't on the App Store yet. The code is open, and you can build the app yourself. ",
          ),
          link("Build Vetro yourself", "/guides/build-vetro-yourself"),
          text("."),
        ],
      },
      {
        kind: "next",
        links: [
          { href: "/guides/pair-iphone-and-mac", label: "Pair your iPhone or iPad with your Mac" },
          { href: "/guides/build-vetro-yourself", label: "Build Vetro yourself" },
        ],
      },
    ],
  },
  {
    slug: "pair-iphone-and-mac",
    title: "Pair your iPhone or iPad with your Mac",
    documentTitle: "Pair your iPhone or iPad with your Mac | Vetro for Mac",
    description:
      "Scan a QR code, or type the details and confirm a 6-digit code. The pairing offer runs out after two minutes. Pair after you click Start Hosting.",
    updated: "2026-12-10",
    blocks: [
      {
        kind: "answer",
        runs: [
          text(
            "Scan the QR code on your Mac with Vetro. Or type the details in by hand. For manual pairing, confirm the six-digit code on both devices. The QR code renews after two minutes. Pairing comes after Start Hosting.",
          ),
        ],
      },
      {
        kind: "steps",
        items: [
          illustratedStep(
            guideScreens.hosting,
            "On the Mac, click Start Hosting, then open Pair Device. Keep your iPhone or iPad on the same Wi-Fi network for local pairing.",
          ),
          illustratedStep(
            guideScreens.pairing,
            "On your iPhone or iPad, open Vetro and tap Scan the Code. If Vetro already has a Mac, tap the plus button instead. Point the camera at the QR code on your Mac.",
          ),
          illustratedStep(
            guideScreens.manualPairing,
            "To enter details by hand, click Show Manual Details on the Mac and tap Enter Details Instead in Vetro. Enter the details, then check that the six digits match and approve on the Mac.",
          ),
          [text("Your Mac opens right after the pairing. Next time, tap it in Vetro to connect.")],
        ],
      },
      {
        kind: "limits",
        runs: [
          text(
            "The iPhone and iPad app isn't on the App Store yet. The next time you open Vetro for Mac, click Start Hosting again before a paired phone or iPad can connect.",
          ),
        ],
      },
      {
        kind: "next",
        links: [
          { href: "/guides/control-mac-from-iphone", label: "Use your iPhone to control your Mac" },
          { href: "/guides/install-vetro-on-mac", label: "Install Vetro on a Mac" },
        ],
      },
    ],
  },
  {
    slug: "vetro-display-and-windows",
    title: "Choose a screen, follow a window, or use a Mac with no screen",
    documentTitle: "Pick a screen or follow one window | Vetro for Mac",
    description:
      "Pick which screen you see, follow one window, or open a display sized to your phone or iPad when the Mac has no screen.",
    updated: "2026-12-10",
    blocks: [
      {
        kind: "answer",
        runs: [
          text(
            "If your Mac has more than one display, choose between them. You can follow one window. If your Mac has no screen, Vetro can open a sharp display sized to your phone or iPad.",
          ),
        ],
      },
      {
        kind: "steps",
        items: [
          illustratedStep(
            guideScreens.display,
            "In a session, tap the Vetro button and open Windows. To change monitors, tap a screen under Displays.",
          ),
          [text("To follow a single window, tap it under Focus Window. Vetro pauses input while the picture changes.")],
          [text("To use a virtual screen, turn on Vetro Display. The Mac gets a screen in the shape of your iPhone or iPad. Text Size makes the Mac text larger or smaller.")],
        ],
      },
      {
        kind: "limits",
        runs: [
          text(
            "If the virtual display isn't available, Vetro keeps to a physical display. If the Mac has restarted, log in at the Mac before you connect. Vetro doesn't do that for you.",
          ),
        ],
      },
      {
        kind: "next",
        links: [
          {
            href: "/guides/control-mac-mini-without-a-monitor",
            label: "Control a Mac mini with no monitor",
          },
          { href: "/guides/control-mac-from-iphone", label: "Use your iPhone to control your Mac" },
        ],
      },
    ],
  },
  {
    slug: "how-vetro-encryption-works",
    title: "How Vetro keeps a session private",
    documentTitle: "How Vetro keeps a session private | Vetro for Mac",
    description:
      "What you see and type is encrypted on your Mac before it leaves, on Wi-Fi, on Tailscale, and through a Cloudflare Tunnel.",
    updated: "2026-12-10",
    blocks: [
      {
        kind: "answer",
        runs: [
          text(
            "What you see and type is encrypted on your Mac before it leaves. That holds on your Wi-Fi, on Tailscale, and through a Cloudflare Tunnel. A tunnel carries encrypted data only.",
          ),
        ],
      },
      {
        kind: "prose",
        heading: "What Cloudflare sees",
        runs: [
          text(
            "Only encrypted data. Cloudflare ends ordinary web encryption at its edge, but Vetro doesn't rely on that layer, so your picture and keystrokes aren't exposed there.",
          ),
        ],
      },
      { kind: "prose", heading: "The encryption", runs: encryptionRuns },
      { kind: "prose", heading: "Routes", runs: routeRuns },
      {
        kind: "prose",
        runs: [
          text(
            "A badge shows on your Mac while someone's connected. You can disconnect any paired device from the Mac menu. Vetro asks for Screen Recording, Accessibility, and optional App Management if you remove Mac apps remotely. It doesn't bypass the Lock Screen, Secure Input fields or FileVault. Missing Accessibility permission leaves Vetro view-only.",
          ),
        ],
      },
      {
        kind: "steps",
        heading: "Check a route and control access",
        items: [
          illustratedStep(
            guideScreens.connection,
            "Open Connection Check for a paired Mac. Vetro encrypts the session on each of the routes listed there.",
          ),
          illustratedStep(
            guideScreens.devices,
            "To end a device’s access, open Settings → Devices on the Mac and choose Revoke.",
          ),
        ],
      },
      { kind: "prose", heading: "Reporting a problem", runs: reportingRuns },
      {
        kind: "limits",
        runs: [
          text(
            "If the Mac has restarted, log in at the Mac before you connect. Vetro doesn't do that for you, and it doesn't unlock the Mac.",
          ),
        ],
      },
      {
        kind: "next",
        links: [{ href: "/guides/build-vetro-yourself", label: "Build Vetro yourself" }],
      },
    ],
  },
  {
    slug: "build-vetro-yourself",
    title: "Build Vetro yourself",
    documentTitle: "Build Vetro yourself | Vetro for Mac",
    description:
      "Vetro is open source under the MIT licence. You can read the code, change it, and build the apps. The steps are in the repository.",
    updated: "2026-12-10",
    blocks: [
      {
        kind: "answer",
        runs: [
          text(
            "You can read every line of the code and build the apps yourself. The MIT licence lets you use it, change it and share it. The steps are in the repository.",
          ),
        ],
      },
      {
        kind: "steps",
        items: [
          [
            text("The source is on "),
            link("GitHub", site.githubUrl),
            text(". The "),
            link("licence", site.licenseUrl),
            text(" lets you use it, change it and share it."),
          ],
          [
            text(
              "The encryption is written in the open, checked against official test vectors, and has no third-party crypto library behind it. The parts that read data off the network are fuzz-tested.",
            ),
          ],
          [
            text("The steps for building Vetro yourself are in the "),
            link("repository", site.selfBuildUrl),
            text("."),
          ],
          illustratedStep(
            guideScreens.connection,
            "After you build both apps from the same revision, start hosting and pair them on Wi-Fi. Open Connection Check for the paired Mac and check that Local Network is reachable.",
          ),
        ],
      },
      {
        kind: "limits",
        runs: [
          text(
            "The iPhone and iPad app isn't on the App Store yet. The code is open, and you can build the app yourself.",
          ),
        ],
      },
      {
        kind: "next",
        links: [
          { href: "/guides/open-source-remote-control-for-mac", label: "Open source remote control for Mac" },
          { href: "/guides/install-vetro-on-mac", label: "Install Vetro on a Mac" },
        ],
      },
    ],
  },
  {
    slug: "open-source-remote-control-for-mac",
    title: "Open source remote control for Mac",
    documentTitle: "Open source remote control for Mac | Vetro",
    description:
      "Vetro is MIT-licensed remote control for a Mac you own. Read the code, build the apps, and report a security problem in private.",
    published: "2026-12-08",
    updated: "2026-12-10",
    blocks: [
      {
        kind: "answer",
        runs: [
          text(
            "Vetro is open source under the MIT licence. You can read the Mac, iPhone and iPad apps, build them yourself, and report a security problem in private. Comonad Limited publishes the source on GitHub.",
          ),
        ],
      },
      {
        kind: "steps",
        items: [
          [
            text("Read the source on "),
            link("GitHub", site.githubUrl),
            text(". The "),
            link("MIT licence", site.licenseUrl),
            text(" lets you use it, change it and share it."),
          ],
          [
            text("The "),
            link("security policy", site.securityUrl),
            text(" says how to report a vulnerability in private, by email to "),
            link(site.securityEmail, `mailto:${site.securityEmail}`),
            text(" or with a GitHub Security Advisory. Don't file a public issue for a vulnerability."),
          ],
          [
            text("Build the apps from the steps in the "),
            link("repository", site.selfBuildUrl),
            text(". The iPhone and iPad app isn't on the App Store yet, so a build from source is how you run it today."),
          ],
          illustratedStep(
            guideScreens.security,
            "Open Settings → Security in Vetro to see how the app identifies its transport encryption and whether the app lock is on.",
          ),
        ],
      },
      {
        kind: "prose",
        heading: "What you can check",
        runs: [
          text(
            "The session is encrypted on the Mac before it leaves, on your Wi-Fi, on Tailscale and through a Cloudflare Tunnel. The tunnel carries encrypted data only. The details, including how pairing works, are in the encryption guide.",
          ),
        ],
      },
      {
        kind: "limits",
        runs: [
          text(
            "You can read the code and build it. Vetro still does not bypass the Lock Screen, Secure Input or FileVault. The build steps are in the repository.",
          ),
        ],
      },
      {
        kind: "next",
        links: [
          { href: "/guides/how-vetro-encryption-works", label: "How Vetro keeps a session private" },
          { href: "/guides/build-vetro-yourself", label: "Build Vetro yourself" },
        ],
      },
    ],
  },
  {
    slug: "use-iphone-as-mac-trackpad-and-keyboard",
    title: "Point and type on your Mac from your iPhone",
    documentTitle: "Point and type on your Mac from your iPhone | Vetro",
    description:
      "See your Mac's screen and control it with a trackpad, Mac keyboard, gestures and a physical keyboard or mouse.",
    published: "2026-12-08",
    updated: "2026-12-10",
    blocks: [
      {
        kind: "answer",
        runs: [
          text(
            "On an iPhone or iPad, Vetro shows the Mac desktop together with a Mac trackpad and keyboard. You can also connect a physical keyboard or mouse. It is not a pointer with no picture: you see the desktop you are controlling.",
          ),
        ],
      },
      {
        kind: "steps",
        items: [
          illustratedStep(
            guideScreens.trackpad,
            "During a session, choose the trackpad in the input switch. Tap with one finger to click, tap with two to right-click and slide two fingers to scroll. Hold and drag to move an item.",
          ),
          illustratedStep(
            guideScreens.keyboard,
            "Tap the keyboard in the input switch to type. Use fn to cycle the top row for system actions, media keys or F1–F12. A physical keyboard or mouse also works.",
          ),
          illustratedStep(
            guideScreens.gestures,
            "Open More → Touch Gestures for the full list. Use three- and four-finger swipes for Mac actions such as Mission Control where supported. If a swipe fails, check Mac Gesture Shortcuts under Permissions on the Mac.",
          ),
          illustratedStep(
            guideScreens.toolbar,
            "Open More → Customize Toolbar. Select the row you want, move keys with the arrows and choose a hold action. Vetro saves the layout on this device.",
          ),
        ],
      },
      {
        kind: "limits",
        runs: [
          text(
            "View-only shows the picture and ignores input. The free tier is one Mac, at home on Wi-Fi or away over Tailscale. If the Mac has restarted, log in at the Mac before you connect. Vetro doesn't do that for you. The iPhone and iPad app isn't on the App Store yet.",
          ),
        ],
      },
      {
        kind: "next",
        links: [
          { href: "/guides/control-mac-from-iphone", label: "Use your iPhone to control your Mac" },
          { href: "/guides/pair-iphone-and-mac", label: "Pair your iPhone or iPad with your Mac" },
        ],
      },
    ],
  },
  {
    slug: "how-to-choose-a-mac-remote-control-app",
    title: "How to choose a Mac remote control",
    documentTitle: "How to choose a Mac remote control | Vetro",
    description:
      "A checklist for controlling your own Mac from an iPhone or iPad: where it works, what you install, encryption, source and price.",
    published: "2026-12-08",
    updated: "2026-12-10",
    blocks: [
      {
        kind: "answer",
        runs: [
          text(
            "Choose a remote control for a Mac you own by checking where it connects, what you have to install, whether it needs an account, whether the session is encrypted on the Mac, whether you can read the code, and what it costs. Vetro's answers are below.",
          ),
        ],
      },
      {
        kind: "steps",
        items: [
          illustratedStep(
            guideScreens.connection,
            "Check where it connects. Vetro uses your home Wi-Fi or built-in Tailscale. With Vetro Personal you can also connect through a Cloudflare Tunnel. Connection Check shows the routes for a paired Mac.",
          ),
          [
            text(
              "What you install. Vetro for Mac is a free download for macOS 26 or later, on Apple silicon or Intel. The iPhone and iPad app isn't on the App Store yet. You can build it from source. There is no Vetro account.",
            ),
          ],
          [
            text(
              "Privacy and source. Every frame and keystroke is encrypted on the Mac before it leaves, on every route. The code is MIT-licensed on GitHub. Vetro does not bypass the Lock Screen, Secure Input or FileVault.",
            ),
          ],
          [
            text(
              "Price. The free tier is one Mac with full controls, on Wi-Fi and over Tailscale. Vetro Personal is $15.99 a year or $39.99 once, in US dollars, for more Macs, Device Groups and your own Cloudflare Tunnel.",
            ),
          ],
        ],
      },
      {
        kind: "limits",
        runs: [
          text(
            "The list above is the checklist, and the answers are Vetro's. Check them against the Mac you use, including whether it runs macOS 26.",
          ),
        ],
      },
      {
        kind: "next",
        links: [
          { href: "/guides/do-i-need-tailscale", label: "Reach your Mac without the Tailscale app" },
          { href: "/guides/how-vetro-encryption-works", label: "How Vetro keeps a session private" },
        ],
      },
    ],
  },
  {
    slug: "cant-connect-to-my-mac",
    title: "Can't connect to your Mac",
    documentTitle: "Can't connect to your Mac remotely | Vetro",
    description:
      "If Vetro will not connect, check Start Hosting, Screen Recording, Accessibility, the pairing code and the sign-in after a restart.",
    published: "2026-12-08",
    updated: "2026-12-10",
    blocks: [
      {
        kind: "answer",
        runs: [
          text(
            "A connection needs Vetro for Mac running with Start Hosting on, Screen Recording allowed, and a current pairing. If the Mac has restarted, log in at the Mac before you connect. Vetro doesn't do that for you.",
          ),
        ],
      },
      {
        kind: "steps",
        items: [
          illustratedStep(
            guideScreens.hosting,
            "Open Vetro for Mac and click Start Hosting. If the Mac has restarted, log in at the Mac before you connect. Launch at Startup opens the app so you can start hosting.",
          ),
          illustratedStep(
            guideScreens.permissions,
            "Check Screen Recording if you cannot see the Mac screen. If you can see it but cannot control it, check Accessibility and the View-Only switch on the Mac.",
          ),
          illustratedStep(
            guideScreens.pairing,
            "If you need to pair again, open Pair Device on the Mac. Scan the current QR code in Vetro.",
          ),
          illustratedStep(
            guideScreens.connection,
            "Touch and hold the paired Mac in Vetro, then choose Connection Check. Check the Local Network row at home. Away from home, confirm that both devices are signed in to the same Tailscale account and check the Tailscale row.",
          ),
        ],
      },
      {
        kind: "limits",
        runs: [
          text(
            "These checks are the ones Vetro documents. Vetro does not unlock the Mac, bypass the Lock Screen, or sign in after a restart. If the virtual display is unavailable, Vetro stays on a physical display.",
          ),
        ],
      },
      {
        kind: "next",
        links: [
          { href: "/guides/pair-iphone-and-mac", label: "Pair your iPhone or iPad with your Mac" },
          { href: "/guides/use-mac-when-away", label: "Reach your Mac when you're not at home" },
        ],
      },
    ],
  },
  ...workspaceGuides,
];

const guidePublishedDefault = "2026-12-05";
const guideUpdatedDefault = "2026-12-08";

export const guideHeadings: Readonly<Record<string, { readonly steps: string; readonly limits: string }>> = {
  "control-mac-from-iphone": {
    steps: "Use your iPhone to control your Mac",
    limits: "What to know before you rely on it",
  },
  "use-mac-without-opening-router-ports": {
    steps: "How the connection is made",
    limits: "What you do not change on the router",
  },
  "do-i-need-tailscale": {
    steps: "When you need Tailscale",
    limits: "What Tailscale does not replace",
  },
  "control-mac-from-ipad": {
    steps: "How to connect an iPad",
    limits: "What stays the same as on iPhone",
  },
  "control-mac-mini-without-a-monitor": {
    steps: "How to open a screen with no monitor",
    limits: "What still needs you at the Mac",
  },
  "use-mac-from-another-room": {
    steps: "How to connect in the house",
    limits: "What home Wi-Fi does not cover",
  },
  "use-mac-when-away": {
    steps: "How to reach the Mac away from home",
    limits: "What to do after a restart",
  },
  "install-vetro-on-mac": {
    steps: "How to install Vetro for Mac",
    limits: "What the installer does not do",
  },
  "pair-iphone-and-mac": {
    steps: "How to pair",
    limits: "When you have to pair again",
  },
  "vetro-display-and-windows": {
    steps: "How to choose a screen or a window",
    limits: "When Vetro stays on a physical display",
  },
  "how-vetro-encryption-works": {
    steps: "How a session stays private",
    limits: "What encryption does not change",
  },
  "build-vetro-yourself": {
    steps: "How to build Vetro from source",
    limits: "What a self-build does not include",
  },
  "open-source-remote-control-for-mac": {
    steps: "How to read, report and build",
    limits: "What open source does not change",
  },
  "use-iphone-as-mac-trackpad-and-keyboard": {
    steps: "How to use the trackpad and keyboard",
    limits: "When input is ignored",
  },
  "how-to-choose-a-mac-remote-control-app": {
    steps: "What to check before you choose",
    limits: "What this page does not do",
  },
  "cant-connect-to-my-mac": {
    steps: "What to check when it will not connect",
    limits: "What these checks do not fix",
  },
};

export function guideBySlug(slug: string) {
  return guides.find((guide) => guide.slug === slug);
}

export function guidePath(slug: string) {
  return `/guides/${slug}`;
}

export function guidePublished(guide: Guide): string {
  return guide.published ?? guidePublishedDefault;
}

export function guideUpdated(guide: Guide): string {
  return guide.updated ?? guideUpdatedDefault;
}

export function guideStepsHeading(slug: string): string {
  return guideHeadings[slug]?.steps ?? "How to set it up";
}

export function guideLimitsHeading(slug: string): string {
  return guideHeadings[slug]?.limits ?? "What to know";
}

export function formatUpdated(isoDate: string): string {
  const match = /^(\d{4})-(\d{2})-(\d{2})$/.exec(isoDate);
  if (!match?.[1] || !match[2] || !match[3]) {
    return isoDate;
  }
  const year = Number(match[1]);
  const month = Number(match[2]);
  const day = Number(match[3]);
  return new Intl.DateTimeFormat("en-GB", {
    day: "numeric",
    month: "long",
    year: "numeric",
    timeZone: "UTC",
  }).format(new Date(Date.UTC(year, month - 1, day)));
}

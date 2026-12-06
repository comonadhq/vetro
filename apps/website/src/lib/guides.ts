import { coming, code, link, text, type TextRun } from "@/lib/rich-text";
import { site } from "@/lib/site";
import { encryptionRuns, reportingRuns, routeRuns } from "@/lib/technical-copy";

export type GuideBlock =
  | { readonly kind: "answer"; readonly runs: readonly TextRun[] }
  | { readonly kind: "prose"; readonly heading?: string; readonly runs: readonly TextRun[] }
  | { readonly kind: "steps"; readonly items: readonly (readonly TextRun[])[] }
  | { readonly kind: "limits"; readonly runs: readonly TextRun[] }
  | { readonly kind: "next"; readonly links: readonly { readonly href: string; readonly label: string }[] };

export type Guide = {
  readonly slug: string;
  readonly title: string;
  readonly documentTitle: string;
  readonly description: string;
  readonly blocks: readonly GuideBlock[];
};

export const guides: readonly Guide[] = [
  {
    slug: "control-mac-from-iphone",
    title: "How to control your Mac from your iPhone",
    documentTitle: "How to control your Mac from your iPhone | Vetro for Mac",
    description:
      "Install Vetro for Mac, allow Screen Recording and Accessibility, then click Start Hosting and pair your iPhone. Free on your home Wi-Fi.",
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
          [
            text(
              "Install Vetro for Mac. It's free, and it needs macOS 26 or later. It runs on Apple silicon and Intel. ",
            ),
            link("Download for Mac", site.dmgUrl),
            text("."),
          ],
          [
            text(
              "When your Mac asks, allow Screen Recording and Accessibility. These are ordinary Mac permissions. If you leave Accessibility off, Vetro stays view-only. Then click Start Hosting. Pairing is only offered once the Mac is already hosting.",
            ),
          ],
          [
            text(
              "Scan the QR code on your Mac with Vetro for iPhone and iPad. Or type the details in by hand. If you type them, you'll confirm a 6-digit code, and the pairing offer runs out after two minutes. Then connect.",
            ),
          ],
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
            "This is a public beta, and the iPhone and iPad app isn't on the App Store yet. The free tier is one paired Mac, with full controls, at home or over Tailscale. The next time you open Vetro for Mac, click Start Hosting again before a paired phone can connect. After a restart, sign in on the Mac first. Vetro doesn't sign in for you.",
          ),
        ],
      },
      {
        kind: "next",
        links: [
          { href: "/guides/control-mac-from-ipad", label: "Control your Mac from an iPad" },
          { href: "/guides/pair-iphone-and-mac", label: "Pair your iPhone or iPad with your Mac" },
        ],
      },
    ],
  },
  {
    slug: "use-mac-without-opening-router-ports",
    title: "Use your Mac remotely without opening a router port",
    documentTitle: "Remote control your Mac without opening a router port | Vetro for Mac",
    description:
      "You don't open a router port with Vetro. At home it uses your Wi-Fi. Away from home, Tailscale or a Cloudflare Tunnel makes an outbound connection.",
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
          [
            text(
              "At home, install Vetro for Mac, allow Screen Recording and Accessibility, click Start Hosting, and pair on your Wi-Fi. That is the free tier, for one Mac, with full controls.",
            ),
          ],
          [
            coming(
              "Away from home, sign in to Tailscale once on the Mac and scan a code. You don't need the Tailscale app. The free tier reaches one Mac this way. ",
            ),
            text(
              "With Vetro Personal, you can also use a Cloudflare Tunnel. You don't install Cloudflare's tunnel tool yourself. Vetro fetches a pinned copy.",
            ),
          ],
          [
            text(
              "A Quick Tunnel is another Cloudflare path. It is part of Vetro Personal too. It stays off until you turn it on, asks for approval on the Mac, and closes when it's idle.",
            ),
          ],
          [
            text(
              "If your network changes, Vetro tries your home Wi-Fi, then Tailscale, then a tunnel, and starts that list again.",
            ),
          ],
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
            "The free tier is one Mac, at home or over Tailscale. After a restart, sign in on the Mac first. The iPhone and iPad app isn't on the App Store yet.",
          ),
        ],
      },
      {
        kind: "next",
        links: [{ href: "/guides/do-i-need-tailscale", label: "Do I need Tailscale?" }],
      },
    ],
  },
  {
    slug: "do-i-need-tailscale",
    title: "Do I need Tailscale?",
    documentTitle: "Do I need Tailscale to control my Mac from my iPhone? | Vetro for Mac",
    description:
      "Not at home. Vetro uses your Wi-Fi on your own network. Away from home, sign in to Tailscale in Vetro. Vetro Personal adds a Cloudflare Tunnel.",
    blocks: [
      {
        kind: "answer",
        runs: [
          text(
            "Not at home. On your own Wi-Fi, Vetro connects directly, with no Tailscale and no change to your router. ",
          ),
          coming(
            "To reach your Mac from elsewhere, sign in to Tailscale in Vetro. You don't need the Tailscale app. ",
          ),
          text("With Vetro Personal, you can also use a Cloudflare Tunnel."),
        ],
      },
      {
        kind: "steps",
        items: [
          [
            text(
              "If you only use your Mac in the house, stop here. Install Vetro for Mac, click Start Hosting, and pair on your Wi-Fi.",
            ),
          ],
          [
            coming(
              "If you want the Mac when you're out, sign in to Tailscale once on the Mac and scan a code. The free tier reaches one Mac this way. You don't install the Tailscale app on the Mac or on the phone.",
            ),
          ],
          [
            text(
              "With Vetro Personal, you can use your own Cloudflare Tunnel instead, or as well. Vetro fetches a pinned copy of Cloudflare's tunnel tool, so you don't have to install it. A Quick Tunnel is part of Personal, stays off until you turn it on, and needs approval on the Mac.",
            ),
          ],
        ],
      },
      {
        kind: "limits",
        runs: [
          text(
            "The free tier reaches one Mac over Tailscale. More Macs and a Cloudflare Tunnel are part of Vetro Personal. After a restart, sign in on the Mac first.",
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
          [
            text(
              "Install Vetro for Mac, allow Screen Recording and Accessibility, and click Start Hosting.",
            ),
          ],
          [
            text(
              "Open Vetro for iPhone and iPad on the iPad. Scan the QR code on the Mac, or type the details and confirm the 6-digit code. The pairing offer runs out after two minutes.",
            ),
          ],
          [
            text(
              "Use the extra room on the iPad. Connect a keyboard, or use a mouse, if you want to work as you would at a desk. Or use the on-screen trackpad and Mac keyboard. Both work in the same session.",
            ),
          ],
        ],
      },
      {
        kind: "limits",
        runs: [
          text(
            "The iPhone and iPad app isn't on the App Store yet. After a restart, sign in on the Mac first.",
          ),
        ],
      },
      {
        kind: "next",
        links: [
          { href: "/guides/control-mac-from-iphone", label: "How to control your Mac from your iPhone" },
        ],
      },
    ],
  },
  {
    slug: "control-mac-mini-without-a-monitor",
    title: "Control a Mac mini with no monitor",
    documentTitle: "Control a Mac mini with no monitor, from your iPhone or iPad | Vetro for Mac",
    description:
      "If your Mac has no screen, Vetro can open a display sized to your iPhone or iPad. Leave the Mac signed in. After a restart, sign in on the Mac first.",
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
          [
            text(
              "Install Vetro for Mac. Allow Screen Recording and Accessibility. Click Start Hosting.",
            ),
          ],
          [
            text(
              "Pair your iPhone or iPad. If the Mac has no screen, choose the display sized to your phone or iPad. ",
            ),
            link(
              "Choose a screen, follow a window, or use a Mac with no screen",
              "/guides/vetro-display-and-windows",
            ),
            text("."),
          ],
          [
            text("Leave the Mac signed in. "),
            coming("If it goes to sleep, you can wake it from the phone or iPad."),
          ],
        ],
      },
      {
        kind: "limits",
        runs: [
          text(
            "After a restart, someone has to sign in at the Mac first. Vetro doesn't sign in for you, and it doesn't unlock the Mac with a saved password. If the virtual display isn't available, Vetro keeps to a physical display.",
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
          { href: "/guides/control-mac-from-iphone", label: "How to control your Mac from your iPhone" },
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
          [
            text(
              "Install Vetro for Mac, allow Screen Recording and Accessibility, and click Start Hosting.",
            ),
          ],
          [
            text(
              "Pair your iPhone or iPad on your Wi-Fi. Scan the QR code, or type the details and confirm a 6-digit code.",
            ),
          ],
          [
            text(
              "Open Vetro and carry on from the other room. At home, it runs on your own Wi-Fi.",
            ),
          ],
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
          { href: "/guides/control-mac-from-iphone", label: "How to control your Mac from your iPhone" },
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
    blocks: [
      {
        kind: "answer",
        runs: [
          coming(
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
          [
            text(
              "If you only use the Mac in the house, you can stop. On your own Wi-Fi, Vetro connects directly, and your router stays as it is.",
            ),
          ],
          [
            coming(
              "Away from home, sign in to Tailscale once on the Mac and scan a code. You don't need the Tailscale app. The free tier reaches one Mac this way. ",
            ),
            text("For more Macs, use Vetro Personal. Personal is $15.99 a year or $39.99 once, in US dollars."),
          ],
          [
            text(
              "With Vetro Personal, you can also use a Cloudflare Tunnel. You don't install Cloudflare's tunnel tool yourself. Vetro fetches a pinned copy. A Quick Tunnel is part of Vetro Personal too. It stays off until you turn it on, asks for approval on the Mac, and closes when it's idle.",
            ),
          ],
          [
            coming("If the Mac is asleep, you can wake it. "),
            text("After a restart, sign in on the Mac first. Vetro doesn't sign in for you."),
          ],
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
          { href: "/guides/do-i-need-tailscale", label: "Do I need Tailscale?" },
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
          [
            text(
              "Open it. When your Mac asks, allow Screen Recording and Accessibility. If you leave Accessibility off, Vetro stays view-only.",
            ),
          ],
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
    blocks: [
      {
        kind: "answer",
        runs: [
          text(
            "Scan the QR code on your Mac with Vetro for iPhone and iPad. Or type the details in by hand. If you type them, you'll confirm a 6-digit code, and the pairing offer runs out after two minutes. Pairing comes after Start Hosting.",
          ),
        ],
      },
      {
        kind: "steps",
        items: [
          [
            text(
              "On the Mac, allow Screen Recording and Accessibility, then click Start Hosting. Pairing is only offered once the Mac is already hosting.",
            ),
          ],
          [
            text(
              "Scan the QR code, or type the details and confirm the 6-digit code. The pairing offer runs out after two minutes. Then connect.",
            ),
          ],
          [
            text(
              "You can lock the app with Face ID. The picture of your Mac stays hidden until you unlock the app. This locks Vetro on your phone. It doesn't unlock your Mac.",
            ),
          ],
          [
            text(
              "A badge shows on your Mac while someone's connected. You can disconnect any paired device from the Mac menu.",
            ),
          ],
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
          { href: "/guides/control-mac-from-iphone", label: "How to control your Mac from your iPhone" },
          { href: "/guides/install-vetro-on-mac", label: "Install Vetro on a Mac" },
        ],
      },
    ],
  },
  {
    slug: "vetro-display-and-windows",
    title: "Choose a screen, follow a window, or use a Mac with no screen",
    documentTitle: "Choose a screen, follow a window, or use a Mac with no screen | Vetro for Mac",
    description:
      "Pick which screen you see, follow one window, or open a display sized to your phone or iPad when the Mac has no screen.",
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
          [
            text(
              "Pick which screen you see. Vetro closes input before it switches, then opens it on the new screen.",
            ),
          ],
          [
            text(
              "Follow one window. If it moves, resizes or closes, or the switch fails, Vetro lets go of the click. Nothing underneath gets hit by mistake.",
            ),
          ],
          [
            text(
              "If your Mac has no screen, choose the display sized to your phone or iPad. If your Mac can't do that, it keeps to a physical display.",
            ),
          ],
        ],
      },
      {
        kind: "limits",
        runs: [
          text(
            "If the virtual display isn't available, Vetro keeps to a physical display. After a restart, sign in on the Mac first.",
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
          { href: "/guides/control-mac-from-iphone", label: "How to control your Mac from your iPhone" },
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
            "A badge shows on your Mac while someone's connected. You can disconnect any paired device from the Mac menu. Vetro asks for Screen Recording and Accessibility. It doesn't bypass the Lock Screen, Secure Input fields or FileVault. Missing Accessibility permission leaves Vetro view-only.",
          ),
        ],
      },
      { kind: "prose", heading: "Reporting a problem", runs: reportingRuns },
      {
        kind: "limits",
        runs: [
          text(
            "After a restart, sign in on the Mac first. Vetro doesn't sign in for you, and it doesn't unlock the Mac.",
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
        links: [{ href: "/guides/install-vetro-on-mac", label: "Install Vetro on a Mac" }],
      },
    ],
  },
];

export function guideBySlug(slug: string) {
  return guides.find((guide) => guide.slug === slug);
}

export function guidePath(slug: string) {
  return `/guides/${slug}`;
}

import { fact, whileMacBeta, whilePhoneBeta } from "@/lib/release-copy";
import { code, link, text } from "@/lib/rich-text";
import { site } from "@/lib/site";
import {
  encryptionRuns,
  lockScreenRule,
  nextConnection,
  phoneAppInStore,
  phoneAppStage,
  planBeforeFirstSession,
  reportingRuns,
  routeRuns,
  setUpMac,
} from "@/lib/technical-copy";

import { guideScreens } from "@/lib/guide-screens";
import { illustratedStep, type Guide } from "@/lib/guide-types";
import { workspaceGuides } from "@/lib/workspace-guides";

export type { Guide, GuideBlock } from "@/lib/guide-types";

export const selfBuildGuideSlug = "build-vetro-yourself";

export const guides: readonly Guide[] = [
  {
    slug: "control-mac-from-iphone",
    title: "Use your iPhone to control your Mac",
    documentTitle: "Use your iPhone to control your Mac | Vetro for Mac",
    description:
      "Install Vetro for Mac, allow Screen Recording and Accessibility, and pair your iPhone. It works on your home Wi-Fi.",
    updated: "2026-12-28",
    blocks: [
      {
        kind: "answer",
        runs: [
          text(
            `Install Vetro for Mac, then ${setUpMac}. Pair your iPhone by scanning a QR code. You see your Mac's screen and control it with an on-screen trackpad and keyboard. It works on your home Wi-Fi. ${phoneAppStage}`,
          ),
        ],
      },
      {
        kind: "steps",
        items: [
          illustratedStep(
            guideScreens.permissions,
            `Install Vetro for Mac, then ${setUpMac}. With Accessibility off, you can see the screen in view-only mode.`,
          ),
          illustratedStep(
            guideScreens.pairing,
            `${whileMacBeta("Click Pair Device on the Mac.", "The setup on the Mac shows a code. After the setup, Pair Device shows a new one.")} In Vetro on your iPhone, tap Scan the Code and point the camera at the code. Your Mac opens right after that. ${planBeforeFirstSession}`,
          ),
          illustratedStep(
            guideScreens.trackpad,
            "Tap the Vetro button. Choose Pointer to use the trackpad or Touch to tap the Mac picture. To reconnect on an open iPhone Duo, choose a Mac in the list and tap Connect. On the cover or another iPhone, just tap the Mac.",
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
            `${phoneAppStage} One plan covers all your Macs. The yearly plan starts with 3 free days. ${nextConnection} If the Mac has restarted, log in at the Mac before you connect. Vetro doesn't do that for you.`,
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
    updated: "2026-12-24",
    blocks: [
      {
        kind: "answer",
        runs: [
          text(
            "You don't need to open a port on your router to use Vetro. At home, your iPhone or iPad finds your Mac on your Wi-Fi. Away from home, Vetro reaches the Mac through Tailscale. It can also go through your own Cloudflare Tunnel, which makes an outbound connection. The Mac doesn't wait for connections from the open internet.",
          ),
        ],
      },
      {
        kind: "steps",
        items: [
          illustratedStep(
            guideScreens.hosting,
            "At home, pair the Mac on Wi-Fi. Vetro connects to the Mac on your local network.",
          ),
          illustratedStep(
            guideScreens.tailscale,
            "Away from home, sign in to the same Tailscale account in Vetro for Mac and Vetro.",
          ),
          illustratedStep(
            guideScreens.remote,
            "You can also set up a Cloudflare Tunnel in Remote Access on the Mac. The Mac opens an outbound connection for the tunnel.",
          ),
          illustratedStep(
            guideScreens.connection,
            `If the current route drops, ${whilePhoneBeta("Vetro checks the available routes in order, starting with Local Network, then Tailscale, then a Cloudflare Tunnel. Open Connection Check to see what is reachable.", "Vetro tries each way to your Mac in order, starting with Wi-Fi, then Tailscale, then Cloudflare. Open the details of your Mac to see which ways work.")}`,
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
            `The plan covers each route. If the Mac has restarted, log in at the Mac before you connect. Vetro doesn't do that for you. ${phoneAppInStore}`,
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
      "Not at home. Vetro uses your Wi-Fi on your own network. Away from home, sign in to Tailscale in Vetro, or use your own Cloudflare Tunnel.",
    updated: "2026-12-24",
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
          text("You can also use your own Cloudflare Tunnel."),
        ],
      },
      {
        kind: "steps",
        items: [
          illustratedStep(
            guideScreens.hosting,
            "For home Wi-Fi, open Vetro for Mac and pair on the same network.",
          ),
          illustratedStep(
            guideScreens.remoteSignIn,
            `To connect away from home, sign in under Settings → Remote Access on the Mac. ${whilePhoneBeta("On your iPhone or iPad, find your Mac in Vetro and tap Sign in to your tailnet. Use the same account.", "On your iPhone, tap Use It Anywhere on the card of your Mac. On the same Wi-Fi, tap Connect This iPhone and finish the sign-in on the iPhone with the same account. If Vetro asks you to click Open Sign-In Page on the Mac, finish it there instead. From anywhere else, tap Sign In to Tailscale and use the same account. On an iPad, start with Sign In to Tailscale on the page of your Mac. The rest is the same.")} If you paired before the Mac signed in, first open the Mac one time on its Wi-Fi.`,
          ),
          illustratedStep(
            guideScreens.tailscale,
            `In Vetro, open Settings → Tailscale. Make sure ${whilePhoneBeta("Remote Access", "Use Tailscale")} is on and look for your Mac under Paired Macs.`,
          ),
        ],
      },
      {
        kind: "limits",
        runs: [
          text(
            "The plan covers all your Macs on each route. If the Mac has restarted, log in at the Mac before you connect. Vetro doesn't do that for you.",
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
    updated: "2026-12-28",
    blocks: [
      {
        kind: "answer",
        runs: [
          text(
            `Yes. Vetro works on iPad as well as iPhone. You see your Mac's screen and control it with touch, an on-screen trackpad and keyboard, or a physical keyboard or mouse. The app needs ${fact.phoneNeeds}, and Vetro for Mac needs ${fact.macNeeds}.`,
          ),
        ],
      },
      {
        kind: "steps",
        items: [
          illustratedStep(
            guideScreens.hosting,
            `Install Vetro for Mac, then ${setUpMac}.`,
          ),
          illustratedStep(
            guideScreens.pairing,
            `Open Vetro on your iPad and tap Scan the Code. Point the camera at the code ${whileMacBeta("under Pair Device on the Mac", "in the setup on the Mac, or later under Pair Device")}. Your Mac opens right after that. ${planBeforeFirstSession}`,
          ),
          illustratedStep(
            guideScreens.ipad,
            "Tap the Vetro button and choose iPad Keyboard. If you see Mac keys, tap the globe above the Vetro button. Tap the keyboard icon to switch back. A physical keyboard works directly. To reconnect in a wide window, select a Mac in the list and tap Connect.",
          ),
        ],
      },
      {
        kind: "limits",
        runs: [
          text(
            `${phoneAppInStore} If the Mac has restarted, log in at the Mac before you connect. Vetro doesn't do that for you.`,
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
    updated: "2027-01-01",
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
            `Install Vetro for Mac, then ${setUpMac}.`,
          ),
          illustratedStep(
            guideScreens.display,
            `Pair your iPhone or iPad and connect. ${whilePhoneBeta("Tap the Vetro button, open Windows, and turn on Vetro Display.", "If Vetro says that the Mac has no display, tap Fit to iPhone, or Fit to iPad on an iPad. If you see a Mac desktop instead, open a window there first, for example in Safari. Then tap the Vetro button, open Windows, and turn on Fit to iPhone or Fit to iPad. The front window moves to the new display.")}`,
          ),
          [text("Leave the Mac signed in with Vetro for Mac open. If the Mac has restarted, log in at the Mac before you connect. Vetro doesn't do that for you.")],
        ],
      },
      {
        kind: "limits",
        runs: [
          text(
            "If the Mac has restarted, log in at the Mac before you connect. Vetro doesn't do that for you. If the virtual display isn't available, Vetro keeps to a physical display.",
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
      "At home, your iPhone or iPad finds the Mac on your Wi-Fi, and your router stays as it is. You get full controls.",
    updated: "2026-12-24",
    blocks: [
      {
        kind: "answer",
        runs: [
          text(
            "At home, your iPhone or iPad finds the Mac on your Wi-Fi, and your router stays as it is. You get full controls.",
          ),
        ],
      },
      {
        kind: "steps",
        items: [
          illustratedStep(
            guideScreens.hosting,
            `Install Vetro for Mac, then ${setUpMac}.`,
          ),
          illustratedStep(
            guideScreens.pairing,
            `With your iPhone or iPad on the same Wi-Fi network, ${whileMacBeta("open Pair Device on the Mac", "follow the setup on the Mac until it shows a code, or open Pair Device later")}. In Vetro, tap Scan the Code and point the camera at the code. Your Mac opens right after that. ${planBeforeFirstSession}`,
          ),
          illustratedStep(
            guideScreens.connection,
            `If the Mac does not connect, ${whilePhoneBeta("open Connection Check for that Mac and look for a reachable Local Network route.", "open its details in Vetro and look at Wi-Fi in the list of ways. Tap Check Again to test it once more.")}`,
          ),
        ],
      },
      {
        kind: "limits",
        runs: [
          text(
            `One plan covers all your Macs and each route. If you leave Accessibility off, Vetro stays view-only. ${phoneAppInStore}`,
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
      "Away from home, reach your Macs with Tailscale in Vetro or through your own Cloudflare Tunnel. A Quick Tunnel stays off until you turn it on.",
    updated: "2026-12-24",
    blocks: [
      {
        kind: "answer",
        runs: [
          text(
            "Away from home, sign in to Tailscale in Vetro. You don't need the Tailscale app. ",
          ),
          text(
            "You can also use your own Cloudflare Tunnel or a Quick Tunnel.",
          ),
        ],
      },
      {
        kind: "steps",
        items: [
          illustratedStep(
            {
              ...guideScreens.hosting,
              alt: "Remote Access settings in Vetro for Mac with the sign-in button for Tailscale",
              caption: "The Tailscale sign-in under Remote Access on the Mac.",
            },
            `In Vetro for Mac, open Settings → Remote Access. Click ${whileMacBeta("Sign in to your tailnet", "Sign In to Tailscale")} and finish in your browser. Pair your device if you have not already.`,
          ),
          illustratedStep(
            guideScreens.remoteSignIn,
            `${whilePhoneBeta("On your iPhone or iPad, find your Mac in Vetro and tap Sign in to your tailnet. Use the same account.", "On your iPhone, tap Use It Anywhere on the card of your Mac. On the same Wi-Fi, tap Connect This iPhone and finish the sign-in on the iPhone with the same account. If Vetro asks you to click Open Sign-In Page on the Mac, finish it there instead. From anywhere else, tap Sign In to Tailscale and use the same account. On an iPad, start with Sign In to Tailscale on the page of your Mac. The rest is the same.")} If you paired before the Mac signed in, first open the Mac one time on its Wi-Fi. Your Mac must be awake to answer from away.`,
          ),
          illustratedStep(
            guideScreens.remote,
            `For a Cloudflare Tunnel, ${whileMacBeta("open Cloudflare Tunnel → Configure on the Mac. Enter the hostname and tunnel token from your Cloudflare setup, then click Start Tunnel. For a Quick Tunnel, turn it on here and approve pairing on the Mac.", "open Settings → Remote Access on the Mac and click Set Up beside Cloudflare. Sign in to Cloudflare there, or click I Have a Tunnel Token and enter its address and its token. A Quick Tunnel starts on the same page. Then approve pairing on the Mac.")}`,
          ),
          illustratedStep(
            guideScreens.cloudflare,
            "Cloudflare Access may ask you to sign in. Use the browser for an email policy or enter an allowed service token.",
          ),
          illustratedStep(
            guideScreens.connection,
            `Try connecting while away from your home Wi-Fi. ${whilePhoneBeta("Open the paired Mac’s Connection Check to see which route is reachable.", "Open the details of your Mac in Vetro to see which ways work from there.")}`,
          ),
        ],
      },
      {
        kind: "limits",
        runs: [
          text(
            "One plan covers all your Macs and each route. There's no Vetro account. A hosted relay from Comonad is planned for later. It isn't in Vetro now, and it isn't a part of the plan.",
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
      "Download Vetro for Mac, or install it with Homebrew, and allow the permissions that it needs.",
    updated: "2026-12-24",
    blocks: [
      {
        kind: "answer",
        runs: [
          text(
            `Download Vetro for Mac, or install it with Homebrew. It needs ${fact.macNeeds}.`,
          ),
        ],
      },
      {
        kind: "steps",
        items: [
          [
            text(
              `Download Vetro for Mac. It's free. The newest version is ${fact.macRelease}, and it needs ${fact.macNeeds}. The iPhone and iPad app has one plan: $24.99 a year after 3 free days, or $49.99 once. `,
            ),
            link("Download for Mac", site.downloadPath),
            text("."),
          ],
          [
            text("Or install it with Homebrew: "),
            code(fact.brewCommand),
            text("."),
          ],
          illustratedStep(
            guideScreens.permissions,
            `Open Vetro for Mac, then ${setUpMac}. With Accessibility off, sessions are view-only. Choose Permissions in the app to check their status.`,
          ),
          [
            text(
              whileMacBeta(
                "The setup has two switches, Start With the Mac and Share by Itself, and both are on. You can turn each one off.",
                "The setup shows a code for your phone. Its last page explains the way at home, on Wi-Fi, and the way from outside, through Tailscale.",
              ),
            ),
          ],
          [
            text(
              whileMacBeta(
                "Start With the Mac opens Vetro for Mac after you sign in at the Mac. Share by Itself then lets your paired phones connect with no click.",
                "Open Vetro When I Sign In is on. After a restart, sign in at the Mac one time. Your paired phones can then connect with no click. You can turn this off.",
              ),
            ),
          ],
          [
            text("Vetro for Mac fetches its update feed over HTTPS and cryptographically verifies each downloaded archive. Releases are notarised."),
          ],
        ],
      },
      {
        kind: "limits",
        runs: [
          text(
            `${phoneAppInStore} The code is open, and you can build the app yourself. `,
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
      "Scan a QR code, or type the details and confirm a 6-digit code. The pairing offer runs out after two minutes.",
    updated: "2026-12-24",
    blocks: [
      {
        kind: "answer",
        runs: [
          text(
            `Scan the QR code on your Mac with Vetro. Or type the details in by hand. For manual pairing, confirm the six-digit code on both devices. The QR code renews after two minutes. ${whileMacBeta("Pairing comes after the setup on the Mac.", "The setup on the Mac shows the first code.")}`,
          ),
        ],
      },
      {
        kind: "steps",
        items: [
          illustratedStep(
            guideScreens.hosting,
            `On the Mac, ${whileMacBeta("confirm the setup, then open Pair Device.", "follow the setup until it shows a code. After the setup, Pair Device shows a new one.")} Keep your iPhone or iPad on the same Wi-Fi network for local pairing.`,
          ),
          illustratedStep(
            guideScreens.pairing,
            "On your iPhone or iPad, open Vetro and tap Scan the Code. If Vetro already has a Mac, tap the plus button instead. Point the camera at the QR code on your Mac.",
          ),
          illustratedStep(
            guideScreens.manualPairing,
            `${whileMacBeta("To enter details by hand, click Show Manual Details on the Mac.", "With no camera, click No camera? below the code on the Mac. Copy Pairing Link copies all details, and Type It Instead shows them.")} ${whilePhoneBeta("In Vetro, tap Enter Details Instead and enter the details.", "In Vetro, tap Enter Details Instead, then Paste. To type the details, open Type Each Value.")} Check that the six digits match, then approve on the Mac.`,
          ),
          [text(`Your Mac opens right after the pairing. ${planBeforeFirstSession} Next time, just tap it in Vetro.`)],
        ],
      },
      {
        kind: "limits",
        runs: [
          text(
            `${phoneAppInStore} ${nextConnection}`,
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
    updated: "2026-12-28",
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
            "Tap the Vetro button and choose the display you want. A checkmark shows the current display. Open Windows to arrange individual windows.",
          ),
          [text(`${whilePhoneBeta("Tap One to fill the screen with the front window, or Two to show two windows together.", "Tap One Window to fill the screen with the front window, or Side by Side to show two windows together. On a tall display, the second choice is One Above the Other.")} To use a different window, tap its name under All Windows. Bring Here moves a window from a different display.`)],
          [text("Your windows go back to their old places when the session ends. In view-only, a tap shows the window alone and moves nothing.")],
          [text(`${whilePhoneBeta("To use a virtual screen, turn on Vetro Display. The Mac gets a screen in the shape of your iPhone or iPad.", "To use a virtual screen, open a window on the Mac. Then open Windows and turn on Fit to iPhone, or Fit to iPad on an iPad. The Mac gets a screen in the shape of your device, and the front window moves there.")} Text Size makes the Mac text larger or smaller.`)],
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
    updated: "2026-12-24",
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
            `A badge shows on your Mac while someone's connected. To end the access of a paired device, click ${whileMacBeta("Revoke", "Remove")} in Settings → Devices on the Mac. Vetro asks for Screen Recording, Accessibility and Local Network. Two more are optional: App Management for Remove App, and Full Disk Access for Free Up Space. The microphone is only for talking to Ask on the Mac. ${lockScreenRule} Missing Accessibility permission leaves Vetro view-only.`,
          ),
        ],
      },
      {
        kind: "steps",
        heading: "Check a route and control access",
        items: [
          illustratedStep(
            guideScreens.connection,
            whilePhoneBeta(
              "Open Connection Check for a paired Mac. Vetro encrypts the session on each of the routes listed there.",
              "Open the details of a paired Mac. The ways to your Mac are at the top, and Vetro encrypts the session on each of them.",
            ),
          ),
          illustratedStep(
            guideScreens.devices,
            `To end a device’s access, open Settings → Devices on the Mac and choose ${whileMacBeta("Revoke", "Remove")}.`,
          ),
        ],
      },
      { kind: "prose", heading: "Reporting a problem", runs: reportingRuns },
      {
        kind: "limits",
        runs: [
          text(
            "If the Mac has restarted, log in at the Mac before you connect. Vetro doesn't do that for you.",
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
    slug: selfBuildGuideSlug,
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
            "After you build both apps from the same revision, open Vetro for Mac and pair them on Wi-Fi. Open the details of the paired Mac in Vetro and check that it answers on Wi-Fi.",
          ),
        ],
      },
      {
        kind: "limits",
        runs: [
          text(
            `${phoneAppInStore} The code is open, and you can build the app yourself.`,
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
    updated: "2026-12-24",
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
            text(`. ${whilePhoneBeta("The iPhone and iPad app isn't on the App Store yet, so a build from source is how you run it today.", "The iPhone and iPad app is also on the App Store.")}`),
          ],
          illustratedStep(
            guideScreens.security,
            whilePhoneBeta(
              "Open Settings → Security in Vetro to turn on App Lock and choose when the app asks for Face ID. The connection is always end-to-end encrypted.",
              "Open Settings → Privacy in Vetro to choose what the app hides and when it asks for Face ID. The connection is end-to-end encrypted on every level.",
            ),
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
            `You can read the code and build it. ${lockScreenRule} The build steps are in the repository.`,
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
    updated: "2026-12-28",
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
            "Tap the Vetro button and choose Pointer. Tap with one finger to click, tap with two to right-click and slide two fingers to scroll. To move an item, hold until it locks, slide, then tap to drop it.",
          ),
          illustratedStep(
            guideScreens.keyboard,
            "Tap the Vetro button and choose iPhone Keyboard for text or emoji. The keyboard icon switches to Mac Keyboard. The globe switches back. Tap fn on the Mac keyboard for F1–F12, system actions, media keys and more symbols. With a physical keyboard connected, type directly.",
          ),
          illustratedStep(
            guideScreens.gestures,
            "Open Settings → Keyboard & Trackpad → Gestures for the full list. Use three- and four-finger swipes for Mac actions such as Mission Control where supported. If a swipe fails, check Gesture Shortcuts under Permissions on the Mac.",
          ),
          illustratedStep(
            guideScreens.toolbar,
            "Open Settings → Keyboard & Trackpad → Arrange Keys. Select the row you want, move keys with the arrows and choose a hold action. Vetro saves the layout on this device.",
          ),
        ],
      },
      {
        kind: "limits",
        runs: [
          text(
            `View-only shows the picture and ignores input. If the Mac has restarted, log in at the Mac before you connect. Vetro doesn't do that for you. ${phoneAppInStore}`,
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
    updated: "2026-12-24",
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
            "Check where it connects. Vetro uses your home Wi-Fi, built-in Tailscale or your own Cloudflare Tunnel. The details of a paired Mac show each way to reach it.",
          ),
          [
            text(
              `What you install. Vetro for Mac is a free download, and it needs ${fact.macNeeds}. ${phoneAppInStore} You can build it from source. There is no Vetro account.`,
            ),
          ],
          [
            text(
              `Privacy and source. Every frame and keystroke is encrypted on the Mac before it leaves, on every route. The code is MIT-licensed on GitHub. ${lockScreenRule}`,
            ),
          ],
          [
            text(
              "Price. Vetro for Mac is free. The iPhone and iPad app has one plan for all your Macs. Try everything for 3 days, then pay $24.99 a year or $49.99 once, in US dollars. The 3 free days come with the yearly plan.",
            ),
          ],
        ],
      },
      {
        kind: "limits",
        runs: [
          text(
            `The list above is the checklist, and the answers are Vetro's. Check them against the Mac you use, including whether it has ${fact.macNeeds}.`,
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
      "If Vetro will not connect, check Vetro for Mac, Screen Recording, Accessibility, the pairing code and the sign-in after a restart.",
    published: "2026-12-08",
    updated: "2026-12-24",
    blocks: [
      {
        kind: "answer",
        runs: [
          text(
            "A connection needs Vetro for Mac running with sharing on, Screen Recording allowed, and a current pairing. If the Mac has restarted, log in at the Mac before you connect. Vetro doesn't do that for you.",
          ),
        ],
      },
      {
        kind: "steps",
        items: [
          illustratedStep(
            guideScreens.hosting,
            "Open Vetro for Mac. Its first line says if a phone can connect. If not, a button gives the next step. If the Mac has restarted, log in at the Mac before you connect.",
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
            `${whilePhoneBeta("Open the details of the paired Mac in Vetro, then choose Connection Check. Check the Local Network row at home.", "Open the details of the paired Mac in Vetro. The ways to your Mac are at the top, and Check Again tests them. Check the Wi-Fi row at home.")} Away from home, confirm that both devices are signed in to the same Tailscale account and check the Tailscale row.`,
          ),
        ],
      },
      {
        kind: "limits",
        runs: [
          text(
            `These checks are the ones Vetro documents. Vetro does not sign in after a restart. ${lockScreenRule} If the virtual display is unavailable, Vetro stays on a physical display.`,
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

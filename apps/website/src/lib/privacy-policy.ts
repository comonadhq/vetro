import { link, text, type TextRun } from "@/lib/rich-text";
import { websiteAnalyticsNote } from "@/lib/page-copy";
import { site } from "@/lib/site";

export type PrivacyPolicySection = {
  readonly id: string;
  readonly heading: string;
  readonly paragraphs: readonly (readonly TextRun[])[];
  readonly bullets?: readonly (readonly TextRun[])[];
};

export const privacyPolicy = {
  path: "/privacy",
  title: "Privacy policy",
  documentTitle: "Privacy policy | Vetro for Mac",
  description:
    "How Vetro and Vetro for Mac handle device data, App Store requests, optional Tailscale and Cloudflare routes, updates, retention and deletion.",
  updated: "2026-12-14",
  lead:
    "Comonad Limited makes Vetro (for iPhone and iPad) and Vetro for Mac. Vetro uses no Vetro account, runs no Comonad relay servers, and includes no analytics, ads, or tracking code of our own.",
  sections: [
    {
      id: "what-stays-on-your-devices",
      heading: "What stays on your devices",
      paragraphs: [
        [
          text(
            "On your local Wi-Fi network, Vetro connects directly to your Mac without sending traffic through Comonad servers. Video, audio, input, clipboard sync, and file transfers are encrypted end to end on your devices with the Noise protocol.",
          ),
        ],
        [
          text(
            "Pairing keys, paired Mac records, and app preferences stay on your iPhone, iPad, and Mac. Voice dictation transcription runs on your device.",
          ),
        ],
      ],
    },
    {
      id: "third-party-services",
      heading: "Data sent to third-party services",
      paragraphs: [
        [
          text(
            "Vetro and Vetro for Mac contact third-party services for App Store prices and purchases, optional remote routes, on-device dictation language models, and Mac app updates.",
          ),
        ],
      ],
      bullets: [
        [
          text(
            "Built-in Tailscale node: on iPhone and iPad the default node name comes from your device model, on Mac it defaults to your Mac computer name, and both apps let you enter a custom node name. When you sign in to Tailscale inside Vetro or Vetro for Mac, the built-in Tailscale node sends that node name, IP addresses, and node keys to your own Tailscale account. Tailscale Inc. keeps and processes that data under your Tailscale account. Session traffic over Tailscale remains end-to-end encrypted with Noise.",
          ),
        ],
        [
          text(
            "Cloudflare Tunnel and Cloudflare Access: with Vetro Personal, you can use a named Cloudflare Tunnel and Cloudflare Access with your own Cloudflare account, or turn on a temporary Quick Tunnel without a Cloudflare account. Vetro sends the sign-in or tunnel connection data to Cloudflare, Inc. Session traffic remains end-to-end encrypted with Noise.",
          ),
        ],
        [
          text(
            "Apple App Store prices, entitlements, and purchases: when you open the Vetro Personal upgrade screen, check entitlements, restore purchases, or buy an upgrade, Vetro contacts Apple to load local prices and verify entitlements. Apple handles each Vetro Personal yearly subscription and one-time lifetime purchase through the App Store. Comonad Limited does not receive your payment card details or billing address.",
          ),
        ],
        [
          text(
            "On-device dictation language models: dictation transcription stays on your iPhone or iPad. If the speech model for your language is not yet installed, iOS downloads that model from Apple when you start dictation.",
          ),
        ],
        [
          text("Vetro for Mac updates and optional cloudflared download: Vetro for Mac automatically checks the "),
          link("HTTPS update feed", site.appcastUrl),
          text(
            " on this website for signed update archives hosted on GitHub, and also checks when you ask it to check for updates. If you turn on Cloudflare Tunnel with Vetro Personal, Vetro for Mac downloads the pinned cloudflared binary from GitHub. This website and GitHub receive standard HTTP request data, such as your IP address, to serve those files.",
          ),
        ],
      ],
    },
    {
      id: "website",
      heading: "This website",
      paragraphs: [[text(websiteAnalyticsNote)]],
    },
    {
      id: "retention",
      heading: "Data retention",
      paragraphs: [
        [
          text(
            "Comonad Limited does not store your remote session traffic, pairing keys, or device records on our servers.",
          ),
        ],
        [
          text(
            "Local preferences, pairing keys, paired Mac records, and saved Cloudflare credentials stay on your devices until you remove them. Signing out of Tailscale clears local tailnet state files, while keeping your saved pairings and local pairing keys. On iPhone and iPad, Keychain entries for paired Macs and saved Cloudflare Access credentials can survive app deletion unless you remove them first, and the local device identity key can remain in the Keychain even after you remove paired Macs and delete the app. On Mac, a manually configured tunnel stores both its tunnel token and a separate tunnel configuration entry (which can include allowed email addresses) in the macOS Keychain; both entries and the Mac identity key can remain in the macOS Keychain after you stop a tunnel, revoke devices, or remove app files.",
          ),
        ],
        [
          text(
            "Data held in your Tailscale account, your Cloudflare account, or your Apple account follows your settings and each provider's retention rules. Emails sent to Comonad Limited are kept only as long as needed to respond to your request.",
          ),
        ],
      ],
    },
    {
      id: "delete-data",
      heading: "How to delete your data",
      paragraphs: [
        [
          text(
            "You can remove your pairings, local settings, saved credentials, and third-party account records using the controls below, subject to the Keychain notes listed here:",
          ),
        ],
      ],
      bullets: [
        [
          text(
            "Tailscale node records: sign out of the tailnet in Vetro or Vetro for Mac to log out and delete local tailnet state files (saved pairings and local pairing keys stay on the device), and remove the node in your Tailscale admin console.",
          ),
        ],
        [
          text(
            "Cloudflare Access and Tunnel data: on iPhone or iPad, with Vetro Personal active and a paired Mac using a named tunnel, open Settings, then Cloudflare, tap Configure Cloudflare Access on that Mac's tunnel row, and tap Clear Saved Credentials. Removing a paired Mac under Settings, then Macs also clears its saved Cloudflare Access credentials when no other paired Mac shares that hostname. If credentials were saved during a pairing attempt that did not finish, or if Vetro Personal later ends, Settings does not list that entry or hides Configure Cloudflare Access; to clear that local Keychain entry on iPhone or iPad, open Pair Mac, tap Enter Details Instead, enter the named tunnel address (with cf://), tap Configure Cloudflare Access, and tap Clear Saved Credentials, and also revoke the Access session or service token in your Cloudflare dashboard. On Mac, open Settings, then Remote Access, and click Stop to end a Quick Tunnel, or click Sign Out to stop a named tunnel set up through Cloudflare sign-in and clear its saved Mac Keychain credentials. For a manually configured named tunnel, Stop ends the tunnel while leaving both the tunnel token and the separate tunnel configuration entry (which can include allowed email addresses) in the macOS Keychain, where you can remove both entries with Keychain Access. Delete named tunnels and revoke Cloudflare Access sessions or service tokens in your Cloudflare dashboard.",
          ),
        ],
        [
          text(
            "Paired devices and Keychain keys: in Vetro for Mac, open Settings, then Devices, and click Revoke for each paired device. On iPhone or iPad, remove each paired Mac inside Vetro under Settings, then Macs, and clear saved Cloudflare credentials before deleting the app, because iOS and iPadOS Keychain items can survive app deletion. The local device identity key on iPhone or iPad can remain in the iOS or iPadOS Keychain after you remove paired Macs and delete the app, and the Mac identity key can remain in the macOS Keychain until removed in Keychain Access.",
          ),
        ],
        [
          text(
            "Local app files and preferences: delete the Vetro app from your iPhone or iPad, or remove Vetro for Mac and its preferences and application support files from your Mac.",
          ),
        ],
      ],
    },
    {
      id: "contact",
      heading: "Contact",
      paragraphs: [
        [
          text("Vetro is made by "),
          link("Comonad Limited", site.comonadUrl),
          text(". For privacy questions or data enquiries, email "),
          link(site.securityEmail, `mailto:${site.securityEmail}`),
          text("."),
        ],
      ],
    },
  ] satisfies readonly PrivacyPolicySection[],
} as const;

import { site } from "@/lib/site";

export type Guide = {
  readonly slug: string;
  readonly title: string;
  readonly description: string;
  readonly paragraphs: readonly string[];
};

export const guides = [
  {
    slug: "control-mac-from-iphone",
    title: "How to control your Mac from your iPhone",
    description:
      "Vetro lets you see and control your Mac from iPhone or iPad. Vetro for Mac is a free download.",
    paragraphs: [
      "Vetro is remote control for your Mac from iPhone or iPad. Vetro for Mac is free. At home, the free tier is one paired Mac on your own network, with full controls on that Mac.",
      "Download Vetro for Mac from this site. It needs macOS 26 or later. Then open Vetro for iPhone and iPad and pair it with the Mac, by QR code or by typing the details.",
      "While a session is active, a sharing badge shows on the Mac. You can revoke a paired device from the Mac menu.",
      "Reaching the Mac when you are not on that network is Vetro Personal. That uses your Tailscale network, or a Cloudflare Tunnel you run yourself. The install and pairing steps are the same.",
      "This site does not offer a download of Vetro for iPhone and iPad. Official builds use StoreKit 2. The app is in the same open-source repository as Vetro for Mac.",
    ],
  },
  {
    slug: "use-mac-from-another-room",
    title: "Use your Mac from another room",
    description:
      "On your own network, the free tier is one paired Mac, with full controls, and no port opened on your router.",
    paragraphs: [
      "At home, open Vetro for iPhone and iPad and use the Mac from the sofa or another room. The free tier is one paired Mac on your own network, with full controls on that Mac.",
      "You do not open a port on your router. The phone or iPad finds the Mac on your Wi-Fi. The session stays on that network.",
      "Vetro for Mac asks for Screen Recording and Accessibility. Those are ordinary Mac permissions. If Accessibility is missing, the session stays view-only: you see the screen, and input is rejected.",
      "Pair by QR code, or by typing the details. A sharing badge stays on the Mac while the session is active.",
    ],
  },
  {
    slug: "use-mac-when-away",
    title: "Reach your Mac when you are not at home",
    description:
      "Vetro Personal uses your Tailscale network or a Cloudflare Tunnel you run yourself. A Quick Tunnel stays off until you opt in.",
    paragraphs: [
      "The free tier stays on your own network. To reach the Mac when you are not on that network, Vetro Personal uses your Tailscale network, or a Cloudflare Tunnel you run yourself.",
      "Personal is $24.99 a year or $49.99 once. Those are the fallback prices in Vetro for iPhone and iPad. Official builds bill on the device with StoreKit 2. Personal also includes unlimited Macs and Device Groups, which are collections of paired Macs you name yourself.",
      "A Quick Tunnel is an opt-in Cloudflare Tunnel. It stays off until you turn it on, pairing through it needs approval on the Mac, and it expires when idle. A named tunnel is the one you configure yourself.",
      "A Comonad-hosted relay is specified for later and is not in this beta. Vetro for Mac stays free.",
    ],
  },
  {
    slug: "install-vetro-on-mac",
    title: "Install Vetro on a Mac",
    description:
      "Download Vetro for Mac, or use the Homebrew cask. It needs macOS 26, and tagged releases are notarised.",
    paragraphs: [
      `Download Vetro for Mac. The current public pre-release is ${site.version}, about ${site.dmgSize}. It needs macOS 26 or later. Tagged releases are notarised.`,
      `Or install with Homebrew: ${site.brewCommand}`,
      "Vetro for Mac checks for updates through a signed Sparkle feed.",
      "Allow Screen Recording. If you want to control the Mac, not only view it, allow Accessibility as well. Missing Accessibility permission forces view-only.",
      "Then pair Vetro for iPhone and iPad with the Mac. This site does not offer that app as a download. Official builds use StoreKit 2, and the app is in the same repository.",
    ],
  },
  {
    slug: "pair-iphone-and-mac",
    title: "Pair your iPhone or iPad with your Mac",
    description:
      "Pair by QR code or by typing the details. Manual pairing asks for a 6-digit code, and the ticket expires after two minutes.",
    paragraphs: [
      "Pairing binds Vetro for iPhone and iPad to Vetro for Mac. You can scan a QR code, or type the details.",
      "Pairing exchanges static X25519 keys and a one-time 256-bit pre-shared key. Manual pairing asks you to confirm a 6-digit SAS. A pairing ticket expires after two minutes.",
      "An unknown client key fails the first handshake message, and the Mac keeps no state for that attempt.",
      "A sharing badge shows on the Mac while a session is active. You can revoke a paired device from the Mac menu.",
      "You can lock Vetro for iPhone and iPad with Face ID, so the desktop stays hidden until you unlock it.",
    ],
  },
  {
    slug: "vetro-display-and-windows",
    title: "Choose a display, follow a window, or use a Mac with no screen",
    description:
      "Switch displays, follow one window, or open a virtual display on a Mac with no screen attached.",
    paragraphs: [
      "You can pick which attached display the session shows. Switching display closes input first, then opens it on the new screen.",
      "Focus Window follows a single window and maps the pointer into it. If that window moves, resizes, or closes, or the switch fails, the Mac lets go of held clicks and keys instead of hitting whatever is underneath.",
      "If the Mac has no screen attached, it can open a sharp virtual display sized to the phone or iPad, with a 16:10 Retina mode. That is Vetro Display. If that option is not available, Vetro stays on a physical display.",
    ],
  },
  {
    slug: "how-vetro-encryption-works",
    title: "How Vetro keeps a session private",
    description:
      "The session is encrypted on the Mac before it leaves, including through a Cloudflare Tunnel. Vetro does not bypass the Lock Screen.",
    paragraphs: [
      "What you see and type is encrypted on the Mac before it leaves. That is true on your home network, on Tailscale, and through a Cloudflare Tunnel. A sharing badge shows on the Mac while a session is active. View-only keeps the picture and rejects input. You can revoke a paired device from the Mac menu.",
      "A Cloudflare Tunnel terminates ordinary TLS at the edge. Vetro does not treat that hop as the security boundary. The edge does not receive the display or the input in the clear. If you turn on Cloudflare Access, the Mac checks the Access token before the WebSocket upgrade.",
      "Vetro asks for Screen Recording and Accessibility. It does not bypass the Lock Screen, Secure Input fields, or FileVault.",
      "Each session runs Noise_IKpsk2_25519_ChaChaPoly_SHA256 on Apple CryptoKit, including loopback on the Mac. Outer TLS or WireGuard is additional. It is not the layer the session trusts. The core that encrypts the frames has no third-party crypto dependency.",
      "Replayed frames are rejected, and the session refuses to encrypt once its nonce counter would wrap.",
      `Report a vulnerability to ${site.securityEmail}, or through GitHub Security Advisories. Do not open a public issue for that. Reports are acknowledged within 48 hours. Disclosure waits until a fix is available.`,
    ],
  },
  {
    slug: "build-vetro-yourself",
    title: "Build Vetro yourself",
    description: "Vetro is MIT-licensed. The steps for building it yourself live in the repository.",
    paragraphs: [
      "Vetro is MIT-licensed. You can use, modify, and redistribute the source. Copyright 2026 Comonad Limited.",
      "CryptoNoise, CoreProtocol, RateControl, and TransportCore are pure Swift 6. CryptoNoise implements Noise on Apple CryptoKit, checks official test vectors, and the repository fuzzes the parsers.",
      "The steps for building Vetro yourself are in the self-building guide in the repository. This page does not repeat them.",
    ],
  },
] as const satisfies readonly Guide[];

export function guideBySlug(slug: string) {
  return guides.find((guide) => guide.slug === slug);
}

export function guidePath(slug: string) {
  return `/guides/${slug}`;
}

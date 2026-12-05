export const site = {
  name: "Vetro",
  url: "https://vetro.comonad.co.uk",
  version: "0.2.0-beta.2",
  title: "Vetro — Encrypted remote control for your Mac",
  pitch: "End-to-end encrypted remote control for your Mac.",
  description:
    "Open-source remote control for macOS from iPhone and iPad, over your LAN, Tailscale, or a Cloudflare Tunnel you run yourself. The Mac host is free.",
  githubUrl: "https://github.com/comonadhq/vetro",
  releaseUrl: "https://github.com/comonadhq/vetro/releases/tag/v0.2.0-beta.2",
  dmgUrl:
    "https://github.com/comonadhq/vetro/releases/download/v0.2.0-beta.2/VetroHost-0.2.0-beta.2.dmg",
  dmgName: "VetroHost-0.2.0-beta.2.dmg",
  brewCommand: "brew install --cask comonadhq/tap/vetro-host@beta",
  appcastUrl: "https://github.com/comonadhq/vetro/releases/download/appcast/appcast.xml",
  selfBuildUrl: "https://github.com/comonadhq/vetro/blob/main/docs/self-building.md",
  securityUrl: "https://github.com/comonadhq/vetro/blob/main/SECURITY.md",
  licenseUrl: "https://github.com/comonadhq/vetro/blob/main/LICENSE",
  advisoriesUrl: "https://github.com/comonadhq/vetro/security/advisories/new",
  comonadUrl: "https://comonad.co.uk",
  securityEmail: "security@comonad.co.uk",
} as const;

export const routes = [
  {
    index: "01",
    name: "Local network",
    transport: "Direct QUIC",
    body: "The iPhone or iPad finds the Mac with Bonjour. The session runs QUIC on the network you are already on. The host does not open an inbound router port.",
  },
  {
    index: "02",
    name: "Tailscale",
    transport: "Direct QUIC",
    body: "Off that network, both devices use your Tailscale mesh. The host can accept any peer, or pin peers to specific logins or tags through the Tailscale local API.",
  },
  {
    index: "03",
    name: "Cloudflare Tunnel",
    transport: "Dual-WSS",
    body: "You run cloudflared. Input and video use two loopback WebSocket lanes, /v1/ws/control and /v1/ws/media, so a click is not stuck behind a video frame. The host can require a Cloudflare Access token before the upgrade.",
  },
] as const;

export const securityPoints = [
  {
    title: "Noise on every path",
    body: "Each session runs Noise_IKpsk2_25519_ChaChaPoly_SHA256 on Apple CryptoKit. That includes the local network, Tailscale, a Cloudflare Tunnel, and loopback on the Mac. Outer TLS or WireGuard is additional. It is not the layer the session trusts.",
  },
  {
    title: "Pairing, then nothing else",
    body: "Pairing exchanges static X25519 keys and a one-time 256-bit pre-shared key, by QR code or by typing the details. Manual pairing asks you to confirm a 6-digit SAS. A pairing ticket expires after two minutes. An unknown client key fails the first handshake message, and the host retains no state for that attempt.",
  },
  {
    title: "Visible, and revocable",
    body: "An active session shows a sharing badge on the Mac. View-only keeps the picture and rejects input. If Accessibility permission is missing, view-only is forced. You can revoke a paired device from the host menu.",
  },
  {
    title: "macOS boundaries stay in place",
    body: "Vetro asks for Screen Recording and Accessibility. It does not bypass the Lock Screen, Secure Input fields, or FileVault. Replayed frames are rejected, and the session refuses to encrypt once its nonce counter would wrap.",
  },
] as const;

export const features = [
  {
    title: "Ordered failover",
    body: "The client tries the local network, then Tailscale, then Cloudflare Tunnel. A network change resets the wait and starts again at the front of that list.",
  },
  {
    title: "Vetro Display",
    body: "A headless Mac can open a HiDPI virtual display sized to the phone or iPad, with a 16:10 Retina mode. If the private display API is missing, the host stays on a physical display.",
  },
  {
    title: "Focus Window",
    body: "Capture one window and map the pointer into it. If that window moves, resizes, or closes, or the switch fails, the host releases held input instead of clicking whatever is underneath.",
  },
  {
    title: "Display switcher",
    body: "Pick which attached display the session shows. Switching target closes the input gate first, then opens it on the new surface.",
  },
  {
    title: "Predicted cursor",
    body: "The client draws the pointer locally, ahead of the decoded frame, so it tracks your hand while the picture catches up. Pinch to zoom, or step from 1× to 8×.",
  },
  {
    title: "Trackpad and Mac keyboard",
    body: "Drive the Mac with an on-screen trackpad or a Mac keyboard layout on the phone or iPad. The same session carries both.",
  },
  {
    title: "Face ID lock",
    body: "Lock the client so desktop frames stay hidden until Face ID unlocks them.",
  },
  {
    title: "Signed host updates",
    body: "Vetro Host checks an Ed25519-signed Sparkle appcast. Tagged releases are notarized. Install the current beta with Homebrew or the disk image.",
  },
] as const;

export const plans = [
  {
    name: "Free",
    price: "Host included",
    body: "One paired Mac on the local network, with full controls on that Mac. The macOS host is free in every distribution.",
  },
  {
    name: "Personal",
    price: "$24.99 / year or $49.99 once",
    body: "Unlimited Macs, Device Groups, Tailscale, and a Cloudflare Tunnel you run yourself. Official iOS and iPadOS builds bill on device with StoreKit 2.",
  },
  {
    name: "Self-build",
    price: "MIT source",
    body: "Compile with billing disabled. Local network, Tailscale, and your own tunnel stay unlocked, with no StoreKit prompts. A Comonad-hosted relay is not part of this beta.",
  },
] as const;

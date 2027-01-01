import { whileMacBeta, whilePhoneBeta } from "@/lib/release-copy";
import { link, text, type TextRun } from "@/lib/rich-text";
import { site } from "@/lib/site";

export const setUpMac = whileMacBeta(
  "confirm the short setup and allow Screen Recording and Accessibility",
  "follow its setup, which explains Screen Recording and Accessibility",
);

export const nextConnection =
  "After the setup, a paired phone can connect while Vetro for Mac is open, until you stop sharing.";

const phoneAppPlace = `iPhone and iPad app ${whilePhoneBeta("isn't on the App Store yet", "is on the App Store")}.`;

export const phoneAppInStore = `The ${phoneAppPlace}`;

export const phoneAppStage = `${whileMacBeta("This is a public beta, and the", "The")} ${phoneAppPlace}`;

export const planBeforeFirstSession =
  `With no plan yet, Vetro first shows the plan. The yearly plan starts with 3 free days. ${whilePhoneBeta("Then tap your Mac to connect.", "Your Mac then opens by itself.")}`;

export const lockScreenRule =
  "Vetro does not bypass the Lock Screen, Secure Input or FileVault. If you let your iPhone unlock the Mac, which is off at the start, the Mac keeps your login password in its Keychain, and a paired iPhone can unlock it after Face ID or Touch ID. You can turn this check off in Vetro on that iPhone.";

export const encryptionRuns: readonly TextRun[] = [
  text(
    "Pairing uses Noise_IKpsk2_25519_ChaChaPoly_SHA256. Once a Mac is paired, the next connection uses Noise_IK_25519_ChaChaPoly_SHA256. They run on Apple CryptoKit. Every route uses them, including a connection on the Mac itself. Outer TLS or WireGuard is extra, and the session doesn't trust it. Pairing exchanges static X25519 keys and a one-time 256-bit pre-shared key. An unknown phone fails the first handshake message, and the Mac keeps no state for that attempt. Replayed frames are rejected, and encryption stops before the nonce counter would wrap.",
  ),
];

export const routeRuns: readonly TextRun[] = [
  text(
    "On your Wi-Fi, Bonjour finds the Mac and the session runs over QUIC. For Tailscale, sign in on the Mac under Settings, then Remote Access, and finish in the browser. The QR code pairs the iPhone or iPad with the Mac. The phone or iPad signs in to the same Tailscale account on its own. You don't install the Tailscale app. ",
  ),
  text(
    "Cloudflare Tunnel: Vetro fetches a pinned copy of Cloudflare's tunnel tool, so you don't have to install it. Input and video use two separate lanes, /v1/ws/control and /v1/ws/media, so a click doesn't queue behind a video frame. The Mac can require a Cloudflare Access token before it accepts the connection. A Quick Tunnel stays off until you turn it on, needs approval on the Mac, and closes when idle.",
  ),
];

export const reportingRuns: readonly TextRun[] = [
  text("Email "),
  link(site.securityEmail, `mailto:${site.securityEmail}`),
  text(", or open a private "),
  link("GitHub Security Advisory", site.advisoriesUrl),
  text(
    ". Don't file a public issue for a vulnerability. Reports get a reply within 48 hours, and details stay private until a fix is out.",
  ),
];

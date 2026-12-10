const macBuildVersion = "1.0.0-beta.4";
const releasesUrl = "https://github.com/comonadhq/vetro/releases";

export const site = {
  name: "Vetro",
  productName: "Vetro for Mac",
  url: "https://vetro.comonad.co.uk",
  version: macBuildVersion,
  title: "Remote control your Mac from iPhone or iPad | Vetro for Mac",
  h1: "Control your Mac from anywhere, with your iPhone or iPad",
  description:
    "Vetro for Mac is free remote control from iPhone or iPad, at home or from anywhere, over Wi-Fi, Tailscale or a Cloudflare Tunnel. Encrypted, open source.",
  githubUrl: "https://github.com/comonadhq/vetro",
  releaseUrl: `${releasesUrl}/tag/v${macBuildVersion}`,
  dmgUrl: `${releasesUrl}/download/v${macBuildVersion}/VetroHost-${macBuildVersion}.dmg`,
  brewCommand: "brew install --cask comonadhq/tap/vetro-host@beta",
  appcastUrl: `${releasesUrl}/download/appcast/appcast.xml`,
  selfBuildUrl: "https://github.com/comonadhq/vetro/blob/main/docs/self-building.md",
  securityUrl: "https://github.com/comonadhq/vetro/blob/main/SECURITY.md",
  licenseUrl: "https://github.com/comonadhq/vetro/blob/main/LICENSE",
  advisoriesUrl: "https://github.com/comonadhq/vetro/security/advisories/new",
  comonadUrl: "https://comonad.co.uk",
  securityEmail: "security@comonad.co.uk",
  homeUpdated: "2026-12-10",
  appStoreName: "Vetro: Mac Remote Control",
  entityDefinition:
    "Vetro is an open-source remote control for macOS by Comonad Limited. Vetro for Mac runs on the Mac, and the Vetro app on iPhone and iPad shows the Mac's screen with a Mac trackpad, keyboard and touch controls. It connects over home Wi-Fi, over Tailscale built into the app, or, with Vetro Personal, through a Cloudflare Tunnel, and every frame and keystroke is end-to-end encrypted on the Mac with the Noise protocol. Vetro for Mac is free for one Mac; Vetro Personal adds more Macs and tunnels.",
} as const;

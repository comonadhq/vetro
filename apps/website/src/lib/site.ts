export const site = {
  name: "Vetro",
  productName: "Vetro for Mac",
  url: "https://vetro.comonad.co.uk",
  version: "0.2.0-beta.2",
  title: "Remote control your Mac from iPhone or iPad | Vetro for Mac",
  h1: "Control your Mac from anywhere, with your iPhone or iPad",
  description:
    "Vetro for Mac is free remote control from iPhone or iPad, at home or from anywhere, over Wi-Fi, Tailscale or a Cloudflare Tunnel. Encrypted, open source.",
  githubUrl: "https://github.com/comonadhq/vetro",
  releaseUrl: "https://github.com/comonadhq/vetro/releases/tag/v0.2.0-beta.2",
  dmgUrl:
    "https://github.com/comonadhq/vetro/releases/download/v0.2.0-beta.2/VetroHost-0.2.0-beta.2.dmg",
  brewCommand: "brew install --cask comonadhq/tap/vetro-host@beta",
  appcastUrl: "https://github.com/comonadhq/vetro/releases/download/appcast/appcast.xml",
  selfBuildUrl: "https://github.com/comonadhq/vetro/blob/main/docs/self-building.md",
  securityUrl: "https://github.com/comonadhq/vetro/blob/main/SECURITY.md",
  licenseUrl: "https://github.com/comonadhq/vetro/blob/main/LICENSE",
  advisoriesUrl: "https://github.com/comonadhq/vetro/security/advisories/new",
  comonadUrl: "https://comonad.co.uk",
  securityEmail: "security@comonad.co.uk",
} as const;

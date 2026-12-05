export const site = {
  name: "Vetro",
  url: "https://vetro.comonad.co.uk",
  version: "0.2.0-beta.2",
  title: "Vetro — Your Mac, from your iPhone or iPad",
  pitch: "Your Mac, from the sofa or the other room.",
  description:
    "See and control your Mac from iPhone or iPad. Vetro for Mac is free. At home it uses your Wi-Fi. Vetro Personal reaches the Mac over Tailscale or a Cloudflare Tunnel you run yourself.",
  dmgSize: "5.2 MB",
  hostDiskNote: "This download is the Vetro Host disk image.",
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

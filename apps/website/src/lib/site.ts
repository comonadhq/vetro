const macBuildVersion = "1.0.0-beta.5";
const releasesUrl = "https://github.com/comonadhq/vetro/releases";
const siteUrl = "https://vetro.comonad.co.uk";

export const site = {
  name: "Vetro",
  productName: "Vetro for Mac",
  url: siteUrl,
  version: macBuildVersion,
  title: "Open-source Mac remote control for iPhone and iPad | Vetro",
  h1: "Open-source Mac remote for iPhone and iPad",
  description:
    "Vetro is open-source remote control for your Mac, built for iPhone and iPad. Read the code, build the apps yourself. End-to-end encrypted. One Mac is free.",
  githubUrl: "https://github.com/comonadhq/vetro",
  releaseUrl: `${releasesUrl}/tag/v${macBuildVersion}`,
  dmgUrl: `${releasesUrl}/download/v${macBuildVersion}/VetroHost-${macBuildVersion}.dmg`,
  brewCommand: "brew install --cask comonadhq/tap/vetro-host@beta",
  appcastUrl: `${siteUrl}/appcast.xml`,
  selfBuildUrl: "https://github.com/comonadhq/vetro/blob/main/docs/self-building.md",
  securityUrl: "https://github.com/comonadhq/vetro/blob/main/SECURITY.md",
  licenseUrl: "https://github.com/comonadhq/vetro/blob/main/LICENSE",
  advisoriesUrl: "https://github.com/comonadhq/vetro/security/advisories/new",
  comonadUrl: "https://comonad.co.uk",
  securityEmail: "security@comonad.co.uk",
  homeUpdated: "2026-12-12",
  appStoreName: "Vetro: Open-Source Mac Remote",
  appStoreSubtitle: "Open-source remote for Mac",
  entityDefinition:
    "Vetro is open-source remote control for macOS, made by Comonad Limited. Install Vetro for Mac on the Mac you want to reach, and use the Vetro app on an iPhone or iPad to see it and control it.",
} as const;

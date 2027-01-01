const releasesUrl = "https://github.com/comonadhq/vetro/releases";
const siteUrl = "https://vetro.comonad.co.uk";

export const site = {
  name: "Vetro",
  productName: "Vetro for Mac",
  url: siteUrl,
  title: "Open-source Mac remote: approve requests from iPhone | Vetro",
  h1: "Your Mac asks. You decide from your iPhone.",
  description:
    "Open-source Mac remote for iPhone and iPad. Approve requests while away, ask by voice at your Mac. $24.99 a year with 3 free days, or $49.99 once.",
  githubUrl: "https://github.com/comonadhq/vetro",
  releasesUrl,
  downloadPath: "/download/vetro-for-mac.dmg",
  appcastUrl: `${siteUrl}/appcast.xml`,
  selfBuildUrl: "https://github.com/comonadhq/vetro/blob/main/docs/self-building.md",
  securityUrl: "https://github.com/comonadhq/vetro/blob/main/SECURITY.md",
  licenseUrl: "https://github.com/comonadhq/vetro/blob/main/LICENSE",
  advisoriesUrl: "https://github.com/comonadhq/vetro/security/advisories/new",
  comonadUrl: "https://comonad.co.uk",
  securityEmail: "security@comonad.co.uk",
  supportEmail: "security@comonad.co.uk",
  homeUpdated: "2026-12-25",
  appStoreName: "Vetro: Open-Source Mac Remote",
  minimumIOS: 27,
  appStoreSubtitle: "Open-source remote for Mac",
  entityDefinition:
    "Vetro is open-source remote control for macOS, made by Comonad Limited. Install Vetro for Mac on the Mac you want to reach, and use the Vetro app on an iPhone or iPad to see it and control it.",
} as const;

export function releasePageUrl(version: string): string {
  return `${releasesUrl}/tag/v${version}`;
}

export function dmgUrl(version: string): string {
  return `${releasesUrl}/download/v${version}/VetroHost-${version}.dmg`;
}

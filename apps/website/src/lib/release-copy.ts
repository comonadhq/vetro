import type { GuideScreen } from "@/lib/guide-screens";
import { guideStep, type Guide, type GuideBlock, type GuideStep } from "@/lib/guide-types";
import type { MacRelease } from "@/lib/mac-release";
import { phoneRelease, type PhoneRelease } from "@/lib/phone-release";
import type { TextRun } from "@/lib/rich-text";
import { site } from "@/lib/site";

const facts = ["macRelease", "macNeeds", "phoneNeeds", "systems", "brewCommand"] as const;

type Fact = (typeof facts)[number];

export const fact = {
  macRelease: "{macRelease}",
  macNeeds: "{macNeeds}",
  phoneNeeds: "{phoneNeeds}",
  systems: "{systems}",
  brewCommand: "{brewCommand}",
} as const satisfies Record<Fact, string>;

const FIRST_MACOS_WITHOUT_INTEL = 27;
const apps = ["mac", "phone"] as const;

export type App = (typeof apps)[number];

const choicePattern: Record<App, RegExp> = {
  mac: /\{whileMacBeta\|([^|{}]*)\|([^|{}]*)\}/g,
  phone: /\{whilePhoneBeta\|([^|{}]*)\|([^|{}]*)\}/g,
};

export function whileMacBeta(text: string, after: string): string {
  return `{whileMacBeta|${text}|${after}}`;
}

export function whilePhoneBeta(text: string, after: string): string {
  return `{whilePhoneBeta|${text}|${after}}`;
}

function isInBeta(release: MacRelease, phone: PhoneRelease): Record<App, boolean> {
  return { mac: release.isBeta, phone: phone === "beta" };
}

function factValues({ version, isBeta, minimumMacOS }: MacRelease): Record<Fact, string> {
  const chips = minimumMacOS < FIRST_MACOS_WITHOUT_INTEL ? "Apple silicon or Intel" : "Apple silicon";
  return {
    macRelease: isBeta ? `${version} (public beta)` : version,
    macNeeds: `macOS ${minimumMacOS} or later, on ${chips}`,
    phoneNeeds: `iOS ${site.minimumIOS} or iPadOS ${site.minimumIOS} or later`,
    systems: `macOS ${minimumMacOS} and iOS ${site.minimumIOS}`,
    brewCommand: `brew install --cask comonadhq/tap/vetro-host${isBeta ? "@beta" : ""}`,
  };
}

export function releaseText(value: string, release: MacRelease, phone: PhoneRelease = phoneRelease): string {
  const values = factValues(release);
  const inBeta = isInBeta(release, phone);
  const filled = facts.reduce((text, name) => text.replaceAll(fact[name], values[name]), value);
  return apps.reduce(
    (text, app) =>
      text.replaceAll(choicePattern[app], (_mark: string, beta: string, after: string) => (inBeta[app] ? beta : after)),
    filled,
  );
}

export function releaseRuns(
  runs: readonly TextRun[],
  release: MacRelease,
  phone: PhoneRelease = phoneRelease,
): readonly TextRun[] {
  return runs.map((run) => ({ ...run, text: releaseText(run.text, release, phone) }));
}

function fitsOfferedApp({ newIn }: GuideScreen, release: MacRelease, phone: PhoneRelease): boolean {
  return newIn === undefined || !isInBeta(release, phone)[newIn];
}

function releaseStep({ runs, screen }: GuideStep, release: MacRelease, phone: PhoneRelease): GuideStep {
  return {
    runs: releaseRuns(runs, release, phone),
    screen: screen && fitsOfferedApp(screen, release, phone) ? screen : undefined,
  };
}

function releaseBlock(block: GuideBlock, release: MacRelease, phone: PhoneRelease): GuideBlock {
  switch (block.kind) {
    case "answer":
    case "prose":
    case "limits":
      return { ...block, runs: releaseRuns(block.runs, release, phone) };
    case "steps":
      return { ...block, items: block.items.map((item) => releaseStep(guideStep(item), release, phone)) };
    case "next":
      return block;
    default: {
      const exhaustive: never = block;
      return exhaustive;
    }
  }
}

export function releaseGuide(guide: Guide, release: MacRelease, phone: PhoneRelease = phoneRelease): Guide {
  return { ...guide, blocks: guide.blocks.map((block) => releaseBlock(block, release, phone)) };
}

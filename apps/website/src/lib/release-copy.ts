import type { Guide, GuideBlock } from "@/lib/guide-types";
import type { MacRelease } from "@/lib/mac-release";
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
const CHOICE_PATTERN = /\{(since27|whileBeta)\|([^|{}]*)\|([^|{}]*)\}/g;

export function since27(text: string, before: string): string {
  return `{since27|${text}|${before}}`;
}

export function whileBeta(text: string, after: string): string {
  return `{whileBeta|${text}|${after}}`;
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

export function releaseText(value: string, release: MacRelease): string {
  const values = factValues(release);
  const filled = facts.reduce((text, name) => text.replaceAll(fact[name], values[name]), value);
  return filled.replaceAll(CHOICE_PATTERN, (_mark: string, kind: string, first: string, second: string) => {
    const usesFirst = kind === "whileBeta" ? release.isBeta : release.minimumMacOS >= FIRST_MACOS_WITHOUT_INTEL;
    return usesFirst ? first : second;
  });
}

export function releaseRuns(runs: readonly TextRun[], release: MacRelease): readonly TextRun[] {
  return runs.map((run) => ({ ...run, text: releaseText(run.text, release) }));
}

function releaseBlock(block: GuideBlock, release: MacRelease): GuideBlock {
  switch (block.kind) {
    case "answer":
    case "prose":
    case "limits":
      return { ...block, runs: releaseRuns(block.runs, release) };
    case "steps":
      return {
        ...block,
        items: block.items.map((item) =>
          "runs" in item ? { ...item, runs: releaseRuns(item.runs, release) } : releaseRuns(item, release),
        ),
      };
    case "next":
      return block;
    default: {
      const exhaustive: never = block;
      return exhaustive;
    }
  }
}

export function releaseGuide(guide: Guide, release: MacRelease): Guide {
  return { ...guide, blocks: guide.blocks.map((block) => releaseBlock(block, release)) };
}

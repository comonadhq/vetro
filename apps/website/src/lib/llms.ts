import { faqAnswerText, faqs } from "@/lib/faq";
import {
  guideLimitsHeading,
  guidePath,
  guideStepsHeading,
  guides,
  type Guide,
  type GuideBlock,
} from "@/lib/guides";
import { guideStep } from "@/lib/guide-types";
import { websiteAnalyticsNote } from "@/lib/page-copy";
import { plainText } from "@/lib/rich-text";
import { site } from "@/lib/site";
import { lockScreenRule } from "@/lib/technical-copy";

function blockText(block: GuideBlock): string {
  switch (block.kind) {
    case "answer":
    case "limits":
    case "prose":
      return plainText(block.runs);
    case "steps":
      return block.items.map((item, index) => {
        const { runs, screen } = guideStep(item);
        const instruction = `${index + 1}. ${plainText(runs)}`;
        return screen ? `${instruction}\n   ${screen.caption}` : instruction;
      }).join("\n");
    case "next":
      return block.links.map((item) => item.label).join("\n");
    default: {
      const exhaustive: never = block;
      return exhaustive;
    }
  }
}

function blockHeading(guide: Guide, block: GuideBlock): string | undefined {
  switch (block.kind) {
    case "answer":
      return undefined;
    case "prose":
      return block.heading;
    case "steps":
      return block.heading ?? guideStepsHeading(guide.slug);
    case "limits":
      return guideLimitsHeading(guide.slug);
    case "next":
      return "Related guides";
    default: {
      const exhaustive: never = block;
      return exhaustive;
    }
  }
}

export function llmsTxt(): string {
  const guideLines = guides.map(
    (guide) => `- [${guide.title}](${site.url}${guidePath(guide.slug)}): ${guide.description}`,
  );
  return [
    "# Vetro",
    "",
    `> ${site.entityDefinition}`,
    "",
    "Key facts:",
    `- Name: Vetro for Mac on the Mac. The iPhone and iPad app will be listed as ${site.appStoreName}. Subtitle: ${site.appStoreSubtitle}. It isn't on the App Store yet.`,
    "- Maker: Comonad Limited. Licence: MIT.",
    `- Source: ${site.githubUrl}`,
    `- Price: Vetro for Mac is free. The iPhone and iPad app has one plan for all your Macs. 3 free days, then $24.99 a year, or $49.99 once, in US dollars. No Vetro account.`,
    `- Security: every frame and keystroke is encrypted on the Mac with the Noise protocol before it leaves, on every route. ${lockScreenRule}`,
    `- Requirements: macOS 26 or later on Apple silicon or Intel. iOS 26 or iPadOS 26 or later. Current Mac download: ${site.version}.`,
    `- Website: ${websiteAnalyticsNote}`,
    "",
    "## Guides",
    "",
    ...guideLines,
    "",
    "## Project",
    "",
    `- [Home page](${site.url}/)`,
    `- [Source code on GitHub](${site.githubUrl})`,
    `- [Releases and downloads](${site.releaseUrl})`,
    `- [Security policy](${site.securityUrl})`,
    `- [Privacy policy](${site.url}/privacy)`,
    `- [Licence (MIT)](${site.licenseUrl})`,
    "",
    "## Optional",
    "",
    `- [Full text for language models](${site.url}/llms-full.txt)`,
    "",
  ].join("\n");
}

export function llmsFullTxt(): string {
  const guideSections = guides.map((guide) => {
    const blocks = guide.blocks.map((block) => {
      const heading = blockHeading(guide, block);
      const body = blockText(block);
      return heading ? `## ${heading}\n\n${body}` : body;
    });
    return [`# ${guide.title}`, "", guide.description, "", ...blocks].join("\n\n");
  });
  const faqSection = faqs.map((item) => `## ${item.question}\n\n${faqAnswerText(item)}`).join("\n\n");
  return [llmsTxt(), "", "# Full guide text", "", ...guideSections, "", "# FAQ", "", faqSection, ""].join("\n");
}

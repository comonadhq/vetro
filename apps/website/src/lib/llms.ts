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
import type { MacRelease } from "@/lib/mac-release";
import { websiteAnalyticsNote } from "@/lib/page-copy";
import { phoneRelease, type PhoneRelease } from "@/lib/phone-release";
import { fact, releaseGuide, releaseText, whilePhoneBeta } from "@/lib/release-copy";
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

export function llmsTxt(release: MacRelease, phone: PhoneRelease = phoneRelease): string {
  const guideLines = guides.map(
    (guide) => `- [${guide.title}](${site.url}${guidePath(guide.slug)}): ${guide.description}`,
  );
  const lines = [
    "# Vetro",
    "",
    `> ${site.entityDefinition}`,
    "",
    "Key facts:",
    `- Name: Vetro for Mac on the Mac. The iPhone and iPad app ${whilePhoneBeta("will be listed", "is on the App Store")} as ${site.appStoreName}. Subtitle: ${site.appStoreSubtitle}.${whilePhoneBeta(" It isn't on the App Store yet.", "")}`,
    "- Maker: Comonad Limited. Licence: MIT.",
    `- Source: ${site.githubUrl}`,
    `- Price: Vetro for Mac is free. The iPhone and iPad app has one plan for all your Macs. $24.99 a year with 3 free days for new subscribers, or $49.99 once, in US dollars. No Vetro account.`,
    `- Security: every frame and keystroke is encrypted on the Mac with the Noise protocol before it leaves, on every route. ${lockScreenRule}`,
    `- Requirements: ${fact.macNeeds}. ${fact.phoneNeeds}. Current Mac download: ${fact.macRelease}.`,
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
    `- [Download for Mac](${site.url}${site.downloadPath})`,
    `- [What's new in each version](${site.url}/changelog)`,
    `- [Releases](${site.releasesUrl})`,
    `- [Security policy](${site.securityUrl})`,
    `- [Help and contact](${site.url}/support)`,
    `- [Privacy policy](${site.url}/privacy)`,
    `- [Terms of Use](${site.url}/terms)`,
    `- [Licence (MIT)](${site.licenseUrl})`,
    "",
    "## Optional",
    "",
    `- [Full text for language models](${site.url}/llms-full.txt)`,
    "",
  ];
  return releaseText(lines.join("\n"), release, phone);
}

export function llmsFullTxt(release: MacRelease, phone: PhoneRelease = phoneRelease): string {
  const guideSections = guides.map((source) => {
    const guide = releaseGuide(source, release, phone);
    const blocks = guide.blocks.map((block) => {
      const heading = blockHeading(guide, block);
      const body = blockText(block);
      return heading ? `## ${heading}\n\n${body}` : body;
    });
    return [`# ${guide.title}`, "", guide.description, "", ...blocks].join("\n\n");
  });
  const faqSection = faqs.map((item) => `## ${item.question}\n\n${faqAnswerText(item)}`).join("\n\n");
  const parts = [llmsTxt(release, phone), "", "# Full guide text", "", ...guideSections, "", "# FAQ", "", faqSection, ""];
  return releaseText(parts.join("\n"), release, phone);
}

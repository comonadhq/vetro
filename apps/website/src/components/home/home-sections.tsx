import { ApprovalBand } from "@/components/home/approval-band";
import { BentoHardwareBand } from "@/components/home/bento-hardware-band";
import { CodeSection } from "@/components/home/code-section";
import { CommandsAskBand } from "@/components/home/commands-ask-band";
import { DownloadBand } from "@/components/home/download-band";
import { Faq } from "@/components/home/faq";
import { Plans } from "@/components/home/features";
import { GuidesSection } from "@/components/home/guides-section";
import { Hero } from "@/components/home/hero";
import { MacSpotlight } from "@/components/home/mac-spotlight";
import { MacVoiceBand } from "@/components/home/mac-voice-band";
import { PointerTouchBand } from "@/components/home/pointer-touch-band";
import { RoutesCanvasBand } from "@/components/home/routes-canvas-band";
import { SetupBlueprintBand } from "@/components/home/setup-blueprint-band";
import { Specs } from "@/components/home/specs";
import { JsonLd } from "@/components/json-ld";
import { SiteFrame } from "@/components/site-frame";
import { homeJsonLd } from "@/lib/json-ld";
import type { MacRelease } from "@/lib/mac-release";

export function HomeSections({ release }: { readonly release: MacRelease }) {
  return (
    <SiteFrame>
      <main className="overflow-x-clip" id="content">
        <JsonLd data={homeJsonLd(release)} />
        <Hero release={release} />
        <ApprovalBand />
        <MacVoiceBand release={release} />
        <RoutesCanvasBand />
        <CommandsAskBand />
        <PointerTouchBand />
        <BentoHardwareBand release={release} />
        <MacSpotlight />
        <SetupBlueprintBand release={release} />
        <Plans />
        <CodeSection />
        <Specs release={release} />
        <Faq release={release} />
        <GuidesSection />
        <DownloadBand release={release} />
      </main>
    </SiteFrame>
  );
}

import { CodeSection } from "@/components/home/code-section";
import { DownloadBand } from "@/components/home/download-band";
import { Faq } from "@/components/home/faq";
import { Plans } from "@/components/home/features";
import { GuidesSection } from "@/components/home/guides-section";
import { Hero } from "@/components/home/hero";
import { MacSpotlight } from "@/components/home/mac-spotlight";
import { RoutesSection } from "@/components/home/routes-section";
import { Showcase } from "@/components/home/showcase";
import { Specs } from "@/components/home/specs";
import { Steps } from "@/components/home/steps";
import { WhereSection } from "@/components/home/where-section";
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
        <CodeSection />
        <RoutesSection />
        <Showcase />
        <WhereSection />
        <MacSpotlight />
        <Steps release={release} />
        <Plans />
        <Specs release={release} />
        <Faq release={release} />
        <GuidesSection />
        <DownloadBand release={release} />
      </main>
    </SiteFrame>
  );
}

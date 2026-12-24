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
import { socialMetadata } from "@/lib/metadata";
import { site } from "@/lib/site";

export const metadata = socialMetadata({
  title: site.title,
  description: site.description,
  path: "/",
});

export default function HomePage() {
  return (
    <SiteFrame>
      <main className="overflow-x-clip" id="content">
        <JsonLd data={homeJsonLd()} />
        <Hero />
        <CodeSection />
        <RoutesSection />
        <Showcase />
        <WhereSection />
        <MacSpotlight />
        <Steps />
        <Plans />
        <Specs />
        <Faq />
        <GuidesSection />
        <DownloadBand />
      </main>
    </SiteFrame>
  );
}

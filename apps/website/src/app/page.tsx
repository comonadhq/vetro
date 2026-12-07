import { DownloadBand } from "@/components/home/download-band";
import { Faq } from "@/components/home/faq";
import { Curious, Plans } from "@/components/home/features";
import { GuidesSection } from "@/components/home/guides-section";
import { Hero } from "@/components/home/hero";
import { IpadSpotlight } from "@/components/home/ipad-spotlight";
import { MacSpotlight } from "@/components/home/mac-spotlight";
import { Problems } from "@/components/home/problems";
import { Showcase } from "@/components/home/showcase";
import { Specs } from "@/components/home/specs";
import { Steps } from "@/components/home/steps";
import { JsonLd } from "@/components/json-ld";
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
    <main className="overflow-x-clip" id="content">
      <JsonLd data={homeJsonLd()} />
      <Hero />
      <Problems />
      <Showcase />
      <IpadSpotlight />
      <MacSpotlight />
      <Steps />
      <Specs />
      <Plans />
      <Curious />
      <Faq />
      <GuidesSection />
      <DownloadBand />
    </main>
  );
}

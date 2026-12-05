import { DownloadBand } from "@/components/home/download-band";
import { Faq } from "@/components/home/faq";
import { Curious, Features, Plans } from "@/components/home/features";
import { GuidesSection } from "@/components/home/guides-section";
import { Hero } from "@/components/home/hero";
import { Scenes } from "@/components/home/scenes";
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
    <main id="content">
      <JsonLd data={homeJsonLd()} />
      <Hero />
      <Scenes />
      <Steps />
      <Specs />
      <Features />
      <Plans />
      <Curious />
      <Faq />
      <GuidesSection />
      <DownloadBand />
    </main>
  );
}

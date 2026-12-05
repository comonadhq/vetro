import { DownloadBand } from "@/components/home/download-band";
import { Faq } from "@/components/home/faq";
import { Features } from "@/components/home/features";
import { GuidesSection } from "@/components/home/guides-section";
import { Hero } from "@/components/home/hero";
import { Plans } from "@/components/home/plans";
import { Privacy } from "@/components/home/privacy";
import { Routes } from "@/components/home/routes";
import { Steps } from "@/components/home/steps";

export default function HomePage() {
  return (
    <main id="content">
      <Hero />
      <Steps />
      <Features />
      <Routes />
      <Privacy />
      <Plans />
      <DownloadBand heading="Download Vetro for Mac" />
      <GuidesSection />
      <Faq />
      <DownloadBand heading="Install Vetro for Mac" id="install-mac" />
    </main>
  );
}

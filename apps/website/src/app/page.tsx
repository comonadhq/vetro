import { Closing } from "@/components/home/closing";
import { Faq } from "@/components/home/faq";
import { Features } from "@/components/home/features";
import { Hero } from "@/components/home/hero";
import { HowItWorks } from "@/components/home/how-it-works";
import { OpenSource } from "@/components/home/open-source";
import { Plans } from "@/components/home/plans";
import { Security } from "@/components/home/security";

export default function HomePage() {
  return (
    <main id="content">
      <Hero />
      <HowItWorks />
      <Security />
      <Features />
      <Plans />
      <OpenSource />
      <Faq />
      <Closing />
    </main>
  );
}

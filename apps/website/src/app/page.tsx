import { HomeSections } from "@/components/home/home-sections";
import { loadNewestMacRelease } from "@/lib/mac-release";
import { socialMetadata } from "@/lib/metadata";
import { site } from "@/lib/site";

export const metadata = socialMetadata({
  title: site.title,
  description: site.description,
  path: "/",
});

export default async function HomePage() {
  return <HomeSections release={await loadNewestMacRelease()} />;
}

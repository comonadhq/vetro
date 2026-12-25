import { Changelog } from "@/components/changelog";
import { SiteFrame } from "@/components/site-frame";
import { changelogLead } from "@/lib/changelog";
import { loadMacReleases } from "@/lib/mac-release";
import { socialMetadata } from "@/lib/metadata";

export const metadata = socialMetadata({
  title: "What's new in Vetro | Vetro for Mac",
  description: changelogLead,
  path: "/changelog",
});

export default async function ChangelogPage() {
  return (
    <SiteFrame>
      <Changelog releases={await loadMacReleases()} />
    </SiteFrame>
  );
}

import type { ReactNode } from "react";

import { SiteFrame } from "@/components/site-frame";

export default function GuidesLayout({ children }: { readonly children: ReactNode }) {
  return <SiteFrame>{children}</SiteFrame>;
}

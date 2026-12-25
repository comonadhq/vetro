import type { ReactNode } from "react";

import { PlainFrame } from "@/components/site-frame";

export default function PrivacyLayout({ children }: { readonly children: ReactNode }) {
  return <PlainFrame>{children}</PlainFrame>;
}

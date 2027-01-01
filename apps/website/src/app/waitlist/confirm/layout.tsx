import type { ReactNode } from "react";

import { FullPageLinks } from "@/components/full-page-links";

export default function WaitlistConfirmLayout({ children }: { readonly children: ReactNode }) {
  return <FullPageLinks>{children}</FullPageLinks>;
}

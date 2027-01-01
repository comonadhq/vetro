"use client";

import { usePathname } from "next/navigation";
import Script from "next/script";

import { countsVisitsTo, type PlausibleScript } from "@/lib/plausible";

export function PlausibleScriptTag({ script }: { readonly script: PlausibleScript }) {
  if (!countsVisitsTo(usePathname())) {
    return null;
  }
  return <Script data-domain={script.domain} src={script.src} strategy={script.strategy} />;
}

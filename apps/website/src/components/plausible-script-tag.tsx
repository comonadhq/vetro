"use client";

import { usePathname } from "next/navigation";
import Script from "next/script";
import { useState } from "react";

import { countsVisitsTo, type PlausibleScript } from "@/lib/plausible";

/** Decides one time for each loaded document, so Back to the confirm page never meets a loaded script. */
export function PlausibleScriptTag({ script }: { readonly script: PlausibleScript }) {
  const pathname = usePathname();
  const [isCounted] = useState(() => countsVisitsTo(pathname));
  if (!isCounted) {
    return null;
  }
  return <Script data-domain={script.domain} src={script.src} strategy={script.strategy} />;
}

import Script from "next/script";

import { plausibleScript } from "@/lib/plausible";

export function PlausibleAnalytics() {
  const script = plausibleScript({
    VERCEL_ENV: process.env.VERCEL_ENV,
    PLAUSIBLE_DOMAIN: process.env.PLAUSIBLE_DOMAIN,
  });
  if (script === null) {
    return null;
  }
  return <Script data-domain={script.domain} src={script.src} strategy={script.strategy} />;
}

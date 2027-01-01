import { PlausibleScriptTag } from "@/components/plausible-script-tag";
import { plausibleScript } from "@/lib/plausible";

export function PlausibleAnalytics() {
  const script = plausibleScript({
    VERCEL_ENV: process.env.VERCEL_ENV,
    PLAUSIBLE_DOMAIN: process.env.PLAUSIBLE_DOMAIN,
  });
  if (script === null) {
    return null;
  }
  return <PlausibleScriptTag script={script} />;
}

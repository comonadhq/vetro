export const defaultPlausibleDomain = "vetro.comonad.co.uk";

export const plausibleScriptSrc = "https://plausible.io/js/script.outbound-links.file-downloads.js";

export type PlausibleScript = {
  readonly src: typeof plausibleScriptSrc;
  readonly strategy: "afterInteractive";
  readonly domain: string;
};

export function plausibleScript(env: {
  readonly VERCEL_ENV?: string;
  readonly PLAUSIBLE_DOMAIN?: string;
}): PlausibleScript | null {
  if (env.VERCEL_ENV !== "production") {
    return null;
  }
  const configured = env.PLAUSIBLE_DOMAIN?.trim() ?? "";
  return {
    src: plausibleScriptSrc,
    strategy: "afterInteractive",
    domain: configured.length > 0 ? configured : defaultPlausibleDomain,
  };
}

// The address of each waiting list page can hold a signed token with the email address of the person.
export function countsVisitsTo(pathname: string | null): boolean {
  return pathname !== null && !pathname.startsWith("/waitlist/");
}

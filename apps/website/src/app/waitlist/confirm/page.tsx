import type { Metadata } from "next";
import Link from "next/link";

import { CleanAddress } from "@/components/clean-address";
import { SiteFrame } from "@/components/site-frame";
import { Button } from "@/components/ui/button";
import { WaitlistConfirmPanel } from "@/components/waitlist-confirm-panel";
import { loadNewestMacRelease } from "@/lib/mac-release";
import { buildPlate } from "@/lib/waitlist/blueprint";
import { readWaitlistEnv } from "@/lib/waitlist/resend-port";
import { verifyClaim } from "@/lib/waitlist/token";

export const dynamic = "force-dynamic";

export const metadata: Metadata = {
  title: { absolute: "Confirm your email | Vetro" },
  description: "Confirm your email address for the Vetro 1.0 App Store release list and your saved setup guide.",
  robots: { index: false, follow: false },
  referrer: "no-referrer",
};

export default async function WaitlistConfirmPage({
  searchParams,
}: {
  readonly searchParams: Promise<{ readonly token?: string | string[] }>;
}) {
  const params = await searchParams;
  const rawToken = Array.isArray(params.token) ? params.token[0] ?? "" : params.token ?? "";
  const env = readWaitlistEnv();
  const verified = env.ok ? verifyClaim(rawToken.trim(), env.config.tokenSecret) : null;

  if (!env.ok) {
    return (
      <SiteFrame>
        <CleanAddress />
        <main className="mx-auto max-w-2xl px-4 py-20 md:px-6" id="content">
          <div className="rounded-[20px] border border-border bg-surface-elevated p-8">
            <p className="font-mono text-xs font-medium text-caution">Temporarily unavailable</p>
            <h1 className="mt-2 font-display text-3xl font-bold tracking-[-0.04em]">
              Release list confirmation is offline
            </h1>
            <p className="mt-3 text-base leading-7 text-muted-foreground">
              Verification is not configured on this preview deployment. Try again on the live site shortly.
            </p>
            <div className="mt-6">
              <Button render={<Link href="/" />} variant="outline">
                Return to Vetro
              </Button>
            </div>
          </div>
        </main>
      </SiteFrame>
    );
  }

  if (!verified || !verified.ok) {
    const expired = verified?.reason === "expired";
    return (
      <SiteFrame>
        <CleanAddress />
        <main className="mx-auto max-w-2xl px-4 py-20 md:px-6" id="content">
          <div className="rounded-[20px] border border-border bg-surface-elevated p-8">
            <p className="font-mono text-xs font-medium text-caution">
              {expired ? "Link expired" : "Invalid link"}
            </p>
            <h1 className="mt-2 font-display text-3xl font-bold tracking-[-0.04em]">
              {expired ? "This confirmation link has expired" : "We couldn't verify this link"}
            </h1>
            <p className="mt-3 text-base leading-7 text-muted-foreground">
              Confirmation links stay active for 24 hours and do not add you to our release contact list until
              confirmed. Enter your email again on the home page to get a fresh link.
            </p>
            <div className="mt-6">
              <Button render={<Link href="/#blueprint" />}>Request a fresh link</Button>
            </div>
          </div>
        </main>
      </SiteFrame>
    );
  }

  const release = await loadNewestMacRelease();
  const plate = buildPlate(verified.claim.choices, release);

  return (
    <SiteFrame>
      <CleanAddress />
      <main className="mx-auto max-w-4xl px-4 py-14 md:px-6 md:py-20" id="content">
        <WaitlistConfirmPanel email={verified.claim.email} plate={plate} token={rawToken.trim()} />
      </main>
    </SiteFrame>
  );
}

import type { ReactNode } from "react";

import { SiteFooter } from "@/components/site-footer";
import { SiteHeader } from "@/components/site-header";
import { ThemeToggle } from "@/components/theme-toggle";
import { VetroMark } from "@/components/vetro-mark";
import { companyDetails } from "@/lib/company";
import { trademarkCredit } from "@/lib/page-copy";
import { site } from "@/lib/site";

export function SiteFrame({ children }: { readonly children: ReactNode }) {
  return (
    <>
      <SiteHeader />
      {children}
      <SiteFooter />
    </>
  );
}

export function PlainFrame({ children }: { readonly children: ReactNode }) {
  return (
    <>
      <header className="border-b border-border/80">
        <div className="mx-auto flex h-14 max-w-6xl items-center justify-between px-4 md:px-6">
          <span className="flex items-center gap-2 text-sm font-semibold tracking-tight">
            <VetroMark className="size-7" />
            Vetro
          </span>
          <ThemeToggle />
        </div>
      </header>
      {children}
      <footer className="border-t border-border">
        <div className="mx-auto max-w-6xl px-4 py-8 text-xs leading-5 text-muted-foreground md:px-6">
          <p>{companyDetails}</p>
          <p className="mt-3">
            © 2026 Comonad Limited.{" "}
            <a className="underline underline-offset-4 hover:text-foreground" href={`mailto:${site.securityEmail}`}>
              {site.securityEmail}
            </a>
          </p>
          <p className="mt-3">{trademarkCredit}</p>
        </div>
      </footer>
    </>
  );
}

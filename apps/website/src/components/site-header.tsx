import Link from "next/link";

import { DownloadForMac } from "@/components/download-for-mac";
import { MobileNav } from "@/components/mobile-nav";
import { ThemeToggle } from "@/components/theme-toggle";
import { VetroMark } from "@/components/vetro-mark";

const links = [
  { href: "/#approvals", label: "Approvals" },
  { href: "/#mac-voice", label: "Voice" },
  { href: "/#routes", label: "Routes" },
  { href: "/#models", label: "Control" },
  { href: "/#features", label: "Features" },
  { href: "/#blueprint", label: "Setup Guide" },
  { href: "/#plans", label: "Pricing" },
  { href: "/guides", label: "Guides" },
  { href: "/changelog", label: "What's new" },
  { href: "/terms", label: "Terms" },
] as const;

export function SiteHeader() {
  return (
    <header className="no-print sticky top-0 z-40 border-b border-border/90 bg-background/90 backdrop-blur-md">
      <div className="mx-auto flex h-14 max-w-[1200px] items-center justify-between gap-3 px-4 md:px-6 lg:grid lg:grid-cols-[auto_1fr_auto]">
        <Link
          className="flex shrink-0 items-center gap-2 justify-self-start text-sm font-semibold tracking-tight"
          href="/"
        >
          <VetroMark className="size-7" />
          Vetro
        </Link>
        <nav aria-label="Site" className="hidden items-center justify-center gap-3.5 lg:flex xl:gap-5">
          {links.map((link) => (
            <Link
              className="text-xs whitespace-nowrap text-muted-foreground transition-colors hover:text-foreground xl:text-sm"
              href={link.href}
              key={link.href}
            >
              {link.label}
            </Link>
          ))}
        </nav>
        <div className="flex shrink-0 items-center gap-2 justify-self-end">
          <div className="hidden md:block">
            <ThemeToggle />
          </div>
          <DownloadForMac compact />
          <MobileNav links={links} />
        </div>
      </div>
    </header>
  );
}

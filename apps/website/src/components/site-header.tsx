import Link from "next/link";

import { DownloadForMac } from "@/components/download-for-mac";
import { MobileNav } from "@/components/mobile-nav";
import { ThemeToggle } from "@/components/theme-toggle";
import { VetroMark } from "@/components/vetro-mark";

const links = [
  { href: "/#models", label: "Models" },
  { href: "/#approvals", label: "Approvals" },
  { href: "/#routes", label: "Routes" },
  { href: "/#blueprint", label: "Setup Plate" },
  { href: "/#plans", label: "Pricing" },
  { href: "/guides", label: "Guides" },
  { href: "/changelog", label: "What's new" },
] as const;

export function SiteHeader() {
  return (
    <header className="no-print sticky top-0 z-40 border-b border-border/90 bg-background/90 backdrop-blur-md">
      <div className="mx-auto flex h-14 max-w-[1200px] items-center justify-between gap-3 px-4 md:px-6 lg:grid lg:grid-cols-[1fr_auto_1fr]">
        <Link
          className="flex shrink-0 items-center gap-2 justify-self-start text-sm font-semibold tracking-tight"
          href="/"
        >
          <VetroMark className="size-7" />
          Vetro
        </Link>
        <nav aria-label="Site" className="hidden items-center justify-center gap-5 lg:flex">
          {links.map((link) => (
            <Link
              className="text-sm text-muted-foreground transition-colors hover:text-foreground"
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

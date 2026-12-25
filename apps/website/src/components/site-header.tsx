import Link from "next/link";

import { DownloadForMac } from "@/components/download-for-mac";
import { MobileNav } from "@/components/mobile-nav";
import { ThemeToggle } from "@/components/theme-toggle";
import { VetroMark } from "@/components/vetro-mark";

const links = [
  { href: "/#code", label: "Source" },
  { href: "/#routes", label: "Routes" },
  { href: "/#how-it-works", label: "Setup" },
  { href: "/#plans", label: "Pricing" },
  { href: "/#faq", label: "FAQ" },
  { href: "/guides", label: "Guides" },
  { href: "/changelog", label: "What's new" },
] as const;

export function SiteHeader() {
  return (
    <header className="sticky top-0 z-40 border-b border-border/80 bg-background/80 backdrop-blur-xl">
      <div className="mx-auto flex h-14 max-w-6xl items-center justify-between gap-3 px-4 md:px-6 lg:grid lg:grid-cols-[1fr_auto_1fr]">
        <Link
          className="flex shrink-0 items-center gap-2 justify-self-start text-sm font-semibold tracking-tight"
          href="/"
        >
          <VetroMark className="size-7" />
          Vetro
        </Link>
        <nav aria-label="Site" className="hidden items-center justify-center gap-6 lg:flex">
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

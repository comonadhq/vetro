import Link from "next/link";

import { DownloadForMac } from "@/components/download-for-mac";
import { MobileNav } from "@/components/mobile-nav";
import { ThemeToggle } from "@/components/theme-toggle";
import { VetroMark } from "@/components/vetro-mark";

const links = [
  { href: "/#what-you-can-do", label: "What you can do" },
  { href: "/#at-home-or-away", label: "At home or away" },
  { href: "/#privacy", label: "Privacy" },
  { href: "/#plans", label: "Plans" },
  { href: "/#faq", label: "FAQ" },
  { href: "/guides", label: "Guides" },
] as const;

export function SiteHeader() {
  return (
    <header className="sticky top-0 z-40 border-b border-border bg-background/85 backdrop-blur-md">
      <div className="mx-auto flex h-14 max-w-6xl items-center gap-4 px-4 md:px-6">
        <Link
          className="flex shrink-0 items-center gap-2 text-sm font-semibold tracking-tight"
          href="/"
        >
          <VetroMark className="aspect-[752/530] h-6 w-auto" />
          Vetro
        </Link>
        <nav aria-label="Site" className="hidden items-center gap-4 lg:flex">
          {links.map((link) => (
            <Link
              className="text-sm text-muted-foreground hover:text-foreground"
              href={link.href}
              key={link.href}
            >
              {link.label}
            </Link>
          ))}
        </nav>
        <div className="ml-auto flex items-center gap-2">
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

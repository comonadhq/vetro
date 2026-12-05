import Link from "next/link";

import { MobileNav } from "@/components/mobile-nav";
import { ThemeToggle } from "@/components/theme-toggle";
import { site } from "@/lib/site";

const links = [
  { href: "#how-it-works", label: "How it works" },
  { href: "#security", label: "Security" },
  { href: "#features", label: "Features" },
  { href: "#plans", label: "Plans" },
  { href: "#faq", label: "FAQ" },
] as const;

export function SiteHeader() {
  return (
    <header className="sticky top-0 z-40 border-b border-border bg-background/85 backdrop-blur-md">
      <div className="mx-auto flex h-14 max-w-6xl items-center gap-4 px-4 md:px-6">
        <Link className="text-sm font-semibold tracking-tight" href="/">
          Vetro
        </Link>
        <nav aria-label="On this page" className="hidden items-center gap-5 md:flex">
          {links.map((link) => (
            <a
              className="text-sm text-muted-foreground transition-colors hover:text-foreground"
              href={link.href}
              key={link.href}
            >
              {link.label}
            </a>
          ))}
        </nav>
        <div className="ml-auto flex items-center gap-1">
          <a
            className="hidden h-9 items-center px-3 text-sm text-muted-foreground hover:text-foreground sm:inline-flex"
            href={site.githubUrl}
          >
            GitHub
          </a>
          <a
            className="inline-flex h-9 items-center border border-border px-3 text-sm font-medium hover:bg-muted"
            href="#install"
          >
            Install
          </a>
          <ThemeToggle />
          <MobileNav links={links} />
        </div>
      </div>
    </header>
  );
}

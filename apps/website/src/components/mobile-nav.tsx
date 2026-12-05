"use client";

import Link from "next/link";
import { useState } from "react";

import { ThemeToggle } from "@/components/theme-toggle";

export function MobileNav({
  links,
}: {
  readonly links: readonly { readonly href: string; readonly label: string }[];
}) {
  const [open, setOpen] = useState(false);

  return (
    <div className="relative lg:hidden">
      <button
        aria-controls="mobile-nav"
        aria-expanded={open}
        className="min-h-11 px-3 text-sm"
        onClick={() => setOpen((current) => !current)}
        type="button"
      >
        Menu
      </button>
      {open ? (
        <nav
          aria-label="Site"
          className="absolute right-0 z-50 mt-2 w-64 border border-border bg-background p-2 shadow-sm"
          id="mobile-nav"
        >
          {links.map((link) => (
            <Link
              className="flex min-h-11 items-center px-3 text-sm hover:bg-muted"
              href={link.href}
              key={link.href}
              onClick={() => setOpen(false)}
            >
              {link.label}
            </Link>
          ))}
          <div className="flex min-h-11 items-center justify-between px-3 md:hidden">
            <span className="text-sm">Theme</span>
            <ThemeToggle />
          </div>
        </nav>
      ) : null}
    </div>
  );
}

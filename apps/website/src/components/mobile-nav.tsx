"use client";

import { useState } from "react";

import { site } from "@/lib/site";

export function MobileNav({
  links,
}: {
  readonly links: readonly { readonly href: string; readonly label: string }[];
}) {
  const [open, setOpen] = useState(false);

  return (
    <div className="relative md:hidden">
      <button
        aria-controls="mobile-nav"
        aria-expanded={open}
        className="h-11 px-3 text-sm"
        onClick={() => setOpen((current) => !current)}
        type="button"
      >
        Menu
      </button>
      {open ? (
        <nav
          aria-label="On this page"
          className="absolute right-0 z-50 mt-2 w-52 border border-border bg-background p-2 shadow-sm"
          id="mobile-nav"
        >
          {links.map((link) => (
            <a
              className="block px-3 py-2 text-sm hover:bg-muted"
              href={link.href}
              key={link.href}
              onClick={() => setOpen(false)}
            >
              {link.label}
            </a>
          ))}
          <a
            className="block px-3 py-2 text-sm hover:bg-muted"
            href={site.githubUrl}
            onClick={() => setOpen(false)}
          >
            GitHub
          </a>
        </nav>
      ) : null}
    </div>
  );
}

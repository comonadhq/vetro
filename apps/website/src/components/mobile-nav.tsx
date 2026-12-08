"use client";

import { Popover, PopoverClose, PopoverContent, PopoverTrigger } from "@ui-sdk/react/popover";
import { Menu, X } from "lucide-react";
import Link from "next/link";

import { ThemeToggle } from "@/components/theme-toggle";

export function MobileNav({
  links,
}: {
  readonly links: readonly { readonly href: string; readonly label: string }[];
}) {
  return (
    <div className="lg:hidden">
      <Popover>
        <PopoverTrigger
          aria-label="Open navigation menu"
          className="inline-flex size-9 cursor-pointer items-center justify-center rounded-lg border border-border bg-surface text-foreground transition-colors hover:bg-muted"
        >
          {(state) => (state.open ? <X aria-hidden className="size-4" /> : <Menu aria-hidden className="size-4" />)}
        </PopoverTrigger>
        <PopoverContent
          align="end"
          aria-label="Site navigation"
          className="w-60 origin-(--transform-origin) rounded-2xl border border-border bg-surface-elevated p-2 shadow-xl transition-[opacity,scale] duration-150 data-ending-style:scale-95 data-ending-style:opacity-0 data-starting-style:scale-95 data-starting-style:opacity-0 motion-reduce:transition-none"
          side="bottom"
          sideOffset={8}
        >
          <nav aria-label="Site" className="grid gap-0.5">
            {links.map((link) => (
              <PopoverClose
                className="flex min-h-11 items-center rounded-xl px-3 text-sm font-medium text-foreground transition-colors hover:bg-muted"
                key={link.href}
                render={<Link href={link.href} />}
              >
                {link.label}
              </PopoverClose>
            ))}
          </nav>
          <div className="mt-1 flex min-h-11 items-center justify-between border-t border-border px-3 pt-1 md:hidden">
            <span className="text-sm text-muted-foreground">Theme</span>
            <ThemeToggle />
          </div>
        </PopoverContent>
      </Popover>
    </div>
  );
}

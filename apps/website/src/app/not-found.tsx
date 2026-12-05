import type { Metadata } from "next";
import Link from "next/link";

import { Button } from "@/components/ui/button";

export const metadata: Metadata = {
  title: "Page not found",
  robots: { index: false, follow: false },
};

export default function NotFound() {
  return (
    <main className="mx-auto max-w-6xl px-4 py-24 md:px-6" id="content">
      <p className="font-mono text-xs text-muted-foreground">404</p>
      <h1 className="mt-3 text-4xl tracking-tight">This page is not on the site.</h1>
      <div className="mt-8">
        <Button asChild>
          <Link href="/">Back to Vetro</Link>
        </Button>
      </div>
    </main>
  );
}

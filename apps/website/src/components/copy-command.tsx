"use client";

import { useRef, useState } from "react";

import { Button } from "@/components/ui/button";

export function CopyCommand({ command }: { readonly command: string }) {
  const [state, setState] = useState<"idle" | "copied" | "failed">("idle");
  const resetTimer = useRef<number | null>(null);

  async function onCopy() {
    try {
      await navigator.clipboard.writeText(command);
      setState("copied");
    } catch {
      setState("failed");
    }
    if (resetTimer.current !== null) {
      window.clearTimeout(resetTimer.current);
    }
    resetTimer.current = window.setTimeout(() => setState("idle"), 2000);
  }

  const label = { idle: "Copy", copied: "Copied", failed: "Copy failed" }[state];

  return (
    <div className="flex flex-col gap-2 sm:flex-row sm:items-center">
      <code className="flex min-h-11 flex-1 items-center overflow-x-auto rounded-lg border border-border bg-muted px-3 font-mono text-[13px] leading-5 text-foreground">
        {command}
      </code>
      <Button className="shrink-0" onClick={onCopy} type="button" variant="outline">
        {label}
      </Button>
      <span aria-live="polite" className="sr-only">
        {state === "copied" ? "Install command copied." : state === "failed" ? "Copy failed." : ""}
      </span>
    </div>
  );
}

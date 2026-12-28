"use client";

import { Check, Copy, MailCheck, Printer } from "lucide-react";
import { useEffect, useRef, useState } from "react";

import { Button } from "@/components/ui/button";
import { site } from "@/lib/site";
import type { SetupPlate } from "@/lib/waitlist/blueprint";

type ConfirmState =
  | { readonly kind: "idle" }
  | { readonly kind: "submitting" }
  | { readonly kind: "confirmed" }
  | { readonly kind: "error"; readonly message: string };

export function WaitlistConfirmPanel({
  token,
  email,
  plate,
}: {
  readonly token: string;
  readonly email: string;
  readonly plate: SetupPlate;
}) {
  const [state, setState] = useState<ConfirmState>({ kind: "idle" });
  const [copied, setCopied] = useState(false);
  const copyTimerRef = useRef<ReturnType<typeof setTimeout> | null>(null);

  useEffect(() => {
    return () => {
      if (copyTimerRef.current !== null) {
        clearTimeout(copyTimerRef.current);
      }
    };
  }, []);

  async function handleConfirm() {
    if (state.kind === "submitting" || state.kind === "confirmed") {
      return;
    }
    setState({ kind: "submitting" });
    try {
      const response = await fetch("/api/waitlist/confirm", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({ token }),
      });
      const data: unknown = await response.json().catch(() => null);
      if (!response.ok) {
        const message =
          typeof data === "object" && data !== null && "error" in data && typeof data.error === "string"
            ? data.error
            : "Could not complete verification. Try again in a moment.";
        setState({ kind: "error", message });
        return;
      }
      setState({ kind: "confirmed" });
    } catch {
      setState({ kind: "error", message: "Network error. Press confirm again to retry." });
    }
  }

  async function handleCopy() {
    try {
      await navigator.clipboard.writeText(plate.plainText);
      setCopied(true);
      if (copyTimerRef.current !== null) {
        clearTimeout(copyTimerRef.current);
      }
      copyTimerRef.current = setTimeout(() => {
        setCopied(false);
        copyTimerRef.current = null;
      }, 2000);
    } catch {
      setCopied(false);
    }
  }

  return (
    <div className="space-y-8">
      <div className="no-print rounded-[20px] border border-border bg-surface-elevated p-6 sm:p-8">
        <div className="flex flex-wrap items-start justify-between gap-4">
          <div className="max-w-xl">
            <p className="font-mono text-xs font-medium text-action">
              {state.kind === "confirmed" ? "Confirmed" : "One step left"}
            </p>
            <h1 className="mt-2 font-display text-3xl leading-[1.02] font-bold tracking-[-0.04em] sm:text-4xl">
              {state.kind === "confirmed"
                ? "You're on the Vetro 1.0 release list"
                : "Confirm your email to finish"}
            </h1>
            <p className="mt-3 text-base leading-7 text-muted-foreground">
              {state.kind === "confirmed"
                ? `We confirmed ${email} and emailed a permanent copy of setup guide ${plate.code}. We'll write when ${site.appStoreName} ships on the App Store.`
                : `Confirm ${email} to join the Vetro 1.0 App Store release list and receive a saved copy of setup guide ${plate.code}. Opening this page alone changes nothing.`}
            </p>
          </div>
          {state.kind === "confirmed" ? (
            <span className="inline-flex items-center gap-2 rounded-full bg-cobalt px-4 py-2 text-sm font-medium text-white">
              <MailCheck aria-hidden className="size-4" />
              Confirmed
            </span>
          ) : (
            <Button
              className="h-12 rounded-xl bg-cobalt px-6 text-base text-white hover:bg-cobalt-pressed"
              disabled={state.kind === "submitting"}
              onClick={handleConfirm}
              type="button"
            >
              {state.kind === "submitting" ? "Confirming..." : "Confirm email & send my guide"}
            </Button>
          )}
        </div>

        {state.kind === "error" ? (
          <p className="mt-4 text-sm font-medium text-destructive" role="alert">
            {state.message}
          </p>
        ) : null}
      </div>

      <article className="print-plate overflow-hidden rounded-[20px] border border-border bg-surface-elevated">
        <div aria-hidden className="vetro-edge-prism h-[2px] w-full" />
        <div className="p-6 sm:p-8">
          <div className="flex flex-wrap items-start justify-between gap-4 border-b border-border pb-6">
            <div>
              <p className="font-mono text-xs font-medium text-muted-foreground">
                Setup guide · {plate.code} · {plate.releaseLabel}
              </p>
              <h2 className="mt-2 text-2xl leading-tight font-semibold tracking-[-0.02em]">{plate.title}</h2>
              <p className="mt-2 text-sm leading-6 text-muted-foreground">{plate.subtitle}</p>
            </div>
            <div className="no-print flex items-center gap-2">
              <Button onClick={handleCopy} size="sm" type="button" variant="outline">
                {copied ? <Check aria-hidden className="size-4" /> : <Copy aria-hidden className="size-4" />}
                <span>{copied ? "Copied" : "Copy guide"}</span>
              </Button>
              <Button onClick={() => window.print()} size="sm" type="button" variant="outline">
                <Printer aria-hidden className="size-4" />
                <span>Print A4</span>
              </Button>
            </div>
          </div>

          <div className="mt-6 grid gap-6 md:grid-cols-2">
            <div>
              <h3 className="font-mono text-xs font-medium text-muted-foreground">Connection routes</h3>
              <ol className="mt-3 space-y-2">
                {plate.routeOrder.map((hop) => (
                  <li
                    className="flex items-center justify-between gap-3 rounded-xl border border-border bg-background px-3.5 py-2.5 text-sm"
                    key={hop.order}
                  >
                    <div>
                      <span className="font-mono text-xs text-muted-foreground">0{hop.order} </span>
                      <span className="font-medium">{hop.label}</span>
                      <p className="text-xs text-muted-foreground">{hop.transport}</p>
                    </div>
                    <span
                      className={
                        hop.active
                          ? "font-mono text-xs font-medium text-action"
                          : "font-mono text-xs text-muted-foreground"
                      }
                    >
                      {hop.active ? "In your guide" : "Not selected"}
                    </span>
                  </li>
                ))}
              </ol>
            </div>

            <div>
              <h3 className="font-mono text-xs font-medium text-muted-foreground">macOS permissions</h3>
              <ul className="mt-3 space-y-2">
                {plate.permissions.map((perm) => (
                  <li className="rounded-xl border border-border bg-background px-3.5 py-2.5 text-sm" key={perm.name}>
                    <div className="flex items-center justify-between gap-2">
                      <span className="font-medium">{perm.name}</span>
                      <span className="font-mono text-xs text-muted-foreground">{perm.required}</span>
                    </div>
                    <p className="mt-1 text-xs leading-5 text-muted-foreground">{perm.reason}</p>
                  </li>
                ))}
              </ul>
            </div>
          </div>

          <div className="mt-6">
            <h3 className="font-mono text-xs font-medium text-muted-foreground">Setup steps</h3>
            <ol className="mt-3 space-y-3">
              {plate.steps.map((step) => (
                <li className="rounded-xl border border-border bg-background p-4" key={step.number}>
                  <p className="text-sm font-semibold">
                    {step.number}. {step.title}
                  </p>
                  <p className="mt-1 text-sm leading-6 text-muted-foreground">{step.detail}</p>
                  {step.command ? (
                    <pre className="mt-2.5 overflow-x-auto rounded-lg bg-obsidian-0 px-3 py-2 font-mono text-xs text-obsidian-foreground">
                      {step.command}
                    </pre>
                  ) : null}
                </li>
              ))}
            </ol>
          </div>

          <div className="print-block mt-6 rounded-xl border-l-[3px] border-l-copper bg-background px-4 py-3 text-sm leading-6">
            <span className="font-semibold">Final check: </span>
            <span className="text-muted-foreground">{plate.finalCheck}</span>
          </div>
        </div>
      </article>
    </div>
  );
}

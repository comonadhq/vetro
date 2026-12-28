"use client";

import { Field, FieldDescription, FieldError, FieldLabel } from "@ui-sdk/react/field";
import { Input } from "@ui-sdk/react/input";
import { ArrowRight, CheckCircle2, Mail } from "lucide-react";
import Link from "next/link";
import { useEffect, useId, useRef, useState, type FormEvent } from "react";

import { Button } from "@/components/ui/button";
import { TurnstileWidget } from "@/components/ui/turnstile-widget";
import { cn } from "@/lib/utils";
import { defaultPlateChoices, type PlateChoices, type WaitlistSource } from "@/lib/waitlist/schema";

type ErrorScope = "turnstile" | "submission";

type FormStatus =
  | { readonly kind: "idle" }
  | { readonly kind: "submitting" }
  | { readonly kind: "sent"; readonly message: string }
  | { readonly kind: "error"; readonly scope: ErrorScope; readonly message: string };

const PUBLIC_TURNSTILE_SITE_KEY = process.env.NEXT_PUBLIC_TURNSTILE_SITE_KEY?.trim() || undefined;

export function WaitlistForm({
  source,
  choices = defaultPlateChoices,
  buttonLabel = "Notify me for v1.0",
  placeholder = "you@domain.com",
  tone = "mineral",
  consentText,
  turnstileSiteKey,
  className,
}: {
  readonly source: WaitlistSource;
  readonly choices?: PlateChoices;
  readonly buttonLabel?: string;
  readonly placeholder?: string;
  readonly tone?: "mineral" | "plate" | "obsidian";
  readonly consentText?: string;
  readonly turnstileSiteKey?: string | null;
  readonly className?: string;
}) {
  const effectiveTurnstileKey =
    turnstileSiteKey === null ? undefined : (turnstileSiteKey?.trim() || PUBLIC_TURNSTILE_SITE_KEY);
  const fieldId = useId();
  const [email, setEmail] = useState("");
  const [company, setCompany] = useState("");
  const [turnstileToken, setTurnstileToken] = useState("");
  const [turnstileResetCount, setTurnstileResetCount] = useState(0);
  const startedAtRef = useRef<number>(0);
  const [status, setStatus] = useState<FormStatus>({ kind: "idle" });

  useEffect(() => {
    startedAtRef.current = Date.now();
  }, []);

  async function handleSubmit(event: FormEvent<HTMLFormElement>) {
    event.preventDefault();
    if (status.kind === "submitting") {
      return;
    }
    const trimmed = email.trim();
    if (trimmed.length === 0 || !trimmed.includes("@")) {
      setStatus({ kind: "error", scope: "submission", message: "Enter a valid email address." });
      return;
    }
    if (effectiveTurnstileKey && turnstileToken.trim().length === 0) {
      setStatus({
        kind: "error",
        scope: "turnstile",
        message: "Please complete the verification check and try again.",
      });
      return;
    }
    setStatus({ kind: "submitting" });
    try {
      const response = await fetch("/api/waitlist", {
        method: "POST",
        headers: { "Content-Type": "application/json" },
        body: JSON.stringify({
          email: trimmed,
          company,
          startedAt: startedAtRef.current || Date.now() - 2_000,
          choices,
          source,
          ...(effectiveTurnstileKey ? { turnstileToken } : {}),
        }),
      });
      const data: unknown = await response.json().catch(() => null);
      if (!response.ok) {
        const message =
          typeof data === "object" && data !== null && "error" in data && typeof data.error === "string"
            ? data.error
            : "Could not submit your email right now. Please try again shortly.";
        setStatus({ kind: "error", scope: "submission", message });
        if (effectiveTurnstileKey) {
          setTurnstileToken("");
          setTurnstileResetCount((count) => count + 1);
        }
        return;
      }
      const message =
        typeof data === "object" && data !== null && "message" in data && typeof data.message === "string"
          ? data.message
          : "Check your inbox for a confirmation link to join the Vetro 1.0 release list.";
      setStatus({ kind: "sent", message });
      setEmail("");
      setTurnstileToken("");
    } catch {
      setStatus({
        kind: "error",
        scope: "submission",
        message: "Network error. Please try again in a moment.",
      });
      if (effectiveTurnstileKey) {
        setTurnstileToken("");
        setTurnstileResetCount((count) => count + 1);
      }
    }
  }

  const isObsidian = tone === "obsidian";

  if (status.kind === "sent") {
    return (
      <div
        className={cn(
          "rounded-2xl border p-4 text-left",
          isObsidian
            ? "border-obsidian-border bg-obsidian-1 text-obsidian-foreground"
            : "border-border bg-surface-elevated text-foreground",
          className,
        )}
        role="status"
      >
        <div className="flex items-start gap-3">
          <CheckCircle2
            aria-hidden
            className={cn("mt-0.5 size-5 shrink-0", isObsidian ? "text-obsidian-cobalt" : "text-action")}
          />
          <div>
            <p className="text-sm font-semibold">Check your inbox to confirm</p>
            <p className={cn("mt-1 text-sm leading-6", isObsidian ? "text-obsidian-muted" : "text-muted-foreground")}>
              {status.message}
            </p>
          </div>
        </div>
      </div>
    );
  }

  return (
    <form className={cn("w-full", className)} noValidate onSubmit={handleSubmit}>
      <Field className="grid gap-2" invalid={status.kind === "error"} name={`waitlist-${source}`}>
        <FieldLabel className="sr-only" htmlFor={fieldId}>
          Email address for Vetro 1.0 release alerts
        </FieldLabel>

        <div
          className={cn(
            "flex flex-col gap-1.5 rounded-2xl border p-1.5 transition-colors sm:flex-row sm:items-center",
            isObsidian
              ? "border-obsidian-border bg-obsidian-1 focus-within:border-obsidian-cobalt"
              : "border-foreground/20 bg-surface-elevated focus-within:border-action",
          )}
        >
          <div className="flex min-w-0 flex-1 items-center">
            <Mail
              aria-hidden
              className={cn(
                "ml-3 size-4 shrink-0",
                isObsidian ? "text-obsidian-muted" : "text-muted-foreground",
              )}
            />
            <Input
              autoComplete="email"
              className={cn(
                "h-11 w-full min-w-0 flex-1 border-0 bg-transparent px-2.5 text-base focus-visible:outline-none",
                isObsidian
                  ? "text-obsidian-foreground placeholder:text-obsidian-muted"
                  : "text-foreground placeholder:text-muted-foreground",
              )}
              id={fieldId}
              name="email"
              onValueChange={(value) => {
                setEmail(value);
                if (status.kind === "error") {
                  setStatus({ kind: "idle" });
                }
              }}
              placeholder={placeholder}
              required
              type="email"
              value={email}
            />
          </div>

          <div aria-hidden className="sr-only">
            <label htmlFor={`${fieldId}-company`}>Company</label>
            <input
              autoComplete="off"
              id={`${fieldId}-company`}
              name="company"
              onChange={(event) => setCompany(event.target.value)}
              tabIndex={-1}
              type="text"
              value={company}
            />
          </div>

          <Button
            className={cn(
              "h-11 shrink-0 rounded-xl px-5 text-sm font-semibold transition-colors",
              isObsidian
                ? "bg-white text-[#16171a] hover:bg-white/90"
                : "bg-foreground text-background hover:bg-foreground/90",
            )}
            disabled={status.kind === "submitting"}
            type="submit"
          >
            <span>{status.kind === "submitting" ? "Sending link..." : buttonLabel}</span>
            <ArrowRight aria-hidden className="size-4" />
          </Button>
        </div>

        {effectiveTurnstileKey ? (
          <div className="pt-1">
            <TurnstileWidget
              onLoadError={() =>
                setStatus({
                  kind: "error",
                  scope: "turnstile",
                  message: "Verification widget could not load. Disable blockers or try again shortly.",
                })
              }
              onTokenChange={(token) => {
                setTurnstileToken(token);
                if (token && status.kind === "error" && status.scope === "turnstile") {
                  setStatus({ kind: "idle" });
                }
              }}
              resetCounter={turnstileResetCount}
              siteKey={effectiveTurnstileKey}
              theme={isObsidian ? "dark" : "auto"}
            />
          </div>
        ) : null}

        {status.kind === "error" ? (
          <FieldError
            className={cn("text-left text-xs font-medium", isObsidian ? "text-obsidian-copper" : "text-destructive")}
            match
            role="alert"
          >
            {status.message}
          </FieldError>
        ) : null}

        <FieldDescription
          className={cn(
            "text-left text-xs leading-5",
            isObsidian ? "text-obsidian-muted" : "text-muted-foreground",
          )}
        >
          {consentText ??
            "We'll email you a link to confirm. After that, you get your setup guide and a note when Vetro 1.0 is on the App Store. We send email with Resend and add you to our list only after you confirm. Unsubscribe or ask for deletion any time. "}
          <Link
            className={cn(
              "underline underline-offset-4",
              isObsidian ? "text-obsidian-foreground hover:text-obsidian-cobalt" : "text-foreground hover:text-action",
            )}
            href="/privacy"
          >
            Privacy policy
          </Link>
          .
        </FieldDescription>
      </Field>
    </form>
  );
}

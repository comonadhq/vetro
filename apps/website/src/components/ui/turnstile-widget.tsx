"use client";

import { useEffect, useRef } from "react";

type TurnstileApi = {
  render(
    container: HTMLElement,
    options: {
      readonly sitekey: string;
      readonly theme?: "light" | "dark" | "auto";
      readonly callback?: (token: string) => void;
      readonly "expired-callback"?: () => void;
      readonly "error-callback"?: () => void;
      readonly "timeout-callback"?: () => void;
    },
  ): string;
  reset(widgetId: string): void;
  remove(widgetId: string): void;
};

declare global {
  interface Window {
    turnstile?: TurnstileApi;
  }
}

const SCRIPT_ID = "vetro-turnstile-script";
const SCRIPT_SRC = "https://challenges.cloudflare.com/turnstile/v0/api.js?render=explicit";

let scriptPromise: Promise<TurnstileApi | null> | null = null;

function loadTurnstileScript(): Promise<TurnstileApi | null> {
  if (typeof window === "undefined") {
    return Promise.resolve(null);
  }
  if (window.turnstile) {
    return Promise.resolve(window.turnstile);
  }
  if (scriptPromise) {
    return scriptPromise;
  }
  scriptPromise = new Promise((resolve) => {
    const existing = document.getElementById(SCRIPT_ID) as HTMLScriptElement | null;
    if (existing) {
      existing.addEventListener("load", () => resolve(window.turnstile ?? null), { once: true });
      existing.addEventListener("error", () => resolve(null), { once: true });
      return;
    }
    const script = document.createElement("script");
    script.id = SCRIPT_ID;
    script.src = SCRIPT_SRC;
    script.async = true;
    script.defer = true;
    script.onload = () => resolve(window.turnstile ?? null);
    script.onerror = () => resolve(null);
    document.head.appendChild(script);
  });
  return scriptPromise;
}

export function TurnstileWidget({
  siteKey,
  theme = "auto",
  resetCounter = 0,
  onTokenChange,
  onLoadError,
}: {
  readonly siteKey: string;
  readonly theme?: "light" | "dark" | "auto";
  readonly resetCounter?: number;
  readonly onTokenChange: (token: string) => void;
  readonly onLoadError?: () => void;
}) {
  const containerRef = useRef<HTMLDivElement>(null);
  const widgetIdRef = useRef<string | null>(null);
  const onTokenChangeRef = useRef(onTokenChange);
  const onLoadErrorRef = useRef(onLoadError);

  useEffect(() => {
    onTokenChangeRef.current = onTokenChange;
    onLoadErrorRef.current = onLoadError;
  }, [onLoadError, onTokenChange]);

  useEffect(() => {
    let cancelled = false;
    void loadTurnstileScript().then((api) => {
      if (cancelled || !containerRef.current) {
        return;
      }
      if (!api) {
        onLoadErrorRef.current?.();
        return;
      }
      const id = api.render(containerRef.current, {
        sitekey: siteKey,
        theme,
        callback: (token) => onTokenChangeRef.current(token),
        "expired-callback": () => onTokenChangeRef.current(""),
        "timeout-callback": () => onTokenChangeRef.current(""),
        "error-callback": () => onTokenChangeRef.current(""),
      });
      widgetIdRef.current = id;
    });

    return () => {
      cancelled = true;
      if (widgetIdRef.current && window.turnstile) {
        try {
          window.turnstile.remove(widgetIdRef.current);
        } catch {
          // Ignore teardown errors if the container was already detached.
        }
        widgetIdRef.current = null;
      }
    };
  }, [siteKey, theme]);

  useEffect(() => {
    if (resetCounter > 0 && widgetIdRef.current && window.turnstile) {
      try {
        window.turnstile.reset(widgetIdRef.current);
      } catch {
        // Ignore reset failures if the widget is not mounted.
      }
    }
  }, [resetCounter]);

  return <div className="min-h-[65px]" data-slot="turnstile-widget" ref={containerRef} />;
}

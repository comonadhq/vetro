import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { renderToStaticMarkup } from "react-dom/server";

import { SiteFooter } from "@/components/site-footer";
import { llmsTxt } from "@/lib/llms";
import { publicRelease } from "@/lib/test-release";
import { specsRows, websiteAnalyticsNote } from "@/lib/page-copy";
import { plausibleScript } from "@/lib/plausible";

test("plausible loads only in production and defaults the domain", () => {
  const localProduction: { readonly NODE_ENV?: string; readonly VERCEL_ENV?: string } = {
    NODE_ENV: "production",
  };
  const preview: { readonly NODE_ENV?: string; readonly VERCEL_ENV?: string } = {
    NODE_ENV: "production",
    VERCEL_ENV: "preview",
  };
  assert.equal(plausibleScript({}), null);
  assert.equal(plausibleScript(localProduction), null);
  assert.equal(plausibleScript({ VERCEL_ENV: "development" }), null);
  assert.equal(plausibleScript(preview), null);

  const script = plausibleScript({ VERCEL_ENV: "production" });
  assert.ok(script);
  assert.equal(script.domain, "vetro.comonad.co.uk");
  assert.equal(script.strategy, "afterInteractive");
  assert.equal(script.src, "https://plausible.io/js/script.outbound-links.file-downloads.js");
  assert.equal(
    plausibleScript({ VERCEL_ENV: "production", PLAUSIBLE_DOMAIN: "stats.example" })?.domain,
    "stats.example",
  );
  assert.equal(
    plausibleScript({ VERCEL_ENV: "production", PLAUSIBLE_DOMAIN: "   " })?.domain,
    "vetro.comonad.co.uk",
  );
});

test("the root layout mounts the deferred plausible script", () => {
  const layout = readFileSync("src/app/layout.tsx", "utf8");
  const component = readFileSync("src/components/plausible-analytics.tsx", "utf8");
  assert.match(layout, /<PlausibleAnalytics\s*\/>/);
  assert.match(component, /from "next\/script"/);
  assert.match(component, /strategy=\{script\.strategy\}/);
  assert.doesNotMatch(component, /beforeInteractive/);
  assert.match(component, /if \(script === null\) \{\s*return null;/);
});

test("the hero image preload stays the LCP path", () => {
  const hero = readFileSync("src/components/home/hero.tsx", "utf8");
  const screen = readFileSync("src/components/theme-screen.tsx", "utf8");
  assert.match(hero, /priority/);
  assert.match(hero, /client-workspace-trackpad-light\.webp/);
  assert.match(screen, /rel="preload"/);
  assert.match(screen, /fetchPriority="high"/);
});

test("a content security policy allows plausible when the site sets one", () => {
  const config = readFileSync("next.config.ts", "utf8");
  if (!/Content-Security-Policy/i.test(config)) {
    return;
  }
  assert.match(config, /script-src[^"']*https:\/\/plausible\.io/);
  assert.match(config, /connect-src[^"']*https:\/\/plausible\.io/);
});

test("website copy says the site uses cookieless plausible and the app privacy line does not", () => {
  assert.match(websiteAnalyticsNote, /Plausible/);
  assert.match(websiteAnalyticsNote, /page views/i);
  assert.match(websiteAnalyticsNote, /outbound link clicks/i);
  assert.match(websiteAnalyticsNote, /file downloads/i);
  assert.match(websiteAnalyticsNote, /no cookies/i);
  assert.match(websiteAnalyticsNote, /no personal data/i);
  assert.match(websiteAnalyticsNote, /daily visitor identifier/i);
  assert.match(websiteAnalyticsNote, /IP address/i);
  assert.match(websiteAnalyticsNote, /user agent/i);
  assert.match(websiteAnalyticsNote, /discards the raw values/i);
  assert.doesNotMatch(websiteAnalyticsNote, /no telemetry/i);
  assert.ok(renderToStaticMarkup(<SiteFooter />).includes(websiteAnalyticsNote));
  assert.ok(llmsTxt(publicRelease()).includes(websiteAnalyticsNote));
  const account = specsRows.find((row) => row.label === "Account");
  assert.ok(account);
  assert.match(account.value, /None for Vetro/);
  assert.ok(specsRows.every((row) => !/Plausible/i.test(row.value)));
});

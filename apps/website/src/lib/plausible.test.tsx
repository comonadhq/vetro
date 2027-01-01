import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import { renderToStaticMarkup } from "react-dom/server";

import { metadata as confirmPageMetadata } from "@/app/waitlist/confirm/page";
import { PlausibleScriptTag } from "@/components/plausible-script-tag";
import { SiteFooter } from "@/components/site-footer";
import { llmsTxt } from "@/lib/llms";
import { publicRelease } from "@/lib/test-release";
import { specsRows, websiteAnalyticsNote } from "@/lib/page-copy";
import { countsVisitsTo, plausibleScript } from "@/lib/plausible";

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

test("the analytics never get the address of the confirm page, which holds the email address of the person [control:site-analytics-no-email]", () => {
  assert.equal(countsVisitsTo("/"), true);
  assert.equal(countsVisitsTo("/guides"), true);
  assert.equal(countsVisitsTo("/waitlist/confirm"), false);
  assert.equal(countsVisitsTo(null), false);
  const tag = readFileSync("src/components/plausible-script-tag.tsx", "utf8");
  assert.match(tag, /useState\(\(\) => countsVisitsTo\(pathname\)\);\s*if \(!isCounted\) \{\s*return null;/);
  const script = plausibleScript({ VERCEL_ENV: "production" });
  assert.ok(script);
  assert.equal(renderToStaticMarkup(<PlausibleScriptTag script={script} />), "");
  assert.equal(confirmPageMetadata.referrer, "no-referrer");

  const layout = readFileSync("src/app/waitlist/confirm/layout.tsx", "utf8");
  assert.match(layout, /<FullPageLinks>\{children\}<\/FullPageLinks>/);
  const links = readFileSync("src/components/full-page-links.tsx", "utf8");
  assert.match(links, /onClickCapture=\{leaveTheLinkToTheBrowser\}/);
  assert.match(links, /closest\("a"\)\) \{\s*event\.stopPropagation\(\);/);
});

test("the root layout mounts the deferred plausible script", () => {
  const layout = readFileSync("src/app/layout.tsx", "utf8");
  const component = readFileSync("src/components/plausible-analytics.tsx", "utf8");
  const tag = readFileSync("src/components/plausible-script-tag.tsx", "utf8");
  assert.match(layout, /<PlausibleAnalytics\s*\/>/);
  assert.match(tag, /from "next\/script"/);
  assert.match(tag, /strategy=\{script\.strategy\}/);
  assert.doesNotMatch(tag, /beforeInteractive/);
  assert.match(component, /if \(script === null\) \{\s*return null;/);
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
  assert.match(websiteAnalyticsNote, /Plausible Analytics/);
  assert.match(websiteAnalyticsNote, /page views/i);
  assert.match(websiteAnalyticsNote, /outbound link clicks/i);
  assert.match(websiteAnalyticsNote, /file downloads/i);
  assert.match(websiteAnalyticsNote, /no cookies/i);
  assert.match(websiteAnalyticsNote, /does not store information on your device/i);
  assert.match(websiteAnalyticsNote, /daily identifier/i);
  assert.match(websiteAnalyticsNote, /IP address/i);
  assert.match(websiteAnalyticsNote, /user agent/i);
  assert.match(websiteAnalyticsNote, /discards the raw values/i);
  assert.match(websiteAnalyticsNote, /processor/i);
  assert.doesNotMatch(websiteAnalyticsNote, /no telemetry/i);
  assert.ok(renderToStaticMarkup(<SiteFooter />).includes(websiteAnalyticsNote));
  assert.ok(llmsTxt(publicRelease()).includes(websiteAnalyticsNote));
  const account = specsRows.find((row) => row.label === "Account");
  assert.ok(account);
  assert.match(account.value, /None for Vetro/);
  assert.ok(specsRows.every((row) => !/Plausible/i.test(row.value)));
});

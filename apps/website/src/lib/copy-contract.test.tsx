import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { existsSync, readdirSync, readFileSync, statSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";
import { renderToStaticMarkup } from "react-dom/server";

import GuidesLayout from "@/app/guides/layout";
import NotFound from "@/app/not-found";
import MacDownloadPage from "@/app/mac/page";
import PrivacyLayout from "@/app/privacy/layout";
import PrivacyPolicyPage, { metadata as privacyPageMetadata } from "@/app/privacy/page";
import SupportLayout from "@/app/support/layout";
import SupportPage, { metadata as supportPageMetadata } from "@/app/support/page";
import { GuideArticle } from "@/components/guide-article";
import { DownloadBand } from "@/components/home/download-band";
import { Hero } from "@/components/home/hero";
import { HomeSections } from "@/components/home/home-sections";
import { Specs } from "@/components/home/specs";
import { RichText } from "@/components/rich-text";
import { SiteFooter } from "@/components/site-footer";
import { nextNotes } from "@/lib/changelog";
import { plans } from "@/lib/features";
import { faqAnswerText, faqs } from "@/lib/faq";
import { guideScreenPath, guideScreens } from "@/lib/guide-screens";
import { guideIndexSlugs } from "@/lib/guide-topics";
import { formatUpdated, guideBySlug, guidePublished, guideStepsHeading, guideUpdated, guides } from "@/lib/guides";
import { faqPageJsonLd, homeJsonLd, softwareApplicationJsonLd } from "@/lib/json-ld";
import { landingScreens } from "@/lib/landing-screens";
import { llmsFullTxt, llmsTxt } from "@/lib/llms";
import { startsMacDownload } from "@/lib/mac-download";
import type { MacRelease } from "@/lib/mac-release";
import { socialMetadata } from "@/lib/metadata";
import {
  abilityBlocks,
  codePoints,
  downloadBody,
  heroBeta,
  heroFinePrint,
  heroLead,
  heroProofPoints,
  macAppTabs,
  routeCards,
  specsRows,
  steps,
  websiteAnalyticsNote,
  whereItems,
} from "@/lib/page-copy";
import { fact, releaseGuide, releaseRuns, releaseText } from "@/lib/release-copy";
import { phoneRelease, type PhoneRelease } from "@/lib/phone-release";
import { plainText } from "@/lib/rich-text";
import { privacyPolicy } from "@/lib/privacy-policy";
import { support } from "@/lib/support";
import { lockScreenRule } from "@/lib/technical-copy";
import { dmgUrl, releasePageUrl, site } from "@/lib/site";
import { publicRelease } from "@/lib/test-release";
import { buildPlate } from "@/lib/waitlist/blueprint";
import { defaultPlateChoices, workflowFocusOptions } from "@/lib/waitlist/schema";
import sitemap from "@/app/sitemap";

import nextConfig from "../../next.config";

const release = publicRelease();
const macBeta: MacRelease = { version: "1.0.0-rc.14", isBeta: true, publishedOn: "2026-12-30", minimumMacOS: 27 };
const macFinal: MacRelease = { version: "1.0.0", isBeta: false, publishedOn: "2027-01-04", minimumMacOS: 27 };

function guideMarkup(slug: string, shown = release, phone = phoneRelease): string {
  const guide = guideBySlug(slug);
  assert.ok(guide, slug);
  return renderToStaticMarkup(<GuideArticle guide={releaseGuide(guide, shown, phone)} />);
}

test("the guides show the controls on each screen and the route to both keyboards", () => {
  const phone = visibleText(guideMarkup("control-mac-from-iphone"));
  const pad = visibleText(guideMarkup("control-mac-from-ipad"));
  const keys = visibleText(guideMarkup("use-iphone-as-mac-trackpad-and-keyboard"));
  const displays = visibleText(guideMarkup("vetro-display-and-windows"));
  assert.match(phone, /iPhone Duo, choose a Mac in the list/);
  assert.match(pad, /iPad Keyboard/);
  assert.match(pad, /physical keyboard/);
  assert.match(pad, /globe/);
  assert.match(landingScreens.ipadWorkspace.alt, /globe/);
  assert.match(landingScreens.keyboard.alt, /globe/);
  assert.match(keys, /iPhone Keyboard/);
  assert.match(keys, /Mac Keyboard/);
  assert.match(displays, /Vetro button and choose the display/);
  assert.match(displays, /Open Windows/);
  assert.doesNotMatch([phone, pad, keys, displays].join(" "), /input switch/i);
  for (const control of ["Keyboard", "Windows", "This Mac"]) {
    assert.ok(landingScreens.workspaceControls.alt.includes(control), control);
  }
});

test("the pairing walkthrough shows the guide-link QR and hides manual pairing details", () => {
  const markup = guideMarkup("pair-iphone-and-mac", macFinal);
  const step = [...markup.matchAll(/<li\b[^>]*>([\s\S]*?)<\/li>/g)]
    .map((match) => match[1] ?? "")
    .find((item) => item.includes("<figure") && item.includes("host-pair-device-guide-qr-light.webp"));
  assert.ok(step, "the pairing instructions need an illustrated step");
  assert.match(step, /host-pair-device-guide-qr-dark\.webp/);
  assert.match(step, /alt="[^"]+QR code that opens the pairing guide[^"]*"/);
  assert.match(markup, /host-pair-device-manual-redacted-light\.webp/);
  assert.match(markup, /host-pair-device-manual-redacted-dark\.webp/);
  for (const name of ["host-pair-device", "host-pair-device-manual"]) {
    for (const theme of ["light", "dark"]) {
      assert.equal(existsSync(join("public", "screens", `${name}-${theme}.webp`)), false);
    }
  }
  const captions = [...step.matchAll(/<figcaption\b[^>]*>(.*?)<\/figcaption>/g)];
  const firstCaption = captions[0]?.[1];
  assert.ok(firstCaption !== undefined);
  assert.ok(llmsFullTxt(macFinal).includes(visibleText(firstCaption)));
});

test("the Tailscale setup step on the mounted home page shows the sign-in action", () => {
  const markup = renderToStaticMarkup(<HomeSections release={macFinal} />);
  const step = [...markup.matchAll(/<li\b[^>]*>([\s\S]*?)<\/li>/g)]
    .map((match) => match[1] ?? "")
    .find((item) => item.includes("Sign in to Tailscale on both devices"));
  assert.ok(step, "the mounted home page needs a Tailscale setup step");
  assert.match(step, /click Sign In to Tailscale/);
  assert.match(step, phoneRelease === "beta" ? /tap Sign in to your tailnet/ : /tap Sign In to Tailscale/);
  assert.match(step, /Sign In Here when a connected local Mac offers sign-in approval/);
  assert.doesNotMatch(step, /Optional/);
});

test("guide figures have both theme assets and each guide is listed once", () => {
  for (const screen of Object.values(guideScreens)) {
    assert.ok(screen.alt.trim(), screen.name);
    assert.ok(screen.caption.trim(), screen.name);
    for (const theme of ["light", "dark"] as const) {
      const path = join("public", guideScreenPath(screen, theme));
      const bytes = readFileSync(path);
      assert.ok(bytes.length > 1024, path);
      assert.equal(bytes.toString("ascii", 0, 4), "RIFF", path);
      assert.equal(bytes.toString("ascii", 8, 12), "WEBP", path);
    }
  }
  assert.deepEqual([...guideIndexSlugs].sort(), guides.map(({ slug }) => slug).sort());
});

function releaseTexts(shown: MacRelease): readonly string[] {
  return [
    renderToStaticMarkup(<HomeSections release={shown} />),
    renderToStaticMarkup(<MacDownloadPage />),
    ...guides.map((guide) => guideMarkup(guide.slug, shown)),
    llmsTxt(shown),
    llmsFullTxt(shown),
    JSON.stringify(homeJsonLd(shown)),
    ...guides.map((guide) => `${guide.title} ${guide.documentTitle} ${guide.description}`),
  ];
}

const p1Slugs = [
  "use-mac-without-opening-router-ports",
  "do-i-need-tailscale",
  "control-mac-from-ipad",
  "control-mac-mini-without-a-monitor",
] as const;

function walk(dir: string): string[] {
  return readdirSync(dir).flatMap((entry) => {
    const path = join(dir, entry);
    return statSync(path).isDirectory() ? walk(path) : [path];
  });
}

function visibleText(markup: string) {
  return markup
    .replaceAll(/<[^>]+>/g, "")
    .replaceAll("&amp;", "&")
    .replaceAll("&#x27;", "'")
    .replaceAll("&quot;", '"')
    .replaceAll("&apos;", "'")
    .replaceAll("&#39;", "'")
    .replaceAll(/\s+/g, " ")
    .trim();
}

test("home title, description, and h1", () => {
  assert.equal(site.title, "Open-source Mac remote: approve requests from iPhone | Vetro");
  assert.ok(site.title.length <= 60);
  assert.equal(
    site.description,
    "Open-source Mac remote for iPhone and iPad. Approve requests while away, ask by voice at your Mac. $24.99 a year with 3 free days, or $49.99 once.",
  );
  assert.ok(site.description.length <= 155);
  assert.equal(site.h1, "Your Mac asks. You decide from your iPhone.");
  const hero = renderToStaticMarkup(<Hero release={release} />);
  assert.match(hero, /<h1[^>]*>Your Mac asks\. You decide from your iPhone\.<\/h1>/);
  for (const version of [release, macFinal]) {
    const home = visibleText(renderToStaticMarkup(<HomeSections release={version} />));
    assert.doesNotMatch(home, /Mac voice arrives|doesn't include Mac voice|Vetro must be open on your phone/i);
    assert.match(home, /Ask Vetro on This Mac/);
    assert.match(home, /same Apple Account/);
    assert.match(home, /reconnect and review/i);
    assert.match(home, phoneRelease === "beta" ? /isn't on the App Store yet/ : /is on the App Store as/);
  }
  const preloads = [...hero.matchAll(/<link\b[^>]*>/g)]
    .map((match) => match[0])
    .filter((tag) => tag.includes('rel="preload"'));
  const hrefs = [...new Set(preloads.map((tag) => /href="([^"]+)"/.exec(tag)?.[1]))];
  assert.deepEqual(hrefs.sort(), [
    "/clips/clip-narrow-dark.webp",
    "/clips/clip-narrow-light.webp",
    "/clips/clip-wide-dark.webp",
    "/clips/clip-wide-light.webp",
  ]);
  const home = readFileSync("src/components/home/home-sections.tsx", "utf8");
  const order = [
    "<Hero",
    "<ApprovalBand",
    "<MacVoiceBand",
    "<RoutesCanvasBand",
    "<CommandsAskBand",
    "<PointerTouchBand",
    "<BentoHardwareBand",
    "<MacSpotlight",
    "<SetupBlueprintBand",
    "<Plans",
    "<CodeSection",
    "<Specs",
    "<Faq",
    "<GuidesSection",
    "<DownloadBand",
  ];
  let at = -1;
  for (const tag of order) {
    const next = home.indexOf(tag);
    assert.ok(next > at, tag);
    at = next;
  }
});

function protocolVersion(swiftSource: string): number {
  const match = /currentProtocolVersion: UInt16 = (\d+)/.exec(swiftSource);
  assert.ok(match?.[1], "currentProtocolVersion is missing");
  return Number(match[1]);
}

test("the newest Mac release uses the protocol of the current Client and the live update feed [control:site-offer-protocol]", () => {
  const tag = `v${release.version}`;
  const protocolSource = "Sources/CoreProtocol/ControlMessage.swift";
  const released = execFileSync("git", ["show", `${tag}:${protocolSource}`], { encoding: "utf8" });
  const current = readFileSync(join("..", "..", protocolSource), "utf8");
  assert.equal(protocolVersion(released), protocolVersion(current));
  const releasedConfig = execFileSync("git", ["show", `${tag}:Config/Base.xcconfig`], { encoding: "utf8" });
  assert.match(releasedConfig, /^VETRO_SPARKLE_FEED_URL = https:\/\$\(\)\/vetro\.comonad\.co\.uk\/appcast\.xml$/m);
  assert.equal(site.appcastUrl, "https://vetro.comonad.co.uk/appcast.xml");
});

test("no page and no text file has a typed version or a text that waits for its release [control:site-no-typed-version]", () => {
  const releaseLinks = (markup: string) =>
    [...markup.matchAll(/href="([^"]*(?:\/releases|\/download\/)[^"]*)"/g)].map((match) => match[1]);
  const band = renderToStaticMarkup(<DownloadBand release={release} />);
  assert.deepEqual(releaseLinks(band), [site.downloadPath, releasePageUrl(release.version)]);
  const footer = renderToStaticMarkup(<SiteFooter />);
  assert.deepEqual(releaseLinks(footer), [site.downloadPath, site.releasesUrl]);
  assert.match(footer, /href="https:\/\/vetro\.comonad\.co\.uk\/appcast\.xml"/);
  assert.equal(
    dmgUrl(release.version),
    `https://github.com/comonadhq/vetro/releases/download/v${release.version}/VetroHost-${release.version}.dmg`,
  );
  const typed = walk("src")
    .filter((file) => /\.tsx?$/.test(file) && !/\.test\.tsx?$/.test(file))
    .filter((file) => file !== join("src", "lib", "changelog.ts"))
    .filter((file) => /\d+\.\d+\.\d+-(beta|rc)|macOS 2\d|iPadOS 2\d|public beta, version/.test(readFileSync(file, "utf8")));
  assert.deepEqual(typed, []);
  for (const markup of releaseTexts(release)) {
    for (const waiting of Object.values(fact)) {
      assert.ok(!markup.includes(waiting), waiting);
    }
    assert.doesNotMatch(markup, /\{while(Mac|Phone)Beta\|/);
  }
  assert.ok(releaseTexts(release)[0]?.includes(release.version));
  assert.doesNotMatch(heroFinePrint, /VetroHost/);
  assert.match(heroBeta, /isn't on the App Store yet/);
});

test("the texts about the Mac app change with its release, and the phone app keeps its own need [control:site-release-words]", () => {
  const before = releaseTexts(macBeta).join("\n");
  const after = releaseTexts(macFinal).join("\n");
  assert.match(before, /This is a public beta/);
  const old = [/confirm the short setup/i, /Share by Itself/, /Show Manual Details/, /Click Sign in to your tailnet/i];
  const now = [/follow (its|the) setup/i, /No camera\?/, /Copy Pairing Link/, /Click Sign In to Tailscale and finish/];
  for (const shown of [before, after]) {
    for (const words of [...old, /Find a Step on the Screen/, /Approve Step/, /Start Hosting/]) {
      assert.doesNotMatch(shown, words);
    }
    for (const words of [...now, /turn on Ask Vetro/i]) {
      assert.match(shown, words);
    }
  }
  assert.doesNotMatch(after, /macOS 26|public beta/i);
  for (const sentence of after.split(/[<>\n]|(?<=[.!?])\s+/).filter((part) => /\bbeta\b/i.test(part))) {
    assert.match(sentence, /\bAsk\b|^Voice on your Mac · Beta$|^Connect Codex or OpenCode \(beta\)$/, sentence);
  }
  const phone = /iOS: "(\d+)\.0"/.exec(readFileSync("../../project.yml", "utf8"))?.[1];
  assert.equal(String(site.minimumIOS), phone);
  for (const text of [before, after]) {
    assert.ok(text.includes(`iOS ${phone} or iPadOS ${phone} or later`));
  }
});

test("a Mac release changes no text about the phone app, and the App Store release changes them all [control:site-phone-release]", () => {
  const texts = (shown: MacRelease, phone: PhoneRelease) =>
    visibleText([...guides.map(({ slug }) => guideMarkup(slug, shown, phone)), llmsFullTxt(shown, phone)].join("\n"));
  const old = [
    /open Vetro → Settings → Security/i,
    /Connection Check/,
    /turn on Vetro Display/i,
    /Clipboard Sync/,
    /tap Sign in to your tailnet/,
    /isn't on the App Store yet/,
  ];
  const now = [
    /open Vetro → Settings → Privacy/i,
    /Check Again/,
    /turn on Fit to iPhone/,
    /Copy From Mac/,
    /tap Use It Anywhere/,
    /is on the App Store/,
  ];
  const [macOnly, both] = [texts(macFinal, "beta"), texts(macFinal, "app-store")];
  for (const words of old) {
    assert.match(macOnly, words);
    assert.doesNotMatch(both, words);
  }
  for (const words of now) {
    assert.match(both, words);
    assert.doesNotMatch(macOnly, words);
  }
  for (const words of [/click Sign In to Tailscale/i, /No camera\?/, /Click Remove beside the device/]) {
    assert.match(macOnly, words);
  }
});

test("each text that turns on Fit first opens a window on the Mac [control:site-fit-window]", () => {
  const steps = walk("src")
    .filter((file) => /\.tsx?$/.test(file) && !/\.test\.tsx?$/.test(file))
    .flatMap((file) => readFileSync(file, "utf8").match(/"[^"\n]*turn on Fit to iPhone/gi) ?? []);
  assert.equal(steps.length, 3);
  for (const step of steps) {
    assert.match(step, /open a window .*turn on Fit to iPhone/i);
  }
});

test("the guide for a Mac with no monitor names the button of the message [control:site-no-monitor]", () => {
  const guide = guides.filter((each) => each.slug === "control-mac-mini-without-a-monitor");
  const copy = guide.flatMap((each) => copyStrings(releaseGuide(each, macFinal, "app-store"))).join(" ");
  assert.match(copy, /If Vetro says that the Mac has no display, tap Fit to iPhone, or Fit to iPad on an iPad\./);
});

test("a guide finishes the sign-in on the phone, and names the page on the Mac only when Vetro asks for it [control:site-sign-in-place]", () => {
  const copy = guides.flatMap((guide) => copyStrings(releaseGuide(guide, macFinal, "app-store")));
  const signIn = copy.filter((text) => /Connect This iPhone|Open Sign-In Page/.test(text));
  assert.equal(signIn.length, 2);
  for (const text of signIn) {
    assert.match(text, /tap Connect This iPhone and finish the sign-in on the iPhone with the same account\./);
    assert.match(text, /If Vetro asks you to click Open Sign-In Page on the Mac, finish it there instead\./);
  }
});

test("each place that presents Ask says that it is in beta, before and after 1.0 [control:site-ask-beta]", () => {
  for (const shown of [macBeta, macFinal]) {
    const home = visibleText(renderToStaticMarkup(<HomeSections release={shown} />));
    assert.match(home, /Voice on your Mac · Beta/);
    assert.match(home, /Ask Vetro is in beta\. It can choose the wrong control, so look at each step before you approve it\./);
    assert.match(home, /Exact-name Ask · Beta/);
    assert.match(home, /Ask Vetro and Mac voice \(beta\)/);
  }
  const voice = nextNotes.groups.find(({ title }) => title === "Voice and approvals");
  assert.ok(voice?.items.some((item) => /^Ask Vetro is in beta\./.test(item)));
});

test("the guide for a coding assistant gives both exact commands and says beta [control:site-assistant-guide]", () => {
  const slug = "connect-codex-or-opencode";
  const helper = '"/Applications/Vetro for Mac.app/Contents/Helpers/VetroAsk" --mcp';
  for (const shown of [macBeta, macFinal]) {
    const page = visibleText(guideMarkup(slug, shown));
    for (const copy of [page, llmsFullTxt(shown)]) {
      assert.ok(copy.includes(`codex mcp add vetro -- ${helper}`));
      assert.ok(copy.includes(`opencode mcp add --global vetro -- ${helper}`));
    }
    assert.match(page, /Ask Vetro is in beta\./);
    assert.match(page, /newer than 1\.0\.0-rc\.15/);
    assert.match(page, /Approval of commands on your phone is a different function, and it works with Claude Code only\./);
  }
  const guide = guideBySlug(slug);
  assert.ok(guide);
  assert.equal(guidePublished(guide), "2027-01-01");
  const address = `${site.url}/guides/${slug}`;
  assert.ok(sitemap().some(({ url }) => url === address));
  const linked = (shown: MacRelease) =>
    workflowFocusOptions.filter((workflow) =>
      buildPlate({ ...defaultPlateChoices, workflow }, shown).steps.some(({ detail }) => detail.includes(address)),
    );
  assert.deepEqual(linked(macFinal), ["agents"]);
  assert.deepEqual(linked({ ...macBeta, version: "1.0.0-rc.15" }), []);
});

test("a guide shows a picture only when the offered app has that page [control:site-guide-pictures]", () => {
  const pictures = (shown: MacRelease, phone: PhoneRelease) =>
    ["client-settings-privacy", "client-privacy-lock", "host-devices"].filter((name) =>
      guideMarkup("protect-vetro-with-privacy-lock", shown, phone).includes(`${name}-light.webp`),
    );
  assert.deepEqual(pictures(macBeta, "beta"), ["host-devices"]);
  assert.deepEqual(pictures(macFinal, "beta"), ["host-devices"]);
  assert.deepEqual(pictures(macFinal, "app-store"), ["client-settings-privacy", "client-privacy-lock", "host-devices"]);
  for (const shown of [macBeta, macFinal]) {
    assert.match(guideMarkup("pair-iphone-and-mac", shown, "beta"), /host-pair-device-guide-qr-light\.webp/);
  }
  assert.doesNotMatch(llmsFullTxt(macFinal, "beta"), /Choose when Vetro asks for Face ID or Touch ID\./);
  assert.match(llmsFullTxt(macFinal, "app-store"), /Choose when Vetro asks for Face ID or Touch ID\./);
});

test("software application offers match the on-page prices", () => {
  const data = softwareApplicationJsonLd(release);
  assert.equal(data.name, "Vetro for Mac");
  assert.equal(data.operatingSystem, `macOS ${release.minimumMacOS} or later`);
  assert.equal(data.softwareVersion, release.version);
  assert.equal(data.downloadUrl, `${site.url}${site.downloadPath}`);
  const prices = data.offers.map((offer) => offer.price);
  assert.deepEqual(prices, ["0", "24.99", "49.99"]);
  assert.ok(data.offers.every((offer) => offer.priceCurrency === "USD"));
  const macOffer = data.offers[0];
  assert.ok(macOffer);
  assert.equal("availability" in macOffer ? macOffer.availability : undefined, "https://schema.org/InStock");
  for (const offer of data.offers.slice(1)) {
    assert.equal("availability" in offer, false, "pre-launch iOS offers must not claim InStock while heroBeta says not on App Store yet");
  }
  assert.equal("aggregateRating" in data, false);
  const paidPlan = plans.find((plan) => plan.title === "Vetro for iPhone and iPad");
  const priceAnswer = faqs.find((item) => item.question === "What does Vetro cost?");
  assert.ok(paidPlan);
  assert.ok(priceAnswer);
  for (const visible of [plainText(paidPlan.body), faqAnswerText(priceAnswer)]) {
    assert.match(visible, /The 3 free days come with the yearly plan/);
    for (const price of prices.filter((price) => price !== "0")) {
      assert.ok(visible.includes(`$${price}`), `${price} in ${visible}`);
    }
  }
});

test("faq json-ld matches the visible answer text", () => {
  const entity = faqPageJsonLd(release).mainEntity;
  assert.equal(entity.length, faqs.length);
  for (const item of faqs) {
    const markup = renderToStaticMarkup(
      <p>
        <RichText runs={releaseRuns(item.answer, release)} />
      </p>,
    );
    const visible = visibleText(markup);
    assert.equal(visible, releaseText(faqAnswerText(item), release));
    const question = entity.find((entry) => entry.name === item.question);
    assert.ok(question);
    assert.equal(question.acceptedAnswer.text, visible);
  }
});

test("feature answers have no release-status label [control:site-faq-labels]", () => {
  const shipped = [
    "Can I check disk space and clear caches from my phone?",
    "Can I use a Mac mini that has no monitor?",
    "Can I reach my Mac away from home without the Tailscale app?",
  ];
  for (const item of faqs) {
    const answer = faqAnswerText(item);
    assert.doesNotMatch(answer, /Coming in 1\.0/, item.question);
    assert.doesNotMatch(answer, /Later You can/, item.question);
    assert.doesNotMatch(answer, /\bLater\b/, item.question);
    if (shipped.includes(item.question)) {
      assert.match(answer, /^Yes\./, item.question);
    }
  }
  const power = faqs.find((item) => item.question === "What can I do about sleep, lock and keeping the Mac awake?");
  assert.ok(power);
  const powerAnswer = faqAnswerText(power);
  assert.match(powerAnswer, /keeps the Mac awake/);
  assert.match(powerAnswer, /lock the Mac/);
  assert.match(powerAnswer, /put it to sleep/);
  assert.doesNotMatch(powerAnswer, /\bwake\b/);
  const files = walk("src").filter((file) => (file.endsWith(".ts") || file.endsWith(".tsx")) && !file.endsWith(".test.tsx"));
  for (const file of files) {
    const source = readFileSync(file, "utf8");
    assert.doesNotMatch(source, /Coming in 1\.0/i, file);
    assert.doesNotMatch(source, /no telemetry/i, file);
    assert.doesNotMatch(source, /Native speed/, file);
    assert.doesNotMatch(source, /fast trackpad/i, file);
  }
  assert.equal(
    specsRows.find((row) => row.label === "Planned later"),
    undefined,
  );
  const jsonLd = JSON.stringify(faqPageJsonLd(release));
  assert.doesNotMatch(jsonLd, /Later You can/);
  assert.doesNotMatch(jsonLd, /Coming in 1\.0/);
});

type LabelledCopy = { readonly text: string; readonly availability: unknown };

function labelledCopy(value: unknown, inherited?: unknown): LabelledCopy[] {
  if (Array.isArray(value)) {
    return value.flatMap((entry) => labelledCopy(entry, inherited));
  }
  if (value === null || typeof value !== "object") {
    return [];
  }
  const availability = "availability" in value ? value.availability : inherited;
  const own: LabelledCopy[] = [];
  if ("text" in value && typeof value.text === "string") {
    own.push({ text: value.text, availability });
  }
  if ("title" in value && typeof value.title === "string") {
    own.push({ text: value.title, availability });
  }
  if ("value" in value && typeof value.value === "string") {
    own.push({ text: value.value, availability });
  }
  return [...own, ...Object.values(value).flatMap((entry) => labelledCopy(entry, availability))];
}

function laterCopy(value: unknown): string[] {
  if (Array.isArray(value)) {
    return value.flatMap(laterCopy);
  }
  if (value === null || typeof value !== "object") {
    return [];
  }
  if ("availability" in value && value.availability === "later") {
    return [copyStrings(value).join(" ")];
  }
  return Object.values(value).flatMap(laterCopy);
}

test("version 1.0 features have no availability label, and wake is not offered [control:site-feature-labels]", () => {
  const copy = labelledCopy([
    heroLead,
    codePoints,
    routeCards,
    abilityBlocks,
    whereItems,
    macAppTabs,
    steps,
    plans,
    faqs,
    guides,
    specsRows,
  ]);
  const wake = copy.filter((item) => /\bwake\b/i.test(item.text));
  const tailscale = copy.filter((item) => /\bTailscale\b/.test(item.text));
  assert.equal(wake.length, 0);
  assert.ok(tailscale.length > 0);
  for (const item of copy) {
    assert.equal(item.availability, undefined, item.text);
  }
  for (const item of tailscale) {
    assert.equal(item.availability, undefined, item.text);
  }
  const specs = visibleText(renderToStaticMarkup(<Specs release={release} />));
  assert.doesNotMatch(specs, /Coming in 1\.0/);
  assert.doesNotMatch(specs, /\bLater\b/);
  assert.ok(specs.includes(releaseText(fact.macRelease, release)));
  const abilities = abilityBlocks.map((block) => plainText(block.body)).join(" ");
  assert.match(abilities, /keeps the Mac awake/);
  assert.match(abilities, /sleep or lock/);
  assert.match(abilities, /your speech stays on the device/);
  const laterLines = laterCopy([
    heroLead,
    codePoints,
    routeCards,
    abilityBlocks,
    whereItems,
    macAppTabs,
    steps,
    plans,
    faqs,
    guides,
    specsRows,
  ]);
  assert.equal(laterLines.length, 0);
  assert.match(specs, new RegExp(site.entityDefinition.slice(0, 40)));
});

test("all showcase, Mac app, iPad, and icon assets exist on disk", () => {
  const assetPaths = [
    ...Object.values(landingScreens).flatMap((screen) => [screen.lightSrc, screen.darkSrc]),
    ...macAppTabs.flatMap((tab) => [tab.lightSrc, tab.darkSrc]),
    "/icons/vetro-appicon-macos.svg",
    "/icons/vetro-appicon-ios.svg",
  ];
  for (const rel of assetPaths) {
    const full = join("public", rel.replace(/^\//, ""));
    assert.ok(existsSync(full), `Missing asset: ${full}`);
  }
});

test("the four guides are in the sitemap with their own titles", () => {
  const urls = sitemap().map((entry) => entry.url);
  for (const slug of p1Slugs) {
    const guide = guides.find((item) => item.slug === slug);
    assert.ok(guide);
    assert.ok(urls.includes(`${site.url}/guides/${slug}`));
    const meta = socialMetadata({
      title: guide.documentTitle,
      description: guide.description,
      path: `/guides/${slug}`,
      type: "article",
    });
    assert.equal(meta.openGraph && "title" in meta.openGraph ? meta.openGraph.title : undefined, guide.documentTitle);
    assert.equal(meta.twitter?.title, guide.documentTitle);
    assert.notEqual(guide.documentTitle, site.title);
  }
  assert.equal(
    guides.find((guide) => guide.slug === "use-mac-without-opening-router-ports")?.documentTitle,
    "Use your Mac remotely with no router ports | Vetro",
  );
  for (const guide of guides) {
    assert.ok(guide.documentTitle.length <= 60, `${guide.slug} ${guide.documentTitle.length}`);
    assert.ok(guideUpdated(guide) >= guidePublished(guide));
    assert.notEqual(guideStepsHeading(guide.slug), "Steps");
    assert.notEqual(guideStepsHeading(guide.slug), "Limits");
  }
  const meta = socialMetadata({
    title: "Mac remote control guides | Vetro for Mac",
    description: "How to control your Mac from an iPhone or iPad with Vetro: install, pair, reach it away from home, headless Mac minis and encryption.",
    path: "/guides",
  });
  const images = meta.openGraph && "images" in meta.openGraph ? meta.openGraph.images : undefined;
  assert.ok(Array.isArray(images));
  const image = images[0];
  assert.equal(typeof image === "object" && image && "width" in image ? image.width : undefined, 1200);
  assert.equal(typeof image === "object" && image && "height" in image ? image.height : undefined, 630);
  const twitterImages = meta.twitter?.images;
  assert.equal(Array.isArray(twitterImages) ? twitterImages[0] : twitterImages, "/guides/twitter-image");
  assert.equal(
    guides.find((guide) => guide.slug === "do-i-need-tailscale")?.description,
    "Not at home. Vetro uses your Wi-Fi on your own network. Away from home, sign in to Tailscale in Vetro, or use your own Cloudflare Tunnel.",
  );
});

test("visible copy leaves out the unsettled lines and the old technical wording", () => {
  const files = walk("src").filter((file) => file.endsWith(".ts") || file.endsWith(".tsx"));
  const banned = [
    /StoreKit/,
    /fallback prices/i,
    /AssistiveTouch/i,
    /plug in a screen/i,
    /15\.99|39\.99|[^0-9]7\.99|14\.99/,
    /[^0-9]9\.99|Tunnels plan/i,
    /no telemetry/i,
    /Native speed/,
    /fast trackpad/i,
    /Coming in 1\.0/i,
    /\bVetro\s+(?:Client|Host)\b/i,
    /signed\s+(?:update\s+)?(?:feed|appcast|xml)/i,
  ];
  for (const file of files) {
    if (file.endsWith(".test.ts") || file.endsWith(".test.tsx")) {
      continue;
    }
    const source = readFileSync(file, "utf8");
    for (const pattern of banned) {
      assert.doesNotMatch(source, pattern, file);
    }
    if (!file.endsWith("site.ts")) {
      assert.doesNotMatch(source, /VetroHost/, file);
    }
  }
  const layout = readFileSync("src/app/layout.tsx", "utf8");
  assert.doesNotMatch(layout, /ld\+json|softwareApplicationJsonLd/);
  const home = readFileSync("src/components/home/home-sections.tsx", "utf8");
  assert.match(home, /homeJsonLd/);
  const guidePage = readFileSync("src/components/guide-article.tsx", "utf8");
  assert.match(guidePage, /guideJsonLd/);
  assert.doesNotMatch(guidePage, /softwareApplicationJsonLd/);
});

function copyStrings(value: unknown): string[] {
  if (typeof value === "string") {
    return [value];
  }
  if (Array.isArray(value)) {
    return value.flatMap(copyStrings);
  }
  if (value !== null && typeof value === "object") {
    return Object.values(value).flatMap(copyStrings);
  }
  return [];
}

test("each guide that opens the Mac after the scan names the plan first", () => {
  const opens = copyStrings(guides).filter((copy) => /Your Mac opens/.test(copy));
  assert.equal(opens.length, 4);
  for (const copy of opens) {
    assert.match(copy, /Your Mac opens right after .*With no plan yet, Vetro first shows the plan\./);
  }
});

test("each text about the Lock Screen names the unlock that the owner can turn on", () => {
  const copy = [
    ...copyStrings(guides),
    ...faqs.map(faqAnswerText),
    ...whereItems.map((item) => plainText(item.body)),
    ...llmsTxt(release).split("\n"),
  ];
  const lockScreen = copy.filter((entry) => /Lock Screen/.test(entry));
  assert.ok(lockScreen.length > 0);
  for (const entry of lockScreen) {
    assert.match(entry, /a paired iPhone can unlock/i);
  }
  for (const entry of copy) {
    assert.doesNotMatch(entry, /(doesn't|does not) unlock the Mac/);
  }
});

test("each text that promises a check before an unlock names the choice that turns it off [control:unlock-check-choice]", () => {
  assert.match(lockScreenRule, /after Face ID or Touch ID\. You can turn this check off in Vetro on that iPhone\./);
  for (const file of ["README.md", "SECURITY.md"]) {
    const rules = readFileSync(join("..", "..", file), "utf8")
      .split("\n")
      .filter((line) => /un-opted-in Lock Screen/.test(line));
    assert.equal(rules.length, 1, file);
    assert.match(rules[0] ?? "", /choice Never/, file);
  }
});

test("the site offers one plan and no free Mac [control:site-one-plan]", () => {
  const oldOffers = [/Vetro Personal/, /free tier/i, /\bOne (paired )?Mac (is )?free/i, /Device Groups/, /plan requirement/i];
  const files = walk("src").filter((file) => /\.tsx?$/.test(file) && !/\.test\.tsx?$/.test(file));
  assert.ok(files.length > 0);
  for (const file of files) {
    const source = readFileSync(file, "utf8");
    for (const offer of oldOffers) {
      assert.doesNotMatch(source, offer, file);
    }
  }
});

test("the first page leads to no self-build guide [control:site-home-no-self-build]", () => {
  const home = renderToStaticMarkup(<HomeSections release={release} />);
  const links = [...home.matchAll(/href="([^"]+)"/g)].map((match) => match[1] ?? "");
  assert.ok(links.includes(site.githubUrl));
  assert.deepEqual(links.filter((href) => /build-vetro-yourself|self-build/.test(href)), []);
  assert.doesNotMatch(visibleText(home), /self-build|from source|build[^.]*\byourself\b/i);
});

test("each text about the free days gives them to the yearly plan", () => {
  const app = softwareApplicationJsonLd(release);
  const copy = [
    site.description,
    plainText(heroLead),
    ...heroProofPoints,
    downloadBody,
    ...specsRows.map((row) => row.value),
    ...plans.map((plan) => `${plan.price} ${plan.cadence} ${plainText(plan.body)}`),
    ...faqs.map(faqAnswerText),
    ...copyStrings(guides),
    ...llmsTxt(release).split("\n"),
    ...app.featureList,
    ...app.offers.map((offer) => offer.name),
    readFileSync("src/app/opengraph-image.tsx", "utf8"),
  ];
  const freeDays = copy.filter((entry) => /3 (free )?days/.test(entry));
  assert.ok(freeDays.length > 0);
  for (const entry of freeDays) {
    assert.match(entry, /yearly|\$24\.99 a year (after|with) 3 free days/i);
  }
});

test("the price stands before the download button [control:site-price-first]", () => {
  const sections = [
    renderToStaticMarkup(<Hero release={release} />),
    renderToStaticMarkup(<DownloadBand release={release} />),
    guideMarkup("install-vetro-on-mac"),
  ];
  for (const markup of sections) {
    const visible = visibleText(markup);
    const price = visible.indexOf("$24.99 a year");
    assert.ok(price >= 0, visible);
    assert.ok(price < visible.indexOf("Download for Mac"), visible);
  }
});

test("the privacy page, which the App Store app opens, links no home page, no guide, no source and no self-build [control:site-privacy-frame]", () => {
  const page = renderToStaticMarkup(
    <PrivacyLayout>
      <PrivacyPolicyPage />
    </PrivacyLayout>,
  );
  const links = [...page.matchAll(/href="([^"]+)"/g)].map((match) => match[1] ?? "");
  assert.ok(links.includes(`mailto:${site.securityEmail}`));
  assert.deepEqual(links.filter((href) => href.startsWith("/") || /guides|github|build|#code/.test(href)), []);
  assert.doesNotMatch(visibleText(page), /build from source|source on github|build vetro yourself/i);
  const otherPages = [<HomeSections key="home" release={release} />, <NotFound key="missing" />, <GuidesLayout key="guides">{null}</GuidesLayout>];
  for (const other of otherPages) {
    assert.match(renderToStaticMarkup(other), /Source on GitHub/);
  }
});

test("the support page, which the App Store opens, gives a contact and short answers with no source and no self-build [control:site-support-page]", () => {
  const page = renderToStaticMarkup(
    <SupportLayout>
      <SupportPage />
    </SupportLayout>,
  );
  const links = [...page.matchAll(/href="([^"]+)"/g)].map((match) => match[1] ?? "");
  assert.ok(links.includes(`mailto:${site.supportEmail}`));
  assert.deepEqual(links.filter((href) => /guides|github|build|#code/.test(href)), []);
  assert.deepEqual(links.filter((href) => href.startsWith("/")), ["/mac", "/privacy"]);
  assert.match(visibleText(page), /Comonad Limited/);
  assert.equal(support.answers.length, 6);
  for (const answer of support.answers) {
    assert.match(visibleText(page), new RegExp(answer.question.replace("?", "\\?")));
  }
  assert.equal(supportPageMetadata.alternates?.canonical, `${site.url}/support`);
  assert.ok(sitemap().some((entry) => entry.url === `${site.url}/support`));
  assert.match(renderToStaticMarkup(<SiteFooter />), /href="\/support"/);
  assert.match(llmsTxt(release), new RegExp(`${site.url.replaceAll(".", "\\.")}/support`));
});

test("the support page limits no tracking to the apps and says what the website counts [control:site-support-tracking]", () => {
  const answer = visibleText(renderToStaticMarkup(<SupportPage />));
  assert.match(answer, /The Vetro apps have no account, no ads and no tracking\./);
  assert.ok(answer.includes(websiteAnalyticsNote));
});

test("the support page names a way to restore that the page Plan has in each state [control:site-support-restore]", () => {
  const plan = readFileSync(join("..", "ClientApple", "UI", "Settings", "PlanSettingsView.swift"), "utf8");
  assert.match(plan, /case \.none, \.ended:\s+KitPrimaryButton\(title: PersonalUpgradeCopy\.seePricesLabel/);
  assert.match(plan, /case \.paymentFailed:\s+KitRow\(title: PersonalUpgradeCopy\.restoreLabel/);
  assert.match(plan, /case \.trial, \.yearly:\s+KitActionRow\([^\n]+\s+KitActionRow\(title: PersonalUpgradeCopy\.payOnceLabel, action: onOpenPlanPage\)/);
  const answer = support.answers.find(({ id }) => id === "plan");
  assert.ok(answer);
  assert.match(
    plainText(answer.answer),
    /then Plan\. Tap the one that you see: Restore Purchases, See Prices or Pay Once Instead\. On the page that opens, tap Restore Purchases\./,
  );
});

test("the short address downloads Vetro on a Mac and shows itself on each other device [control:site-mac-address]", () => {
  const macintosh = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.0 Safari/605.1.15";
  const iPhone = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_7 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/27.0 Mobile/15E148 Safari/604.1";
  const devices = [
    { name: "Mac", userAgent: macintosh, maxTouchPoints: 0, starts: true },
    { name: "iPad with the desktop user agent", userAgent: macintosh, maxTouchPoints: 5, starts: false },
    { name: "iPhone", userAgent: iPhone, maxTouchPoints: 5, starts: false },
  ];
  for (const { name, userAgent, maxTouchPoints, starts } of devices) {
    assert.equal(startsMacDownload({ userAgent, maxTouchPoints }), starts, name);
  }
  assert.equal(nextConfig.redirects, undefined);
  assert.match(readFileSync("src/app/mac/page.tsx", "utf8"), /<MacDownloadStart \/>/);
  const page = renderToStaticMarkup(<MacDownloadPage />);
  assert.match(visibleText(page), /Open this address on your Mac.*vetro\.comonad\.co\.uk\/mac/);
  const links = [...page.matchAll(/href="([^"]+)"/g)].map((match) => match[1] ?? "");
  assert.deepEqual(links, [site.downloadPath, `mailto:${site.securityEmail}`]);
});

test("the footer credits each Apple, Cloudflare, Tailscale and WireGuard mark that the site names [control:site-trademark-credit]", () => {
  const marks = [
    "Apple",
    "iPhone",
    "iPad",
    "iPadOS",
    "Mac",
    "Mac mini",
    "macOS",
    "Face ID",
    "Touch ID",
    "FileVault",
    "Bonjour",
    "CryptoKit",
    "App Store",
    "Safari",
    "Siri",
    "Mission Control",
    "Retina",
    "AirDrop",
    "Cloudflare",
    "Cloudflare Tunnel",
    "Cloudflare Access",
    "Tailscale",
    "WireGuard",
  ];
  const footer = visibleText(renderToStaticMarkup(<SiteFooter />));
  const credit = /Apple, .* Jason A\. Donenfeld\./.exec(footer)?.[0] ?? "";
  const copy = walk("src")
    .filter((file) => /\.tsx?$/.test(file) && !/\.test\.tsx?$/.test(file))
    .map((file) => readFileSync(file, "utf8"))
    .join("\n")
    .replace(credit, "");
  const named = marks.filter((mark) => new RegExp(`\\b${mark}\\b`).test(copy));
  assert.ok(named.includes("Tailscale"));
  const credited = [...credit.matchAll(/(?:^|\. )([^.]+?) (?:is|are) (?:a )?(?:registered )?(?:trademarks?|service mark) of/g)]
    .flatMap((match) => (match[1] ?? "").split(/,\s*(?:and\s+)?|\s+and\s+/))
    .filter((entry) => entry.length > 0);
  for (const mark of named) {
    assert.ok(credited.includes(mark), mark);
  }
  assert.match(credit, /trademarks of Apple Inc\., registered in the U\.S\. and other countries and regions/);
  assert.match(credit, /Cloudflare, Cloudflare Tunnel and Cloudflare Access are trademarks of Cloudflare, Inc\./);
  assert.match(credit, /Tailscale is a trademark of Tailscale Inc\./);
});

test("llms files, sitemap dates, language and structured data stay in sync", () => {
  const llms = llmsTxt(release);
  for (const guide of guides) {
    assert.match(llms, new RegExp(guide.slug));
  }
  assert.doesNotMatch(llms, /Coming in 1\.0/);
  assert.doesNotMatch(llms, /Later You can/);
  assert.doesNotMatch(llms, /no telemetry/i);
  assert.match(llms, /\$24\.99/);
  assert.match(llms, /\$49\.99/);
  const entries = sitemap();
  const lastModDay = (value: Date | string | undefined) => {
    if (value instanceof Date) {
      return value.toISOString().slice(0, 10);
    }
    return typeof value === "string" ? value.slice(0, 10) : "";
  };
  assert.ok(entries.every((entry) => entry.lastModified instanceof Date));
  assert.equal(lastModDay(entries[0]?.lastModified), site.homeUpdated);
  assert.ok(entries.every((entry) => lastModDay(entry.lastModified) !== "2026-12-05"));
  const iphone = guides.find((guide) => guide.slug === "control-mac-from-iphone");
  const added = guides.find((guide) => guide.slug === "cant-connect-to-my-mac");
  assert.ok(iphone);
  assert.ok(added);
  assert.equal(guidePublished(iphone), "2026-12-05");
  assert.equal(guidePublished(added), "2026-12-08");
  assert.equal(formatUpdated("2026-12-08"), "8 December 2026");
  const layout = readFileSync("src/app/layout.tsx", "utf8");
  assert.match(layout, /lang="en-GB"/);
  const graph = homeJsonLd(release);
  const types = graph.map((node) => node["@type"]);
  assert.ok(types.includes("Organization"));
  assert.ok(types.includes("WebSite"));
  assert.ok(types.includes("SoftwareApplication"));
  assert.equal("aggregateRating" in (graph.find((node) => node["@type"] === "SoftwareApplication") ?? {}), false);
  assert.match(readFileSync("src/app/guides/page.tsx", "utf8"), /ItemList|guidesIndexJsonLd/);
  assert.match(readFileSync("src/components/guide-article.tsx", "utf8"), /Updated /);
  assert.equal(site.appStoreName, "Vetro: Open-Source Mac Remote");
  assert.equal(site.appStoreSubtitle, "Open-source remote for Mac");
  assert.ok(site.appStoreName.length <= 30);
  assert.ok(site.appStoreSubtitle.length <= 30);
  assert.match(heroBeta, /Vetro: Open-Source Mac Remote/);
  assert.match(heroBeta, /isn't on the App Store yet/);
  assert.match(llms, /Open-source remote for Mac/);
});

test("the website exposes the privacy policy in sitemap, footer, and llms [control:site-privacy-policy]", () => {
  const urls = sitemap().map((entry) => entry.url);
  assert.ok(urls.includes(`${site.url}/privacy`), "sitemap must include /privacy");
  const footer = renderToStaticMarkup(<SiteFooter />);
  assert.match(footer, /href="\/privacy"/);
  assert.match(llmsTxt(release), new RegExp(`${site.url.replaceAll(".", "\\.")}/privacy`));

  const markup = renderToStaticMarkup(<PrivacyPolicyPage />);
  assert.match(markup, /<h1[^>]*>Privacy policy<\/h1>/);
  assert.match(visibleText(markup), /Updated 1 January 2027/);

  const sectionText = (id: string) => {
    const match = new RegExp(`<section[^>]*aria-labelledby="${id}"[^>]*>([\\s\\S]*?)<\\/section>`).exec(markup);
    assert.ok(match?.[1], `missing section ${id}`);
    return visibleText(match[1]);
  };

  const devices = sectionText("what-stays-on-your-devices");
  assert.match(devices, /Bonjour/);
  assert.match(devices, /login password in the macOS Keychain/);
  assert.match(devices, /activity log/i);
  assert.match(devices, /Mac microphone/);
  assert.match(devices, /window image/);
  const thirdParty = sectionText("third-party-services");
  assert.match(thirdParty, /private CloudKit database/);
  assert.match(thirdParty, /Apple Push Notification service/);
  assert.match(thirdParty, /A Mac needs your answer\./);
  assert.match(thirdParty, /routing address/);
  assert.match(thirdParty, /Hugging Face/);
  assert.match(thirdParty, /request details and your answer/i);
  assert.match(thirdParty, /device model/);
  assert.match(thirdParty, /Mac computer name/);
  assert.match(thirdParty, /custom node name/);
  assert.match(thirdParty, /IP addresses/);
  assert.match(thirdParty, /node keys/);
  assert.match(thirdParty, /Tailscale account/);
  assert.match(thirdParty, /Cloudflare Access/);
  assert.match(thirdParty, /Quick Tunnel without a Cloudflare account/);
  assert.doesNotMatch(thirdParty, /Vetro Personal/);
  assert.ok(
    thirdParty.includes(
      "when you open the payment page, check your plan, restore purchases, start the trial, or buy the plan, Vetro contacts Apple to load local prices and verify your plan. Apple handles each yearly subscription, with any free days, and each one-time purchase through the App Store.",
    ),
  );
  assert.match(thirdParty, /with the microphone of Vetro, for dictation and for Ask, your speech stays on your iPhone or iPad/);
  assert.match(thirdParty, /iOS downloads it from Apple after you agree/);
  assert.match(thirdParty, /microphone on the iPhone or iPad keyboard is Apple dictation/);
  assert.match(thirdParty, /automatically checks the HTTPS update feed/);
  assert.ok(!markup.includes(site.appcastUrl), "the update feed names the source, and the iPhone app opens this page");
  assert.match(thirdParty, /signed update archives/);

  const websiteSection = sectionText("website");
  assert.match(websiteSection, /Plausible/);
  assert.match(websiteSection, /page views/);
  assert.match(websiteSection, /outbound link clicks/);
  assert.match(websiteSection, /file downloads/);
  assert.match(websiteSection, /daily identifier/);
  assert.match(websiteSection, /IP address/);
  assert.match(websiteSection, /user agent/);
  assert.match(websiteSection, /discards the raw values/);
  assert.match(websiteSection, /Resend/);
  assert.match(websiteSection, /Nothing is stored in our contact list until you confirm/);

  const retention = sectionText("retention");
  assert.match(retention, /alert records/i);
  assert.match(retention, /retries/i);
  assert.match(retention, /keeping your saved pairings and local pairing keys/i);
  assert.match(retention, /Keychain entries for paired Macs and saved Cloudflare Access credentials can survive app deletion/i);
  assert.match(retention, /local device identity key can remain in the Keychain/i);
  assert.match(
    retention,
    /manually configured tunnel stores both its tunnel token and a separate tunnel configuration entry \(which can include allowed email addresses\) in the macOS Keychain/i,
  );
  assert.match(retention, /both entries and the Mac identity key can remain in the macOS Keychain/i);

  const deletion = sectionText("delete-data");
  for (const setting of ["Alerts From Your Macs", "Alert My Phone", "Unlock With iPhone", "Remove"]) {
    assert.ok(deletion.includes(setting), setting);
  }
  assert.doesNotMatch(deletion, /remove your data at any time/i);
  assert.match(deletion, /subject to the Keychain notes listed here/i);
  assert.match(deletion, /sign out of the tailnet/i);
  assert.ok(
    deletion.includes(
      "on iPhone or iPad, open the details of a paired Mac that uses a named tunnel, tap Cloudflare Sign-In, and tap Clear Saved Credentials. Removing a paired Mac also clears its saved Cloudflare Access credentials when no other paired Mac shares that hostname. If credentials were saved during a pairing attempt that did not finish, no paired Mac lists them. To clear that local Keychain entry on iPhone or iPad, tap Add Mac, tap Enter Details Instead, tap Type Each Value, enter the named tunnel address (with cf://), tap Cloudflare Sign-In, and tap Clear Saved Credentials, and also revoke the Access session or service token in your Cloudflare dashboard.",
    ),
  );
  assert.ok(
    deletion.includes(
      "On iPhone or iPad, open the details of each paired Mac, tap Remove Mac, and clear saved Cloudflare credentials before deleting the app, because iOS and iPadOS Keychain items can survive app deletion.",
    ),
  );
  const phoneCatalog: { strings: Record<string, unknown> } = JSON.parse(
    readFileSync(join("..", "ClientApple", "Localizable.xcstrings"), "utf8"),
  );
  for (const name of ["Add Mac", "Enter Details Instead", "Type Each Value", "Cloudflare Sign-In", "Clear Saved Credentials", "Remove Mac"]) {
    assert.ok(name in phoneCatalog.strings, `the phone app has no text ${name}`);
  }
  assert.match(deletion, /click Stop to end a Quick Tunnel/i);
  assert.match(deletion, /click Sign Out to stop a named tunnel set up through Cloudflare sign-in/i);
  assert.match(
    deletion,
    /manually configured named tunnel, Stop ends the tunnel while leaving both the tunnel token and the separate tunnel configuration entry \(which can include allowed email addresses\) in the macOS Keychain, where you can remove both entries with Keychain Access/i,
  );
  assert.match(deletion, /Delete named tunnels and revoke Cloudflare Access sessions/i);
  assert.match(deletion, /open Settings, then Devices, and click Remove beside each paired device/);
  assert.match(deletion, /turn off Unlock With iPhone in Settings → Approvals/);
  assert.match(deletion, /open Settings, then Alerts From Your Macs, and turn it off/);
  assert.match(deletion, /local device identity key on iPhone or iPad can remain/i);
  assert.match(deletion, /Mac identity key can remain in the macOS Keychain/i);
  assert.match(deletion, /Keychain Access/);
  assert.match(deletion, /delete the Vetro app/i);

  const contact = sectionText("contact");
  assert.ok(contact.includes("Comonad Limited"));
  assert.ok(contact.includes(site.securityEmail));

  assert.deepEqual(privacyPageMetadata.title, { absolute: privacyPolicy.documentTitle });
  assert.equal(privacyPageMetadata.description, privacyPolicy.description);
  assert.equal(privacyPageMetadata.alternates?.canonical, `${site.url}/privacy`);
  assert.equal(
    privacyPageMetadata.openGraph && "url" in privacyPageMetadata.openGraph
      ? privacyPageMetadata.openGraph.url
      : undefined,
    `${site.url}/privacy`,
  );
  assert.equal(privacyPageMetadata.twitter?.title, privacyPolicy.documentTitle);
  assert.equal(existsSync(join("src", "app", "privacy", "opengraph-image.tsx")), true);
  assert.equal(existsSync(join("src", "app", "privacy", "twitter-image.tsx")), true);
});

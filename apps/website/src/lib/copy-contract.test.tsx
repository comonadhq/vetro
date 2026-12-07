import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { existsSync, readdirSync, readFileSync, statSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";
import { renderToStaticMarkup } from "react-dom/server";

import { DownloadBand } from "@/components/home/download-band";
import { Specs } from "@/components/home/specs";
import { RichText } from "@/components/rich-text";
import { SiteFooter } from "@/components/site-footer";
import { curious, plans } from "@/lib/features";
import { faqAnswerText, faqs } from "@/lib/faq";
import { guides } from "@/lib/guides";
import { faqPageJsonLd, softwareApplicationJsonLd } from "@/lib/json-ld";
import { socialMetadata } from "@/lib/metadata";
import {
  heroBeta,
  heroFinePrint,
  heroLead,
  macAppTabs,
  problems,
  showcaseSlides,
  specsLater,
  specsRows,
  steps,
} from "@/lib/page-copy";
import { plainText } from "@/lib/rich-text";
import { site } from "@/lib/site";
import sitemap from "@/app/sitemap";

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
  assert.equal(site.title, "Remote control your Mac from iPhone or iPad | Vetro for Mac");
  assert.ok(site.title.length <= 60);
  assert.equal(
    site.description,
    "Vetro for Mac is free remote control from iPhone or iPad, at home or from anywhere, over Wi-Fi, Tailscale or a Cloudflare Tunnel. Encrypted, open source.",
  );
  assert.ok(site.description.length <= 155);
  assert.equal(site.h1, "Control your Mac from anywhere, with your iPhone or iPad");
});

function protocolVersion(swiftSource: string): number {
  const match = /currentProtocolVersion: UInt16 = (\d+)/.exec(swiftSource);
  assert.ok(match?.[1], "currentProtocolVersion is missing");
  return Number(match[1]);
}

test("the download is a Mac build with the protocol version of the current iPhone app [control:site-offer-protocol]", () => {
  const protocolSource = "Sources/CoreProtocol/ControlMessage.swift";
  const released = execFileSync("git", ["show", `v${site.version}:${protocolSource}`], { encoding: "utf8" });
  const current = readFileSync(join("..", "..", protocolSource), "utf8");
  assert.equal(protocolVersion(released), protocolVersion(current));
  const releaseLinks = (markup: string) =>
    [...markup.matchAll(/href="([^"]*\/releases\/[^"]*)"/g)].map((match) => match[1]);
  const dmg = `https://github.com/comonadhq/vetro/releases/download/v${site.version}/VetroHost-${site.version}.dmg`;
  const tag = `https://github.com/comonadhq/vetro/releases/tag/v${site.version}`;
  const appcast = "https://github.com/comonadhq/vetro/releases/download/appcast/appcast.xml";
  assert.deepEqual(releaseLinks(renderToStaticMarkup(<DownloadBand />)), [dmg, tag]);
  assert.deepEqual(releaseLinks(renderToStaticMarkup(<SiteFooter />)), [dmg, tag, appcast]);
  const filesWithReleaseLiterals = walk("src")
    .filter((file) => /\.tsx?$/.test(file) && !/\.test\.tsx?$/.test(file))
    .filter((file) => /github\.com\/comonadhq\/vetro\/releases|\d+\.\d+\.\d+-beta/.test(readFileSync(file, "utf8")));
  assert.deepEqual(filesWithReleaseLiterals, [join("src", "lib", "site.ts")]);
  assert.equal(site.brewCommand, "brew install --cask comonadhq/tap/vetro-host@beta");
  assert.doesNotMatch(heroFinePrint, /VetroHost/);
  assert.match(heroBeta, /isn't on the App Store yet/);
});

test("software application offers match the on-page prices", () => {
  const data = softwareApplicationJsonLd();
  assert.equal(data.name, "Vetro for Mac");
  assert.equal(data.operatingSystem, "macOS 26 or later");
  assert.equal(data.softwareVersion, site.version);
  const prices = data.offers.map((offer) => offer.price);
  assert.deepEqual(prices, ["0", "15.99", "39.99"]);
  assert.ok(data.offers.every((offer) => offer.priceCurrency === "USD"));
  assert.equal("aggregateRating" in data, false);
  const personalPlan = plans.find((plan) => plan.title === "Vetro Personal.");
  const freeAnswer = faqs.find((item) => item.question === "Is Vetro free?");
  assert.ok(personalPlan);
  assert.ok(freeAnswer);
  for (const visible of [plainText(personalPlan.body), faqAnswerText(freeAnswer)]) {
    for (const price of prices.filter((price) => price !== "0")) {
      assert.ok(visible.includes(`$${price}`), `${price} in ${visible}`);
    }
  }
});

test("faq json-ld matches the visible answer text", () => {
  const entity = faqPageJsonLd().mainEntity;
  assert.equal(entity.length, faqs.length);
  for (const item of faqs) {
    const markup = renderToStaticMarkup(
      <p>
        <RichText runs={item.answer} />
      </p>,
    );
    const visible = visibleText(markup);
    assert.equal(visible, faqAnswerText(item));
    assert.equal(visible, plainText(item.answer));
    const question = entity.find((entry) => entry.name === item.question);
    assert.ok(question);
    assert.equal(question.acceptedAnswer.text, visible);
  }
});

test("coming in 1.0 is removed everywhere, and later is only on wake answers [control:site-faq-labels]", () => {
  const laterQuestions = ["Can I wake, sleep or lock the Mac?", "Does my Mac need to be on?"];
  for (const item of faqs) {
    const answer = faqAnswerText(item);
    assert.doesNotMatch(answer, /Coming in 1\.0/, item.question);
    if (laterQuestions.includes(item.question)) {
      assert.match(answer, /Later/, item.question);
    } else {
      assert.doesNotMatch(answer, /Later/, item.question);
    }
  }
  const files = walk("src").filter((file) => (file.endsWith(".ts") || file.endsWith(".tsx")) && !file.endsWith(".test.tsx"));
  for (const file of files) {
    assert.doesNotMatch(readFileSync(file, "utf8"), /Coming in 1\.0/i, file);
  }
  const wakeSpec = specsRows.find((row) => row.label === "Planned later");
  assert.equal(wakeSpec?.availability, "later");
  for (const slide of showcaseSlides) {
    assert.doesNotMatch(slide.body, /Coming in 1\.0/);
  }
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

test("Tailscale copy has no label, and each wake line says Later and names the same network [control:site-feature-labels]", () => {
  const copy = labelledCopy([
    heroLead,
    problems,
    showcaseSlides,
    macAppTabs,
    steps,
    plans,
    curious,
    faqs,
    guides,
    specsRows,
  ]);
  const wake = copy.filter((item) => /\bwake\b/i.test(item.text));
  const tailscale = copy.filter((item) => /\bTailscale\b/.test(item.text));
  assert.ok(wake.length > 0);
  assert.ok(tailscale.length > 0);
  for (const item of wake) {
    assert.equal(item.availability, "later", item.text);
  }
  for (const item of tailscale) {
    assert.equal(item.availability, undefined, item.text);
  }
  assert.match(specsLater, /\bwake\b/i);
  const specs = visibleText(renderToStaticMarkup(<Specs />));
  assert.doesNotMatch(specs, /Coming in 1\.0/);
  assert.ok(specs.includes(`Later ${specsLater}`), specs);
  const laterLines = laterCopy([
    heroLead,
    problems,
    showcaseSlides,
    macAppTabs,
    steps,
    plans,
    curious,
    faqs,
    guides,
    specsRows,
  ]);
  assert.ok(laterLines.length > 0);
  for (const line of [...laterLines, specsLater]) {
    assert.match(line, /\bwake\b/i, line);
    assert.match(line, /\bsame network\b/, line);
  }
  for (const block of [...problems, ...showcaseSlides, ...macAppTabs, ...faqs, ...guides]) {
    const words = copyStrings(block).join(" ");
    if (/\bTailscale\b/.test(words)) {
      assert.doesNotMatch(words, /\bwake\b/i, words.slice(0, 80));
    }
  }
});

test("all showcase, Mac app, iPad, and icon assets exist on disk", () => {
  const assetPaths = [
    ...showcaseSlides.flatMap((slide) => [slide.lightSrc, slide.darkSrc]),
    ...macAppTabs.flatMap((tab) => [tab.lightSrc, tab.darkSrc]),
    "/screens/ipad-workspace-keyboard-light.webp",
    "/screens/ipad-workspace-keyboard-dark.webp",
    "/icons/vetro-appicon-macos.svg",
    "/icons/vetro-appicon-ios.svg",
  ];
  for (const rel of assetPaths) {
    const full = join("public", rel.replace(/^\//, ""));
    assert.ok(existsSync(full), `Missing asset: ${full}`);
    assert.ok(statSync(full).size > 200, `Asset is too small: ${full}`);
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
    "Remote control your Mac without opening a router port | Vetro for Mac",
  );
  assert.equal(
    guides.find((guide) => guide.slug === "do-i-need-tailscale")?.description,
    "Not at home. Vetro uses your Wi-Fi on your own network. Away from home, sign in to Tailscale in Vetro. Vetro Personal adds a Cloudflare Tunnel.",
  );
});

test("visible copy leaves out the unsettled lines and the old technical wording", () => {
  const files = walk("src").filter((file) => file.endsWith(".ts") || file.endsWith(".tsx"));
  const banned = [
    /StoreKit/,
    /fallback prices/i,
    /AssistiveTouch/i,
    /plug in a screen/i,
    /24\.99|49\.99|[^0-9]7\.99|14\.99/,
    /[^0-9]9\.99|Tunnels plan/i,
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
  const home = readFileSync("src/app/page.tsx", "utf8");
  assert.match(home, /homeJsonLd/);
  const guidePage = readFileSync("src/app/guides/[slug]/page.tsx", "utf8");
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

test("each offer of a Cloudflare Tunnel says that it is part of Vetro Personal", () => {
  const sentences = copyStrings([problems, showcaseSlides, macAppTabs, faqs, guides, plans, steps, specsRows]).flatMap(
    (copy) => copy.split(/(?<=[.!?])\s+/).filter((sentence) => sentence.trim().length > 0),
  );
  const offers = sentences.flatMap((sentence, index) =>
    /\b(use|using)\b[^.]*\bCloudflare Tunnel\b/i.test(sentence)
      ? [{ sentence, before: sentences[index - 1] ?? "", after: sentences[index + 1] ?? "" }]
      : [],
  );
  assert.ok(offers.length > 0);
  for (const { sentence, before, after } of offers) {
    const named =
      /\bPersonal\b/.test(sentence) ||
      /\bPersonal\b/.test(before) ||
      /Both tunnels are part of Vetro Personal/.test(after);
    assert.ok(named, sentence);
  }
  for (const sentence of sentences) {
    assert.doesNotMatch(sentence, /not the free tier/i);
  }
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

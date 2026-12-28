import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { test } from "node:test";

import { dynamic, fetchCache, GET as downloadMac } from "@/app/download/vetro-for-mac.dmg/route";
import type { FetchLike } from "@/lib/appcast";
import { loadMacReleases, newestMacRelease, parseMacReleases } from "@/lib/mac-release";
import { fact, releaseText } from "@/lib/release-copy";
import { dmgUrl, site } from "@/lib/site";

function feed(
  items: readonly { version: string; build: number; day: string; needs: string; channel?: string }[],
): string {
  const xml = items.map(
    (item) => `<item>
      <title>Version ${item.version}</title>
      <pubDate>${item.day} 15:48:01 GMT</pubDate>
      <sparkle:version>${item.build}</sparkle:version>
      <sparkle:shortVersionString>${item.version}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>${item.needs}</sparkle:minimumSystemVersion>
      ${item.channel ? `<sparkle:channel>${item.channel}</sparkle:channel>` : ""}
    </item>`,
  );
  return `<?xml version='1.0' encoding='utf-8'?><rss xmlns:sparkle="x" version="2.0"><channel><title>T</title>${xml.join("")}</channel></rss>`;
}

const candidate = { version: "1.0.0-rc.5", build: 10000505, day: "Sun, 20 Dec 2026", needs: "26.0", channel: "beta" };
const stable = { version: "1.0.0", build: 10000900, day: "Mon, 04 Jan 2027", needs: "27.0" };
const nextBeta = { version: "1.1.0-beta.1", build: 10100201, day: "Fri, 15 Jan 2027", needs: "27.0", channel: "beta" };

const answer =
  (body: string, status = 200): FetchLike =>
  async () =>
    new Response(body, { status, headers: { "Content-Type": "text/plain; charset=utf-8" } });

test("the newest release comes first, and a stable release wins over a later beta [control:site-release-source]", () => {
  const releases = parseMacReleases(feed([candidate, nextBeta, stable]));
  assert.deepEqual(
    releases?.map((release) => release.version),
    ["1.1.0-beta.1", "1.0.0", "1.0.0-rc.5"],
  );
  assert.ok(releases);
  assert.deepEqual(newestMacRelease(releases), {
    version: "1.0.0",
    isBeta: false,
    publishedOn: "2027-01-04",
    minimumMacOS: 27,
  });
  const candidates = parseMacReleases(feed([candidate]));
  assert.ok(candidates);
  assert.equal(newestMacRelease(candidates)?.isBeta, true);
});

test("a feed with a broken item gives no release, so a page keeps its last good state [control:site-release-broken-feed]", async () => {
  const evil = { ...candidate, version: "1.0.0-rc.5/../../evil" };
  const broken = [
    evil,
    { ...candidate, needs: "new" },
    { ...candidate, day: "Someday" },
    { ...candidate, build: Number.NaN },
  ];
  for (const item of broken) {
    assert.equal(parseMacReleases(feed([candidate, item])), undefined, JSON.stringify(item));
  }
  for (const fetchImpl of [answer(feed([])), answer(feed([evil])), answer("<html></html>"), answer("", 503)]) {
    await assert.rejects(loadMacReleases(fetchImpl), /update feed/);
  }
  const loaded = await loadMacReleases(answer(feed([stable])));
  assert.equal(loaded[0]?.version, "1.0.0");
});

test("the texts follow the release: its version, its stage, its Mac and its command [control:site-release-copy]", () => {
  const all = Object.values(fact).join(" | ");
  const [beta] = parseMacReleases(feed([candidate])) ?? [];
  const [final] = parseMacReleases(feed([stable])) ?? [];
  assert.ok(beta && final);
  assert.equal(
    releaseText(all, beta),
    "1.0.0-rc.5 (public beta) | macOS 26 or later, on Apple silicon or Intel | iOS 27 or iPadOS 27 or later | macOS 26 and iOS 27 | brew install --cask comonadhq/tap/vetro-host@beta",
  );
  assert.equal(
    releaseText(all, final),
    "1.0.0 | macOS 27 or later, on Apple silicon | iOS 27 or iPadOS 27 or later | macOS 27 and iOS 27 | brew install --cask comonadhq/tap/vetro-host",
  );
});

test("the download address sends each visitor to the disk image of the newest release [control:site-download-address]", async (t) => {
  assert.equal(site.downloadPath, "/download/vetro-for-mac.dmg");
  assert.equal(dynamic, "force-dynamic");
  assert.equal(fetchCache, "force-no-store");

  const fetching = t.mock.method(globalThis, "fetch", answer(feed([candidate])));
  const first = await downloadMac();
  assert.equal(first.status, 307);
  assert.equal(first.headers.get("location"), dmgUrl(candidate.version));
  assert.equal(first.headers.get("cache-control"), "no-store");

  fetching.mock.mockImplementation(answer(feed([candidate, stable, nextBeta])));
  const second = await downloadMac();
  assert.equal(second.status, 307);
  assert.equal(second.headers.get("location"), dmgUrl(stable.version));
  assert.equal(second.headers.get("cache-control"), "no-store");
});

test("the real feed parses, and each of its releases has a tag", () => {
  const xml = execFileSync("git", ["show", "origin/sparkle-appcast:appcast.xml"], { encoding: "utf8" });
  const releases = parseMacReleases(xml);
  assert.ok(releases && releases.length > 0);
  const tags = execFileSync("git", ["tag", "--list", "v*"], { encoding: "utf8" }).split("\n");
  for (const release of releases) {
    assert.ok(tags.includes(`v${release.version}`), release.version);
  }
});

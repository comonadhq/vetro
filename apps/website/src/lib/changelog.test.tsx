import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { test } from "node:test";
import { renderToStaticMarkup } from "react-dom/server";

import { Changelog } from "@/components/changelog";
import { SiteFooter } from "@/components/site-footer";
import { SiteHeader } from "@/components/site-header";
import { changelog, nextNotes, releaseNotes } from "@/lib/changelog";
import type { MacRelease } from "@/lib/mac-release";
import { llmsTxt } from "@/lib/llms";
import { site } from "@/lib/site";
import { publicRelease, publicReleases } from "@/lib/test-release";
import sitemap from "@/app/sitemap";

const build = (version: string, isBeta: boolean): MacRelease => ({
  version,
  isBeta,
  publishedOn: "2027-01-04",
  minimumMacOS: 27,
});
const releases = Object.keys(releaseNotes).map((version) => build(version, true));

function visible(markup: string): string {
  return markup.replaceAll(/<[^>]+>/g, " ").replaceAll("&#x27;", "'").replaceAll(/\s+/g, " ");
}

test("the page names each public release one time, and each text belongs to a public release [control:site-changelog-complete]", () => {
  const live = publicReleases();
  const page = changelog(live);
  assert.deepEqual(
    [...page.nextBuilds, ...page.entries.flatMap((entry) => entry.release ?? [])].map((release) => release.version).sort(),
    live.map((release) => release.version).sort(),
  );
  const markup = visible(renderToStaticMarkup(<Changelog releases={live} />));
  for (const release of live) {
    assert.ok(markup.includes(release.version), release.version);
  }
  const tags = execFileSync("git", ["tag", "--list", "v*"], { encoding: "utf8" }).split("\n");
  for (const [version, notes] of Object.entries(releaseNotes)) {
    assert.ok(tags.includes(`v${version}`), version);
    assert.ok(notes.length > 0, version);
  }
});

test("a new build belongs to the next version until it has its own text [control:site-changelog-next]", () => {
  const candidate = build("9.0.0-rc.6", true);
  const final = build("9.0.0", false);
  const laterBeta = build("9.1.0-beta.1", true);
  const page = (builds: readonly MacRelease[]) => renderToStaticMarkup(<Changelog releases={[...builds, ...releases]} />);
  const next = nextNotes.name;

  assert.ok(visible(page([])).includes(`${next} Not released yet`));
  assert.ok(visible(page([candidate])).includes(`${next} 9.0.0-rc.6 (public beta) 4 January 2027`));
  assert.ok(visible(page([final, candidate])).includes(`${next} 9.0.0 4 January 2027 9.0.0-rc.6 (public beta) 4 January 2027`));

  const older = [...releases.slice(0, 1), candidate, ...releases.slice(1)];
  assert.deepEqual(changelog(older).nextBuilds, []);

  const button = `href="${site.downloadPath}"`;
  assert.deepEqual(
    [[], [candidate], [final, candidate], [laterBeta, final]].map((builds) => page(builds).includes(button)),
    [false, true, true, true],
  );
  const stable = releases.map((release, index) => ({ ...release, isBeta: index > 0 }));
  assert.equal(renderToStaticMarkup(<Changelog releases={[laterBeta, ...stable]} />).includes(button), false);
});

test("a release that left the feed keeps its text, with no day and with its page on GitHub", () => {
  const kept = releases.slice(0, 2);
  const short = changelog(kept);
  assert.deepEqual(short.entries.map((entry) => entry.version), Object.keys(releaseNotes));
  assert.deepEqual(short.entries.flatMap((entry) => entry.release ?? []), kept);
  const oldest = Object.keys(releaseNotes).at(-1);
  assert.ok(renderToStaticMarkup(<Changelog releases={kept} />).includes(`/releases/tag/v${oldest}"`));
});

test("version 1.0 starts with the advice about a tunnel, and no text promises a function that is off [control:site-changelog-truth]", () => {
  const text = visible(renderToStaticMarkup(<Changelog releases={releases} />));
  const advice = text.indexOf("Update both apps together when you use a tunnel.");
  assert.ok(advice > text.indexOf("Not released yet"));
  const firstGroup = nextNotes.groups[0];
  assert.ok(firstGroup);
  assert.ok(advice < text.indexOf(firstGroup.title));
  assert.doesNotMatch(text, /Only This Display|microphone streaming|\bwake\b|own words|self-build|from source/i);
  assert.match(text, /Ask Vetro on This Mac/);
  assert.match(text, /same Apple Account/);
  assert.match(text, /virtual gamepad.*raw HID/i);
  assert.match(text, /\$24\.99 a year after 3 free days for new subscribers, or \$49\.99 once, in US dollars/);
});

test("the page has a link in the header, the footer, the sitemap and the text file [control:site-changelog-links]", () => {
  for (const frame of [<SiteHeader key="header" />, <SiteFooter key="footer" />]) {
    assert.match(renderToStaticMarkup(frame), /href="\/changelog"/);
  }
  assert.ok(sitemap().some((entry) => entry.url === `${site.url}/changelog`));
  assert.ok(llmsTxt(publicRelease()).includes(`${site.url}/changelog`));
});

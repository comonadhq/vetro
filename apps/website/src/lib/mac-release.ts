import { fetchAppcastFeed, type FetchLike } from "@/lib/appcast";

export type MacRelease = {
  readonly version: string;
  readonly isBeta: boolean;
  readonly publishedOn: string;
  readonly minimumMacOS: number;
};

const VERSION_PATTERN = /^\d+\.\d+\.\d+(?:-(?:beta|rc)\.\d+)?$/;
const REFRESH_SECONDS = 300;

function tagText(item: string, name: string): string {
  return new RegExp(`<${name}>([^<]*)</${name}>`).exec(item)?.[1]?.trim() ?? "";
}

function parseItem(item: string): { readonly build: number; readonly release: MacRelease } | undefined {
  const version = tagText(item, "sparkle:shortVersionString");
  const build = Number.parseInt(tagText(item, "sparkle:version"), 10);
  const published = new Date(tagText(item, "pubDate"));
  const minimumMacOS = Number.parseInt(tagText(item, "sparkle:minimumSystemVersion"), 10);
  if (!VERSION_PATTERN.test(version) || ![build, published.getTime(), minimumMacOS].every(Number.isFinite)) {
    return undefined;
  }
  return {
    build,
    release: {
      version,
      isBeta: tagText(item, "sparkle:channel") === "beta",
      publishedOn: published.toISOString().slice(0, 10),
      minimumMacOS,
    },
  };
}

export function parseMacReleases(xml: string): readonly MacRelease[] | undefined {
  const items = [...xml.matchAll(/<item>([\s\S]*?)<\/item>/g)].map((match) => parseItem(match[1] ?? ""));
  const parsed = items.filter((item) => item !== undefined);
  if (parsed.length !== items.length) {
    return undefined;
  }
  return parsed.sort((one, other) => other.build - one.build).map((item) => item.release);
}

export function newestMacRelease(releases: readonly MacRelease[]): MacRelease | undefined {
  return releases.find((release) => !release.isBeta) ?? releases[0];
}

export async function loadMacReleases(fetchImpl: FetchLike = fetch): Promise<readonly MacRelease[]> {
  const feed = await fetchAppcastFeed({ fetchImpl, caching: { next: { revalidate: REFRESH_SECONDS } } });
  if (feed.kind !== "ok") {
    throw new Error(`The update feed gave no release: ${feed.message}`);
  }
  const releases = parseMacReleases(feed.xml);
  if (releases === undefined || releases.length === 0) {
    throw new Error("The update feed has no release that Vetro can read.");
  }
  return releases;
}

export async function loadNewestMacRelease(): Promise<MacRelease> {
  const newest = newestMacRelease(await loadMacReleases());
  if (newest === undefined) {
    throw new Error("The update feed has no release.");
  }
  return newest;
}

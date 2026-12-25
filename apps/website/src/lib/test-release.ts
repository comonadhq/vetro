import { execFileSync } from "node:child_process";

import { newestMacRelease, parseMacReleases, type MacRelease } from "@/lib/mac-release";

export function publicReleases(): readonly MacRelease[] {
  const xml = execFileSync("git", ["show", "origin/sparkle-appcast:appcast.xml"], { encoding: "utf8" });
  return parseMacReleases(xml) ?? [];
}

export function publicRelease(): MacRelease {
  const newest = newestMacRelease(publicReleases());
  if (newest === undefined) {
    throw new Error("The branch sparkle-appcast has no release. Fetch it from origin.");
  }
  return newest;
}

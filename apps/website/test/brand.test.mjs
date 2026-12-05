import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import { dirname, join } from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

const websiteRoot = join(dirname(fileURLToPath(import.meta.url)), "..");
const repoRoot = join(websiteRoot, "..", "..");

function read(path) {
  return readFileSync(path, "utf8");
}

function pngSize(path) {
  const buf = readFileSync(path);
  assert.equal(buf.readUInt32BE(0), 0x89504e47);
  return { width: buf.readUInt32BE(16), height: buf.readUInt32BE(20) };
}

function pathData(svg) {
  const match = svg.match(/\bd="([^"]+)"/);
  assert.ok(match, "svg is missing a path");
  return match[1];
}

test("the traced mark is a white glyph, a currentColor glyph, and the source PNG", () => {
  const white = read(join(repoRoot, "docs/assets/vetro-mark.svg"));
  const ink = read(join(repoRoot, "docs/assets/vetro-mark-ink.svg"));
  const current = read(join(repoRoot, "docs/assets/vetro-mark-current.svg"));
  const mark = pathData(white);

  assert.match(white, /fill="#fff"/);
  assert.doesNotMatch(white, /<rect[\s>]/);
  assert.match(ink, /fill="#171717"/);
  assert.match(current, /fill="currentColor"/);
  assert.equal(pathData(ink), mark);
  assert.equal(pathData(current), mark);
  assert.equal(pngSize(join(repoRoot, "docs/assets/vetro-mark.png")).width, 1254);
  assert.equal(pngSize(join(repoRoot, "docs/assets/vetro-mark.png")).height, 1254);
});

test("the header, icons, and share image use that mark", () => {
  const mark = pathData(read(join(repoRoot, "docs/assets/vetro-mark.svg")));
  const header = read(join(websiteRoot, "src/components/site-header.tsx"));
  const component = read(join(websiteRoot, "src/components/vetro-mark.tsx"));
  const icon = read(join(websiteRoot, "src/app/icon.svg"));
  const openGraph = read(join(websiteRoot, "src/app/opengraph-image.tsx"));

  assert.match(header, /VetroMark/);
  assert.match(header, />\s*Vetro\s*</);
  assert.equal(pathData(component), mark);
  assert.match(component, /currentColor/);
  assert.match(icon, /fill="#fff"/);
  assert.ok(icon.includes(mark));
  assert.equal(pngSize(join(websiteRoot, "src/app/apple-icon.png")).width, 180);
  assert.equal(pngSize(join(websiteRoot, "src/app/apple-icon.png")).height, 180);
  assert.match(openGraph, /vetro-mark\.png/);
  assert.equal(existsSync(join(websiteRoot, "src/app/apple-icon.tsx")), false);
});

test("the README shows the mark for light and dark themes", () => {
  const readme = read(join(repoRoot, "README.md"));
  assert.match(readme, /<picture>/);
  assert.match(readme, /prefers-color-scheme:\s*dark/);
  assert.match(readme, /prefers-color-scheme:\s*light/);
  assert.match(readme, /vetro-mark\.svg/);
  assert.match(readme, /vetro-mark-ink\.svg/);
});

import assert from "node:assert/strict";
import { existsSync, readFileSync, readdirSync, statSync } from "node:fs";
import { dirname, join } from "node:path";
import test from "node:test";
import { fileURLToPath } from "node:url";

const websiteRoot = join(dirname(fileURLToPath(import.meta.url)), "..");
const repoRoot = join(websiteRoot, "..", "..");

const markPath =
  "M71 152.4A10 10 0 0 1 80 138L177.7 138A10 10 0 0 1 186.7 143.6L311.8 401.4A6 6 0 0 1 306.4 410L199.8 410A6 6 0 0 1 194.4 406.6ZM334.3 138A10 10 0 0 0 325.3 143.6L274.6 248A4 4 0 0 0 274.6 251.4L330.2 366A4 4 0 0 0 337.4 366L441 152.4A10 10 0 0 0 432 138Z";

const faviconPath =
  "M49.6 125.1A8.8 8.8 0 0 1 57.8 113L170.9 113A8.8 8.8 0 0 1 179 118.5L306.4 436.9A4.4 4.4 0 0 1 302.3 443L179.8 443A4.4 4.4 0 0 1 175.7 440.2ZM341.1 113A8.8 8.8 0 0 0 333 118.5L286.1 235.7A3.3 3.3 0 0 0 286.1 238.2L348.5 394.3A3.3 3.3 0 0 0 354.6 394.3L462.4 125.1A8.8 8.8 0 0 0 454.2 113Z";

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

test("the mark is the Panes drawing, in white, ink, and currentColor", () => {
  const white = read(join(repoRoot, "docs/assets/vetro-mark.svg"));
  const ink = read(join(repoRoot, "docs/assets/vetro-mark-ink.svg"));
  const current = read(join(repoRoot, "docs/assets/vetro-mark-current.svg"));

  assert.match(white, /viewBox="0 0 512 512"/);
  assert.match(white, /fill="#fff"/);
  assert.doesNotMatch(white, /<rect[\s>]/);
  assert.doesNotMatch(white, /evenodd/);
  assert.equal(pathData(white), markPath);
  assert.match(ink, /fill="#171717"/);
  assert.equal(pathData(ink), markPath);
  assert.match(current, /fill="currentColor"/);
  assert.equal(pathData(current), markPath);

  const png = pngSize(join(repoRoot, "docs/assets/vetro-mark.png"));
  assert.equal(png.width, 1024);
  assert.equal(png.height, 1024);
});

test("the header, favicon, and share image use Panes", () => {
  const header = read(join(websiteRoot, "src/components/site-header.tsx"));
  const component = read(join(websiteRoot, "src/components/vetro-mark.tsx"));
  const icon = read(join(websiteRoot, "src/app/icon.svg"));
  const openGraph = read(join(websiteRoot, "src/app/opengraph-image.tsx"));

  assert.match(header, /VetroMark/);
  assert.match(header, />\s*Vetro\s*</);
  assert.doesNotMatch(header, /752\/530/);
  assert.match(component, /viewBox="0 0 512 512"/);
  assert.match(component, /currentColor/);
  assert.equal(pathData(component), markPath);
  assert.doesNotMatch(icon, /transform=/);
  assert.equal(pathData(icon), faviconPath);
  assert.match(icon, /fill="#000"/);
  assert.match(icon, /fill="#fff"/);

  const apple = pngSize(join(websiteRoot, "src/app/apple-icon.png"));
  assert.equal(apple.width, 180);
  assert.equal(apple.height, 180);
  const share = pngSize(join(websiteRoot, "assets/vetro-mark.png"));
  assert.equal(share.width, share.height);
  assert.match(openGraph, /vetro-mark\.png/);
  assert.match(openGraph, /width=\{72\}/);
  assert.match(openGraph, /height=\{72\}/);
  assert.equal(existsSync(join(websiteRoot, "src/app/apple-icon.tsx")), false);
});

test("the README picture is square and the old trace is gone", () => {
  const readme = read(join(repoRoot, "README.md"));
  assert.match(readme, /prefers-color-scheme:\s*dark/);
  assert.match(readme, /prefers-color-scheme:\s*light/);
  const img = readme.match(/<img[^>]*width="(\d+)"[^>]*height="(\d+)"/);
  assert.ok(img);
  assert.equal(img[1], img[2]);

  const roots = [
    join(repoRoot, "docs"),
    join(repoRoot, "apps/website/src"),
    join(repoRoot, "apps/website/test"),
    join(repoRoot, "README.md"),
  ];
  const files = [];
  for (const root of roots) {
    const walk = (path) => {
      if (statSync(path).isDirectory()) {
        for (const name of readdirSync(path)) walk(join(path, name));
        return;
      }
      if (/\.(svg|tsx|ts|mjs|md)$/.test(path)) files.push(path);
    };
    walk(root);
  }
  const staleViewBox = ["viewBox=\"0 0", "752", "530\""].join(" ");
  const stalePoint = ["250", "18"].join(".");
  for (const file of files) {
    if (file.endsWith("brand.test.mjs")) continue;
    const text = read(file);
    assert.equal(text.includes(stalePoint), false, file);
    assert.equal(text.includes(staleViewBox), false, file);
  }
});

import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { join } from "node:path";
import { test } from "node:test";

const repoRoot = join(process.cwd(), "..", "..");

const appsOnly = ["textReady"];

const variables: Record<string, string> = {
  canvas: "--background",
  card: "--surface-elevated",
  divider: "--border",
  badge: "--badge",
  barButton: "--bar-button",
  textPrimary: "--foreground",
  textSecondary: "--muted-foreground",
  textBadge: "--badge-foreground",
  textAction: "--action",
  textConsent: "--consent",
  textCaution: "--caution",
  textDestructive: "--destructive",
};

function brandTable(): Record<string, { light: string; dark: string }> {
  const guide = readFileSync(join(repoRoot, "docs/brand.md"), "utf8");
  const rows = guide.matchAll(/^\| `(\w+)`(?:, `\w+`)* \| `(#[0-9A-F]{6})` \| `(#[0-9A-F]{6})` \|/gm);
  return Object.fromEntries(
    [...rows].map(([, name, light, dark]) => [name, { light: light.toLowerCase(), dark: dark.toLowerCase() }]),
  );
}

function values(css: string, selector: string): Record<string, string> {
  const start = css.indexOf(`${selector} {`);
  assert.notEqual(start, -1, `missing CSS block ${selector}`);
  const block = css.slice(start, css.indexOf("}", start));
  return Object.fromEntries(
    [...block.matchAll(/(--[a-z0-9-]+): (#[0-9a-f]{6});/g)].map(([, name, value]) => [name, value]),
  );
}

test("the website has the colors of the brand table in light and in both dark blocks [control:site-brand-tokens]", () => {
  const css = readFileSync(join(process.cwd(), "src/app/globals.css"), "utf8");
  const light = values(css, "\n:root");
  const chosenDark = values(css, "\n.dark");
  const systemDark = values(css, ":root:not(.light)");
  const table = brandTable();

  assert.deepEqual(Object.keys(table).sort(), [...Object.keys(variables), ...appsOnly].sort());
  for (const [name, variable] of Object.entries(variables)) {
    assert.equal(light[variable], table[name].light, `${name} in light`);
    assert.equal(chosenDark[variable], table[name].dark, `${name} in dark`);
    assert.equal(systemDark[variable], table[name].dark, `${name} in the dark of the system`);
  }
});

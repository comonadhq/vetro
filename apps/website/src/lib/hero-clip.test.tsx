import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import test from "node:test";

import { renderToStaticMarkup } from "react-dom/server";

import { HeroClip } from "@/components/home/hero-clip";
import { clipLooks, clipMovie, clipPlays, clipPoster, clipShapes, clipStopped, clipView } from "@/lib/hero-clip";

const clips = clipShapes.flatMap((shape) => clipLooks.map((look) => ({ shape, look })));

function publicFile(path: string): Buffer {
  return readFileSync(`public${path}`);
}

test("[control:site-clip-still-first] the page sends a still picture for each look and size, and no video", () => {
  const markup = renderToStaticMarkup(<HeroClip />);
  assert.doesNotMatch(markup, /<video/);
  assert.doesNotMatch(markup, /\.mp4/);
  const preloads = [...markup.matchAll(/<link\b[^>]*>/g)].map(([tag]) => [
    /href="([^"]+)"/.exec(tag)?.[1],
    /media="([^"]+)"/.exec(tag)?.[1],
  ]);
  assert.deepEqual(preloads, [
    ["/clips/clip-wide-light.webp", "(prefers-color-scheme: light) and (min-width: 768px)"],
    ["/clips/clip-narrow-light.webp", "(prefers-color-scheme: light) and (max-width: 767.98px)"],
    ["/clips/clip-wide-dark.webp", "(prefers-color-scheme: dark) and (min-width: 768px)"],
    ["/clips/clip-narrow-dark.webp", "(prefers-color-scheme: dark) and (max-width: 767.98px)"],
  ]);
  assert.deepEqual([...markup.matchAll(/loading="([a-z]+)"/g)].map((match) => match[1]), ["lazy", "lazy"]);
  assert.match(markup, /aria-label="Play the clip"/);
});

test("[control:site-clip-motion] the clip starts when most of it is in view, and the button also works at its edge", () => {
  const plays = [clipView(false, 0), clipView(true, 0.1), clipView(true, 0.35)].flatMap((view) =>
    [false, true].flatMap((wantsLessMotion) =>
      (["none", "play", "pause"] as const).flatMap((choice) =>
        clipPlays({ view, wantsLessMotion, choice }) ? [`${view} ${wantsLessMotion} ${choice}`] : [],
      ),
    ),
  );
  assert.deepEqual(plays, ["part false play", "part true play", "most false none", "most false play", "most true play"]);
});

test("[control:site-clip-failure] the button says Play again after a film that a browser refuses or cannot read", () => {
  const stops = ["NotAllowedError", "NotSupportedError", "AbortError"].map((name) => clipStopped(new DOMException("", name)));
  assert.deepEqual(stops, [true, true, false]);
});

test("[control:site-clip-files] each clip is small, silent and starts before its end arrives", () => {
  for (const { shape, look } of clips) {
    const movie = publicFile(clipMovie(shape, look));
    assert.ok(movie.length < 1_500_000, `${shape} ${look} has ${movie.length} bytes`);
    assert.ok(publicFile(clipPoster(shape, look)).length < 150_000, `${shape} ${look} poster`);
    assert.ok(movie.indexOf("vide") > 0, `${shape} ${look} has no video`);
    assert.equal(movie.indexOf("soun"), -1, `${shape} ${look} has sound`);
    assert.ok(movie.indexOf("moov") < movie.indexOf("mdat"), `${shape} ${look} starts late`);
  }
});

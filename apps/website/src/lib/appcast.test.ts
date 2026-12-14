import assert from "node:assert/strict";
import { test } from "node:test";

import { dynamic, GET } from "@/app/appcast.xml/route";
import {
  APPCAST_CACHE_CONTROL,
  MAX_APPCAST_BYTES,
  UPSTREAM_APPCAST_URL,
  fetchAppcastResponse,
  type FetchLike,
} from "@/lib/appcast";

const validAppcastXml = `<?xml version='1.0' encoding='utf-8'?>
<rss xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle" version="2.0">
  <channel>
    <title>Vetro for Mac Updates</title>
    <link>https://github.com/comonadhq/vetro</link>
    <description>Signed releases for Vetro for Mac on macOS 26.</description>
    <language>en</language>
    <item>
      <!-- Sparkle feed comment -->
      <title>Version 1.0.0-rc.1</title>
      <description><![CDATA[<p>Release notes</p>]]></description>
      <sparkle:version>10000501</sparkle:version>
      <sparkle:shortVersionString>1.0.0-rc.1</sparkle:shortVersionString>
      <sparkle:channel>beta</sparkle:channel>
      <enclosure url="https://github.com/comonadhq/vetro/releases/download/v1.0.0-rc.1/VetroHost-1.0.0-rc.1.zip" length="21581786" type="application/octet-stream" sparkle:edSignature="mtnKe+2i/tgQwS+Ym1basQc/LLuTidWSYTPLuKJIl3WRLi/6nxwiZnoCH4DAKachf6v7my+cHbjPFSHS8yPXCw==" />
    </item>
  </channel>
</rss>
`;

test("GET /appcast.xml forces dynamic rendering and proxies validated XML with XML headers [control:site-appcast-route]", async () => {
  assert.equal(dynamic, "force-dynamic");
  assert.equal(
    UPSTREAM_APPCAST_URL,
    "https://raw.githubusercontent.com/comonadhq/vetro/refs/heads/sparkle-appcast/appcast.xml",
  );

  let requestedUrl: string | undefined;
  let requestedInit: RequestInit | undefined;
  const originalFetch = globalThis.fetch;
  globalThis.fetch = (async (input: string | URL | Request, init?: RequestInit) => {
    requestedUrl = typeof input === "string" ? input : input instanceof URL ? input.toString() : input.url;
    requestedInit = init;
    return new Response(validAppcastXml, {
      status: 200,
      headers: { "Content-Type": "text/plain; charset=utf-8" },
    });
  }) as typeof fetch;

  try {
    const response = await GET();
    assert.equal(requestedUrl, UPSTREAM_APPCAST_URL);
    assert.equal(requestedInit?.cache, "no-store");
    assert.ok(requestedInit?.signal instanceof AbortSignal);
    assert.equal(response.status, 200);
    assert.equal(response.headers.get("content-type"), "application/xml; charset=utf-8");
    assert.equal(response.headers.get("cache-control"), APPCAST_CACHE_CONTROL);
    assert.equal(response.headers.get("x-content-type-options"), "nosniff");
    assert.equal(await response.text(), validAppcastXml);
  } finally {
    globalThis.fetch = originalFetch;
  }
});

test("appcast route accepts XML media types and rejects non-XML content types with 502", async () => {
  for (const contentType of [
    "application/xml; charset=utf-8",
    "text/xml; charset=utf-8",
    "application/rss+xml",
    "text/plain; charset=utf-8",
  ]) {
    const fakeFetch: FetchLike = async () =>
      new Response(validAppcastXml, {
        status: 200,
        headers: { "Content-Type": contentType },
      });
    const response = await fetchAppcastResponse({ fetchImpl: fakeFetch });
    assert.equal(response.status, 200, contentType);
    assert.equal(response.headers.get("content-type"), "application/xml; charset=utf-8");
  }

  for (const badContentType of ["text/html; charset=utf-8", "application/json", null]) {
    const fakeFetch: FetchLike = async () => {
      if (badContentType === null) {
        const res = new Response(new TextEncoder().encode(validAppcastXml), { status: 200 });
        assert.equal(res.headers.get("content-type"), null);
        return res;
      }
      return new Response(validAppcastXml, {
        status: 200,
        headers: { "Content-Type": badContentType },
      });
    };
    const response = await fetchAppcastResponse({ fetchImpl: fakeFetch });
    assert.equal(response.status, 502, badContentType ?? "<missing>");
    assert.equal(response.headers.get("cache-control"), "no-store");
    assert.equal(response.headers.get("content-type"), "text/plain; charset=utf-8");
  }
});

test("appcast route rejects malformed, HTML, DOCTYPE, empty, and oversized bodies with 502", async () => {
  const invalidPayloads = [
    "",
    "   \n  ",
    "<html><body>Not Found</body></html>",
    "<rss version='2.0'><channel><title>Broken",
    "<rss><channel><item></channel></rss>",
    "<rss version='2.0'><channel><item></channel></rss>",
    "<?xml?><rss><channel></channel></rss>",
    " <?xml version='1.0'?><rss><channel></channel></rss>",
    "<?xml version='1.0' bad='1'?><rss><channel></channel></rss>",
    "<!--bad---><rss><channel></channel></rss>",
    "<rss version='2.0'><channel><title>A & B</title></channel></rss>",
    "<rss version='2.0'><channel><title>&#0;</title></channel></rss>",
    "<rss version='2.0'><channel><title>&#xD800;</title></channel></rss>",
    "<rss version='2.0'><channel><title>&#x110000;</title></channel></rss>",
    "<rss version='2.0'><channel><title>\u0000</title></channel></rss>",
    "<rss version='2.0'><channel><item url=\"unclosed></item></channel></rss>",
    "<rss version='2.0'><channel></channel></rss><extra/>",
    "<!DOCTYPE rss SYSTEM 'http://example.com/evil.dtd'><rss version='2.0'><channel></channel></rss>",
    `<?xml version="1.0"?><rss version="2.0"><channel><title>${"a".repeat(MAX_APPCAST_BYTES)}</title></channel></rss>`,
  ];

  for (const payload of invalidPayloads) {
    const fakeFetch: FetchLike = async () =>
      new Response(payload, {
        status: 200,
        headers: { "Content-Type": "application/xml; charset=utf-8" },
      });
    const response = await fetchAppcastResponse({ fetchImpl: fakeFetch });
    assert.equal(response.status, 502, payload.slice(0, 48));
    assert.equal(response.headers.get("cache-control"), "no-store");
  }
});

test("appcast route maps upstream status errors, network failures, and timeouts to 502 and 503", async () => {
  for (const [upstreamStatus, expectedStatus] of [
    [404, 502],
    [500, 502],
    [502, 502],
    [503, 503],
    [504, 503],
  ] as const) {
    const fakeFetch: FetchLike = async () =>
      new Response("upstream error", {
        status: upstreamStatus,
        headers: { "Content-Type": "text/plain" },
      });
    const response = await fetchAppcastResponse({ fetchImpl: fakeFetch });
    assert.equal(response.status, expectedStatus, `upstream ${upstreamStatus}`);
    assert.equal(response.headers.get("cache-control"), "no-store");
  }

  const networkErrorFetch: FetchLike = async () => {
    throw new TypeError("fetch failed");
  };
  const networkResponse = await fetchAppcastResponse({ fetchImpl: networkErrorFetch });
  assert.equal(networkResponse.status, 503);
  assert.equal(networkResponse.headers.get("cache-control"), "no-store");

  let aborted = false;
  const hangingFetch: FetchLike = (_input, init) =>
    new Promise((_resolve, reject) => {
      init?.signal?.addEventListener("abort", () => {
        aborted = true;
        reject(new DOMException("The operation was aborted.", "AbortError"));
      });
    });
  const timeoutResponse = await fetchAppcastResponse({ fetchImpl: hangingFetch, timeoutMs: 25 });
  assert.equal(aborted, true);
  assert.equal(timeoutResponse.status, 503);
  assert.equal(timeoutResponse.headers.get("cache-control"), "no-store");
});

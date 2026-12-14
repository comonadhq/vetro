export const UPSTREAM_APPCAST_URL =
  "https://raw.githubusercontent.com/comonadhq/vetro/refs/heads/sparkle-appcast/appcast.xml";

export const UPSTREAM_TIMEOUT_MS = 8_000;
export const MAX_APPCAST_BYTES = 512 * 1024;
export const APPCAST_CACHE_CONTROL = "public, max-age=300, s-maxage=300, stale-while-revalidate=600";

const ALLOWED_UPSTREAM_MEDIA_TYPES = new Set([
  "application/xml",
  "text/xml",
  "application/rss+xml",
  "text/plain",
]);

export type FetchLike = (input: string, init?: RequestInit) => Promise<Response>;

type AppcastFetchResult =
  | { readonly kind: "ok"; readonly xml: string }
  | { readonly kind: "bad_gateway"; readonly message: string }
  | { readonly kind: "unavailable"; readonly message: string };

type AppcastParseResult =
  | { readonly ok: true; readonly xml: string }
  | { readonly ok: false; readonly reason: "empty" | "too_large" | "doctype_forbidden" | "invalid_rss" };

function parseMediaType(contentType: string | null): string {
  if (!contentType) {
    return "";
  }
  const semi = contentType.indexOf(";");
  const raw = semi === -1 ? contentType : contentType.slice(0, semi);
  return raw.trim().toLowerCase();
}

export function isAllowedUpstreamContentType(contentType: string | null): boolean {
  return ALLOWED_UPSTREAM_MEDIA_TYPES.has(parseMediaType(contentType));
}

export function parseAppcastXml(rawBody: string): AppcastParseResult {
  if (Buffer.byteLength(rawBody, "utf8") > MAX_APPCAST_BYTES) {
    return { ok: false, reason: "too_large" };
  }
  const normalized = rawBody.replace(/^\uFEFF/, "").trim();
  if (normalized.length === 0) {
    return { ok: false, reason: "empty" };
  }
  if (/<!(?:doctype|entity)\b/i.test(normalized)) {
    return { ok: false, reason: "doctype_forbidden" };
  }
  const withoutDeclaration = normalized.replace(/^<\?xml\s+[^?]*\?>\s*/i, "");
  if (!/^<rss\b[^>]*>/i.test(withoutDeclaration) || !/<\/rss>$/i.test(withoutDeclaration)) {
    return { ok: false, reason: "invalid_rss" };
  }
  const openChannel = /<channel(?:\s[^>]*)?>/i.exec(withoutDeclaration);
  const closeChannel = /<\/channel>/i.exec(withoutDeclaration);
  if (!openChannel || !closeChannel || openChannel.index > closeChannel.index) {
    return { ok: false, reason: "invalid_rss" };
  }
  return { ok: true, xml: rawBody };
}

async function readBoundedUtf8(response: Response, maxBytes: number): Promise<string | null> {
  const declaredLength = response.headers.get("content-length");
  if (declaredLength !== null) {
    const parsedLength = Number(declaredLength);
    if (Number.isFinite(parsedLength) && parsedLength > maxBytes) {
      await response.body?.cancel().catch(() => undefined);
      return null;
    }
  }
  if (!response.body) {
    const text = await response.text();
    return Buffer.byteLength(text, "utf8") <= maxBytes ? text : null;
  }
  const reader = response.body.getReader();
  const chunks: Uint8Array[] = [];
  let totalBytes = 0;
  try {
    for (;;) {
      const { done, value } = await reader.read();
      if (done) {
        break;
      }
      totalBytes += value.byteLength;
      if (totalBytes > maxBytes) {
        await reader.cancel().catch(() => undefined);
        return null;
      }
      chunks.push(value);
    }
  } finally {
    reader.releaseLock();
  }
  const combined = new Uint8Array(totalBytes);
  let offset = 0;
  for (const chunk of chunks) {
    combined.set(chunk, offset);
    offset += chunk.byteLength;
  }
  try {
    return new TextDecoder("utf-8", { fatal: true }).decode(combined);
  } catch {
    return null;
  }
}

async function fetchAppcastFeed(
  fetchImpl: FetchLike,
  upstreamUrl: string,
  timeoutMs: number,
): Promise<AppcastFetchResult> {
  const controller = new AbortController();
  const timer = setTimeout(() => {
    controller.abort();
  }, timeoutMs);

  let upstream: Response;
  try {
    upstream = await fetchImpl(upstreamUrl, {
      cache: "no-store",
      headers: {
        Accept: "application/xml, text/xml, text/plain;q=0.9",
      },
      signal: controller.signal,
    });
  } catch {
    clearTimeout(timer);
    return { kind: "unavailable", message: "Update feed is temporarily unavailable." };
  }

  try {
    if (upstream.status === 503 || upstream.status === 504) {
      await upstream.body?.cancel().catch(() => undefined);
      return { kind: "unavailable", message: "Update feed is temporarily unavailable." };
    }
    if (upstream.status !== 200) {
      await upstream.body?.cancel().catch(() => undefined);
      return { kind: "bad_gateway", message: "Update feed returned an unexpected upstream response." };
    }
    if (!isAllowedUpstreamContentType(upstream.headers.get("content-type"))) {
      await upstream.body?.cancel().catch(() => undefined);
      return { kind: "bad_gateway", message: "Update feed returned an invalid content type." };
    }
    const body = await readBoundedUtf8(upstream, MAX_APPCAST_BYTES);
    if (body === null) {
      return { kind: "bad_gateway", message: "Update feed body could not be decoded within size limits." };
    }
    const parsed = parseAppcastXml(body);
    if (!parsed.ok) {
      return { kind: "bad_gateway", message: "Update feed payload is not valid Sparkle RSS XML." };
    }
    return { kind: "ok", xml: parsed.xml };
  } catch {
    return { kind: "unavailable", message: "Update feed is temporarily unavailable." };
  } finally {
    clearTimeout(timer);
  }
}

export async function fetchAppcastResponse(options?: {
  readonly fetchImpl?: FetchLike;
  readonly timeoutMs?: number;
  readonly upstreamUrl?: string;
}): Promise<Response> {
  const fetchImpl = options?.fetchImpl ?? fetch;
  const timeoutMs = options?.timeoutMs ?? UPSTREAM_TIMEOUT_MS;
  const upstreamUrl = options?.upstreamUrl ?? UPSTREAM_APPCAST_URL;
  const result = await fetchAppcastFeed(fetchImpl, upstreamUrl, timeoutMs);

  switch (result.kind) {
    case "ok":
      return new Response(result.xml, {
        status: 200,
        headers: {
          "Content-Type": "application/xml; charset=utf-8",
          "Cache-Control": APPCAST_CACHE_CONTROL,
          "X-Content-Type-Options": "nosniff",
        },
      });
    case "bad_gateway":
      return new Response(result.message, {
        status: 502,
        headers: {
          "Content-Type": "text/plain; charset=utf-8",
          "Cache-Control": "no-store",
          "X-Content-Type-Options": "nosniff",
        },
      });
    case "unavailable":
      return new Response(result.message, {
        status: 503,
        headers: {
          "Content-Type": "text/plain; charset=utf-8",
          "Cache-Control": "no-store",
          "X-Content-Type-Options": "nosniff",
        },
      });
    default: {
      const exhaustive: never = result;
      return exhaustive;
    }
  }
}

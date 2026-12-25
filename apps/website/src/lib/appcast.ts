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

export type AppcastFetchResult =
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

const XML_NAME_START = /[A-Za-z_:]/;
const XML_NAME_CHAR = /[A-Za-z0-9._:-]/;
const XML_DECL_PATTERN =
  /^<\?xml[ \t\r\n]+version[ \t\r\n]*=[ \t\r\n]*(?:"1\.[0-9]+"|'1\.[0-9]+')(?:[ \t\r\n]+encoding[ \t\r\n]*=[ \t\r\n]*(?:"[A-Za-z][A-Za-z0-9._-]*"|'[A-Za-z][A-Za-z0-9._-]*'))?(?:[ \t\r\n]+standalone[ \t\r\n]*=[ \t\r\n]*(?:"(?:yes|no)"|'(?:yes|no)'))?[ \t\r\n]*\?>$/;
const XML_ENTITY_REF_PATTERN = /^&(?:(amp|lt|gt|quot|apos)|#([0-9]+)|#x([0-9A-Fa-f]+));/;

function isValidXml10CodePoint(codePoint: number): boolean {
  return (
    codePoint === 0x9 ||
    codePoint === 0xa ||
    codePoint === 0xd ||
    (codePoint >= 0x20 && codePoint <= 0xd7ff) ||
    (codePoint >= 0xe000 && codePoint <= 0xfffd) ||
    (codePoint >= 0x10000 && codePoint <= 0x10ffff)
  );
}

function hasValidXml10Characters(source: string): boolean {
  for (const ch of source) {
    const codePoint = ch.codePointAt(0);
    if (codePoint === undefined || !isValidXml10CodePoint(codePoint)) {
      return false;
    }
  }
  return true;
}

function hasValidXmlEntities(text: string): boolean {
  let idx = text.indexOf("&");
  while (idx !== -1) {
    const match = XML_ENTITY_REF_PATTERN.exec(text.slice(idx));
    if (!match) {
      return false;
    }
    const decimalDigits = match[2];
    const hexDigits = match[3];
    if (decimalDigits !== undefined) {
      const trimmed = decimalDigits.replace(/^0+/, "") || "0";
      if (trimmed.length > 7 || !isValidXml10CodePoint(Number.parseInt(trimmed, 10))) {
        return false;
      }
    } else if (hexDigits !== undefined) {
      const trimmed = hexDigits.replace(/^0+/, "") || "0";
      if (trimmed.length > 6 || !isValidXml10CodePoint(Number.parseInt(trimmed, 16))) {
        return false;
      }
    }
    idx = text.indexOf("&", idx + match[0].length);
  }
  return true;
}

function isXmlWhitespace(ch: string | undefined): boolean {
  return ch === " " || ch === "\t" || ch === "\r" || ch === "\n";
}

function readXmlName(source: string, start: number): { readonly name: string; readonly next: number } | null {
  const first = source[start];
  if (!first || !XML_NAME_START.test(first)) {
    return null;
  }
  let end = start + 1;
  while (end < source.length && XML_NAME_CHAR.test(source[end] ?? "")) {
    end += 1;
  }
  return { name: source.slice(start, end), next: end };
}

function validateAppcastXmlStructure(source: string): "ok" | "doctype_forbidden" | "invalid_rss" {
  const stack: string[] = [];
  let pos = 0;
  let rootTag: string | null = null;
  let rootClosed = false;
  let hasChannel = false;
  let seenPrologContent = false;

  while (pos < source.length) {
    if (stack.length === 0) {
      while (pos < source.length && isXmlWhitespace(source[pos])) {
        pos += 1;
      }
      if (pos >= source.length) {
        break;
      }
      if (source[pos] !== "<") {
        return "invalid_rss";
      }
    }

    if (source[pos] !== "<") {
      const nextTag = source.indexOf("<", pos);
      const end = nextTag === -1 ? source.length : nextTag;
      const chunk = source.slice(pos, end);
      if (chunk.includes("]]>") || !hasValidXmlEntities(chunk)) {
        return "invalid_rss";
      }
      pos = end;
      continue;
    }

    if (source.startsWith("<!--", pos)) {
      const close = source.indexOf("-->", pos + 4);
      if (close === -1) {
        return "invalid_rss";
      }
      const commentBody = source.slice(pos + 4, close);
      if (commentBody.includes("--") || commentBody.endsWith("-")) {
        return "invalid_rss";
      }
      pos = close + 3;
      seenPrologContent = true;
      continue;
    }

    if (source.startsWith("<![CDATA[", pos)) {
      if (stack.length === 0) {
        return "invalid_rss";
      }
      const close = source.indexOf("]]>", pos + 9);
      if (close === -1) {
        return "invalid_rss";
      }
      pos = close + 3;
      continue;
    }

    if (source.startsWith("<?", pos)) {
      const close = source.indexOf("?>", pos + 2);
      if (close === -1) {
        return "invalid_rss";
      }
      const target = readXmlName(source, pos + 2);
      if (!target || target.next > close) {
        return "invalid_rss";
      }
      const instruction = source.slice(pos, close + 2);
      if (target.name.toLowerCase() === "xml") {
        if (pos !== 0 || seenPrologContent || !XML_DECL_PATTERN.test(instruction)) {
          return "invalid_rss";
        }
      } else if (target.next !== close && !isXmlWhitespace(source[target.next])) {
        return "invalid_rss";
      }
      pos = close + 2;
      seenPrologContent = true;
      continue;
    }

    if (source.startsWith("<!", pos)) {
      if (/^<!(?:doctype|entity)\b/i.test(source.slice(pos))) {
        return "doctype_forbidden";
      }
      return "invalid_rss";
    }

    if (source.startsWith("</", pos)) {
      const closeName = readXmlName(source, pos + 2);
      if (!closeName) {
        return "invalid_rss";
      }
      let cursor = closeName.next;
      while (cursor < source.length && isXmlWhitespace(source[cursor])) {
        cursor += 1;
      }
      if (source[cursor] !== ">") {
        return "invalid_rss";
      }
      const openName = stack.pop();
      if (openName !== closeName.name) {
        return "invalid_rss";
      }
      if (stack.length === 0) {
        rootClosed = true;
      }
      pos = cursor + 1;
      continue;
    }

    if (rootClosed) {
      return "invalid_rss";
    }
    const openName = readXmlName(source, pos + 1);
    if (!openName) {
      return "invalid_rss";
    }
    let cursor = openName.next;
    let selfClosing = false;
    const seenAttrs = new Set<string>();
    for (;;) {
      let sawWhitespace = false;
      while (cursor < source.length && isXmlWhitespace(source[cursor])) {
        sawWhitespace = true;
        cursor += 1;
      }
      if (source.startsWith("/>", cursor)) {
        selfClosing = true;
        cursor += 2;
        break;
      }
      if (source[cursor] === ">") {
        cursor += 1;
        break;
      }
      if (!sawWhitespace || cursor >= source.length) {
        return "invalid_rss";
      }
      const attr = readXmlName(source, cursor);
      if (!attr || seenAttrs.has(attr.name)) {
        return "invalid_rss";
      }
      seenAttrs.add(attr.name);
      cursor = attr.next;
      while (cursor < source.length && isXmlWhitespace(source[cursor])) {
        cursor += 1;
      }
      if (source[cursor] !== "=") {
        return "invalid_rss";
      }
      cursor += 1;
      while (cursor < source.length && isXmlWhitespace(source[cursor])) {
        cursor += 1;
      }
      const quote = source[cursor];
      if (quote !== '"' && quote !== "'") {
        return "invalid_rss";
      }
      cursor += 1;
      const valueEnd = source.indexOf(quote, cursor);
      if (valueEnd === -1) {
        return "invalid_rss";
      }
      const attrValue = source.slice(cursor, valueEnd);
      if (attrValue.includes("<") || !hasValidXmlEntities(attrValue)) {
        return "invalid_rss";
      }
      cursor = valueEnd + 1;
    }

    if (stack.length === 0) {
      rootTag = openName.name;
    } else if (stack.length === 1 && stack[0] === "rss" && openName.name === "channel") {
      hasChannel = true;
    }
    if (selfClosing) {
      if (stack.length === 0) {
        rootClosed = true;
      }
    } else {
      stack.push(openName.name);
    }
    seenPrologContent = true;
    pos = cursor;
  }

  if (stack.length !== 0 || !rootClosed || rootTag !== "rss" || !hasChannel) {
    return "invalid_rss";
  }
  return "ok";
}

export function parseAppcastXml(rawBody: string): AppcastParseResult {
  if (Buffer.byteLength(rawBody, "utf8") > MAX_APPCAST_BYTES) {
    return { ok: false, reason: "too_large" };
  }
  const withoutBom = rawBody.replace(/^\uFEFF/, "");
  if (withoutBom.trim().length === 0) {
    return { ok: false, reason: "empty" };
  }
  if (!hasValidXml10Characters(withoutBom)) {
    return { ok: false, reason: "invalid_rss" };
  }
  const verdict = validateAppcastXmlStructure(withoutBom);
  if (verdict !== "ok") {
    return { ok: false, reason: verdict };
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

export async function fetchAppcastFeed({
  fetchImpl = fetch,
  upstreamUrl = UPSTREAM_APPCAST_URL,
  timeoutMs = UPSTREAM_TIMEOUT_MS,
  caching = { cache: "no-store" },
}: {
  readonly fetchImpl?: FetchLike;
  readonly upstreamUrl?: string;
  readonly timeoutMs?: number;
  readonly caching?: Pick<RequestInit, "cache" | "next">;
}): Promise<AppcastFetchResult> {
  const controller = new AbortController();
  const timer = setTimeout(() => {
    controller.abort();
  }, timeoutMs);

  let upstream: Response;
  try {
    upstream = await fetchImpl(upstreamUrl, {
      ...caching,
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
  const result = await fetchAppcastFeed({ ...options });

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

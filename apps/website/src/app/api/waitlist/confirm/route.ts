import { NextResponse } from "next/server";

import { loadNewestMacRelease } from "@/lib/mac-release";
import { createSlidingWindowLimiter } from "@/lib/waitlist/rate-limit";
import { createResendMailerPort, finishVerify, readWaitlistEnv } from "@/lib/waitlist/resend-port";

export const dynamic = "force-dynamic";

const MAX_BODY_BYTES = 4 * 1024;
const ipLimiter = createSlidingWindowLimiter({ maxRequests: 20, windowMs: 15 * 60 * 1000 });

function clientIp(request: Request): string {
  const forwarded = request.headers.get("x-forwarded-for");
  if (forwarded) {
    const first = forwarded.split(",")[0]?.trim();
    if (first) {
      return first;
    }
  }
  return request.headers.get("x-real-ip")?.trim() || "unknown";
}

function noStoreJson(body: unknown, status: number, extraHeaders?: Record<string, string>): NextResponse {
  return NextResponse.json(body, {
    status,
    headers: {
      "Cache-Control": "no-store",
      "X-Content-Type-Options": "nosniff",
      ...extraHeaders,
    },
  });
}

export async function POST(request: Request): Promise<NextResponse> {
  const ip = clientIp(request);
  const ipCheck = ipLimiter.check(ip);
  if (!ipCheck.allowed) {
    return noStoreJson(
      { error: "Too many confirmation attempts. Wait a few minutes and try again." },
      429,
      { "Retry-After": String(ipCheck.retryAfterSeconds) },
    );
  }

  let rawText: string;
  try {
    rawText = await request.text();
  } catch {
    return noStoreJson({ error: "Could not read request body." }, 400);
  }
  if (Buffer.byteLength(rawText, "utf8") > MAX_BODY_BYTES) {
    return noStoreJson({ error: "Request body is too large." }, 413);
  }

  let parsedBody: unknown;
  try {
    parsedBody = JSON.parse(rawText);
  } catch {
    return noStoreJson({ error: "Request must be valid JSON." }, 400);
  }

  const token =
    typeof parsedBody === "object" &&
    parsedBody !== null &&
    "token" in parsedBody &&
    typeof parsedBody.token === "string"
      ? parsedBody.token.trim()
      : "";

  if (token.length === 0) {
    return noStoreJson({ error: "Missing verification token." }, 400);
  }

  const env = readWaitlistEnv();
  if (!env.ok) {
    return noStoreJson({ error: "The release list is temporarily unavailable. Try again shortly." }, 503);
  }

  let release;
  try {
    release = await loadNewestMacRelease();
  } catch {
    return noStoreJson({ error: "Release metadata is temporarily unavailable. Try again shortly." }, 503);
  }

  const port = createResendMailerPort(env.config);
  const outcome = await finishVerify({
    token,
    release,
    tokenSecret: env.config.tokenSecret,
    port,
  });

  if (!outcome.ok) {
    return noStoreJson({ error: outcome.error.message }, outcome.error.status);
  }

  return noStoreJson(
    {
      status: outcome.receipt.status,
      plate: outcome.receipt.plate,
    },
    200,
  );
}

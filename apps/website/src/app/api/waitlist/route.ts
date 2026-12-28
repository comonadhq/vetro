import { NextResponse } from "next/server";

import { loadNewestMacRelease } from "@/lib/mac-release";
import { createSlidingWindowLimiter } from "@/lib/waitlist/rate-limit";
import {
  createResendMailerPort,
  readWaitlistEnv,
  requestVerify,
  verifyTurnstileToken,
} from "@/lib/waitlist/resend-port";
import { parseEntry } from "@/lib/waitlist/schema";

export const dynamic = "force-dynamic";

const MAX_BODY_BYTES = 8 * 1024;
const WINDOW_MS = 15 * 60 * 1000;

const ipLimiter = createSlidingWindowLimiter({ maxRequests: 10, windowMs: WINDOW_MS });
const emailLimiter = createSlidingWindowLimiter({ maxRequests: 3, windowMs: WINDOW_MS });

const UNIFORM_ACCEPTED = {
  status: "check_email" as const,
  message: "Check your inbox for a confirmation link to join the Vetro 1.0 release list and receive your setup plate.",
};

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
      { error: "Too many requests. Wait a few minutes and try again." },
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

  const parsed = parseEntry(parsedBody);
  if (!parsed.ok) {
    return noStoreJson({ error: parsed.error.message, code: parsed.error.code }, 400);
  }
  if (parsed.kind === "decoy") {
    return noStoreJson(UNIFORM_ACCEPTED, 202);
  }

  const env = readWaitlistEnv();
  if (!env.ok) {
    return noStoreJson({ error: "The release list is temporarily unavailable. Try again shortly." }, 503);
  }

  if (env.config.turnstileSecretKey) {
    const turnstileToken =
      typeof parsedBody === "object" &&
      parsedBody !== null &&
      "turnstileToken" in parsedBody &&
      typeof parsedBody.turnstileToken === "string"
        ? parsedBody.turnstileToken
        : "";
    const passed = await verifyTurnstileToken({
      secretKey: env.config.turnstileSecretKey,
      token: turnstileToken,
      ip,
    });
    if (!passed) {
      return noStoreJson({ error: "Please complete the verification check and try again." }, 400);
    }
  }

  const emailCheck = emailLimiter.check(parsed.submission.email);
  if (!emailCheck.allowed) {
    return noStoreJson(
      { error: "A confirmation email was recently sent to this address. Check your inbox or wait a few minutes." },
      429,
      { "Retry-After": String(emailCheck.retryAfterSeconds) },
    );
  }

  let release;
  try {
    release = await loadNewestMacRelease();
  } catch {
    return noStoreJson({ error: "Release metadata is temporarily unavailable. Try again shortly." }, 503);
  }

  const port = createResendMailerPort(env.config);
  const outcome = await requestVerify({
    submission: parsed.submission,
    release,
    config: env.config,
    port,
  });

  if (!outcome.ok) {
    return noStoreJson({ error: outcome.error.message }, outcome.error.status);
  }

  return noStoreJson(UNIFORM_ACCEPTED, 202);
}

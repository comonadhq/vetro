import { createHash, createHmac, timingSafeEqual } from "node:crypto";

import {
  normalizeEmail,
  parsePlateChoices,
  waitlistSources,
  type PlateChoices,
  type WaitlistSource,
  type WaitlistSubmission,
} from "@/lib/waitlist/schema";

export const WAITLIST_TOKEN_TTL_MS = 24 * 60 * 60 * 1000;
export const MIN_TOKEN_SECRET_BYTES = 32;
const MAX_CLOCK_SKEW_MS = 60 * 1000;
const TOKEN_VERSION = 1;
const MAX_TOKEN_LENGTH = 2048;

type RawTokenPayload = {
  readonly v: typeof TOKEN_VERSION;
  readonly email: string;
  readonly choices: PlateChoices;
  readonly source: WaitlistSource;
  readonly iat: number;
  readonly exp: number;
};

export type SignedToken = {
  readonly token: string;
  readonly tokenId: string;
  readonly issuedAt: number;
  readonly expiresAt: number;
};

export type VerifiedClaim = {
  readonly email: string;
  readonly choices: PlateChoices;
  readonly source: WaitlistSource;
  readonly issuedAt: number;
  readonly expiresAt: number;
  readonly tokenId: string;
};

export type TokenIssueResult =
  | { readonly ok: true; readonly signed: SignedToken }
  | { readonly ok: false; readonly reason: "misconfigured_secret" };

export type TokenVerifyError =
  | "misconfigured_secret"
  | "malformed"
  | "invalid_signature"
  | "invalid_payload"
  | "expired";

export type TokenVerifyResult =
  | { readonly ok: true; readonly claim: VerifiedClaim }
  | { readonly ok: false; readonly reason: TokenVerifyError };

function isStrongSecret(secret: string): boolean {
  return Buffer.byteLength(secret, "utf8") >= MIN_TOKEN_SECRET_BYTES;
}

function signSegment(encodedPayload: string, secret: string): Buffer {
  return createHmac("sha256", secret).update(encodedPayload, "utf8").digest();
}

export function tokenIdFor(token: string): string {
  return createHash("sha256").update(token, "utf8").digest("hex").slice(0, 32);
}

export function issueToken(
  submission: WaitlistSubmission,
  secret: string,
  nowMs: number = Date.now(),
): TokenIssueResult {
  if (!isStrongSecret(secret)) {
    return { ok: false, reason: "misconfigured_secret" };
  }
  const issuedAt = Math.floor(nowMs);
  const expiresAt = issuedAt + WAITLIST_TOKEN_TTL_MS;
  const payload: RawTokenPayload = {
    v: TOKEN_VERSION,
    email: submission.email,
    choices: submission.choices,
    source: submission.source,
    iat: issuedAt,
    exp: expiresAt,
  };
  const encodedPayload = Buffer.from(JSON.stringify(payload), "utf8").toString("base64url");
  const encodedSig = signSegment(encodedPayload, secret).toString("base64url");
  const token = `${encodedPayload}.${encodedSig}`;
  return {
    ok: true,
    signed: {
      token,
      tokenId: tokenIdFor(token),
      issuedAt,
      expiresAt,
    },
  };
}

export function verifyClaim(
  token: string,
  secret: string,
  nowMs: number = Date.now(),
): TokenVerifyResult {
  if (!isStrongSecret(secret)) {
    return { ok: false, reason: "misconfigured_secret" };
  }
  if (token.length === 0 || token.length > MAX_TOKEN_LENGTH) {
    return { ok: false, reason: "malformed" };
  }
  const parts = token.split(".");
  if (parts.length !== 2) {
    return { ok: false, reason: "malformed" };
  }
  const [encodedPayload, encodedSig] = parts;
  if (!encodedPayload || !encodedSig || !/^[A-Za-z0-9_-]+$/.test(encodedPayload) || !/^[A-Za-z0-9_-]+$/.test(encodedSig)) {
    return { ok: false, reason: "malformed" };
  }

  const providedSig = Buffer.from(encodedSig, "base64url");
  const expectedSig = signSegment(encodedPayload, secret);
  if (providedSig.length !== expectedSig.length || !timingSafeEqual(providedSig, expectedSig)) {
    return { ok: false, reason: "invalid_signature" };
  }

  let parsed: unknown;
  try {
    const decoded = Buffer.from(encodedPayload, "base64url").toString("utf8");
    parsed = JSON.parse(decoded);
  } catch {
    return { ok: false, reason: "invalid_payload" };
  }

  if (typeof parsed !== "object" || parsed === null || Array.isArray(parsed)) {
    return { ok: false, reason: "invalid_payload" };
  }
  const record = parsed as Record<string, unknown>;
  if (record.v !== TOKEN_VERSION || typeof record.email !== "string") {
    return { ok: false, reason: "invalid_payload" };
  }
  const email = normalizeEmail(record.email);
  const choices = parsePlateChoices(record.choices);
  const source = record.source;
  const iat = record.iat;
  const exp = record.exp;

  if (
    email === null ||
    choices === null ||
    typeof source !== "string" ||
    !(waitlistSources as readonly string[]).includes(source) ||
    typeof iat !== "number" ||
    typeof exp !== "number" ||
    !Number.isFinite(iat) ||
    !Number.isFinite(exp) ||
    exp <= iat
  ) {
    return { ok: false, reason: "invalid_payload" };
  }

  if (nowMs >= exp || iat > nowMs + MAX_CLOCK_SKEW_MS) {
    return { ok: false, reason: "expired" };
  }

  return {
    ok: true,
    claim: {
      email,
      choices,
      source: source as WaitlistSource,
      issuedAt: iat,
      expiresAt: exp,
      tokenId: tokenIdFor(token),
    },
  };
}

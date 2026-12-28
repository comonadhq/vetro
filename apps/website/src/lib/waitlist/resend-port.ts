import { Resend } from "resend";

import type { MacRelease } from "@/lib/mac-release";
import { site } from "@/lib/site";
import { buildPlate, plateCode, type SetupPlate } from "@/lib/waitlist/blueprint";
import { renderVerificationEmail, renderWelcomePlateEmail } from "@/lib/waitlist/emails";
import type { PlateChoices, WaitlistSource, WaitlistSubmission } from "@/lib/waitlist/schema";
import { issueToken, verifyClaim, type TokenVerifyError, type VerifiedClaim } from "@/lib/waitlist/token";

export const RESEND_TIMEOUT_MS = 8_000;

export const WAITLIST_CONTACT_PROPERTIES = [
  { key: "mac_setup", type: "string", fallbackValue: "" },
  { key: "client_device", type: "string", fallbackValue: "" },
  { key: "route_preference", type: "string", fallbackValue: "" },
  { key: "workflow_focus", type: "string", fallbackValue: "" },
  { key: "plate_code", type: "string", fallbackValue: "" },
  { key: "waitlist_source", type: "string", fallbackValue: "" },
  { key: "confirmed_at", type: "string", fallbackValue: "" },
] as const;

export type WaitlistEnvConfig = {
  readonly resendApiKey: string;
  readonly fromEmail: string;
  readonly tokenSecret: string;
  readonly siteUrl: string;
  readonly segmentId?: string;
  readonly topicId?: string;
  readonly turnstileSecretKey?: string;
  readonly turnstileSiteKey?: string;
};

export type WaitlistEnvResult =
  | { readonly ok: true; readonly config: WaitlistEnvConfig }
  | { readonly ok: false; readonly reason: "misconfigured" };

export type MailerOutcome =
  | { readonly ok: true; readonly id?: string }
  | { readonly ok: false; readonly reason: "rate_limited" | "timeout" | "upstream_error" };

export type ConfirmedContactRecord = {
  readonly email: string;
  readonly choices: PlateChoices;
  readonly plateCode: string;
  readonly source: WaitlistSource;
  readonly confirmedAtIso: string;
  readonly signal?: AbortSignal;
};

export type WaitlistMailerPort = {
  sendVerify(input: {
    readonly to: string;
    readonly verifyUrl: string;
    readonly plate: SetupPlate;
    readonly idempotencyKey: string;
    readonly signal?: AbortSignal;
  }): Promise<MailerOutcome>;
  upsertContact(record: ConfirmedContactRecord): Promise<MailerOutcome>;
  sendPlate(input: {
    readonly to: string;
    readonly plate: SetupPlate;
    readonly idempotencyKey: string;
    readonly signal?: AbortSignal;
  }): Promise<MailerOutcome>;
};

export type VerifyReceipt = {
  readonly status: "check_email";
  readonly tokenId: string;
  readonly plateCode: string;
};

export type ConfirmedReceipt = {
  readonly status: "confirmed";
  readonly email: string;
  readonly plate: SetupPlate;
  readonly tokenId: string;
};

export type WaitlistDeliveryError =
  | { readonly code: "misconfigured"; readonly status: 503; readonly message: string }
  | { readonly code: "upstream_unavailable"; readonly status: 503; readonly message: string }
  | { readonly code: "token_invalid"; readonly status: 400; readonly reason: TokenVerifyError; readonly message: string };

export type RequestVerifyResult =
  | { readonly ok: true; readonly receipt: VerifyReceipt }
  | { readonly ok: false; readonly error: WaitlistDeliveryError };

export type FinishVerifyResult =
  | { readonly ok: true; readonly receipt: ConfirmedReceipt }
  | { readonly ok: false; readonly error: WaitlistDeliveryError };

function cleanEnv(value: string | undefined): string | undefined {
  const trimmed = value?.trim();
  return trimmed && trimmed.length > 0 ? trimmed : undefined;
}

export function parseSiteOrigin(raw: string | undefined): string | null {
  const trimmed = cleanEnv(raw);
  if (!trimmed) {
    return site.url;
  }
  let parsed: URL;
  try {
    parsed = new URL(trimmed);
  } catch {
    return null;
  }
  if (
    parsed.protocol !== "https:" ||
    parsed.username.length > 0 ||
    parsed.password.length > 0 ||
    parsed.search.length > 0 ||
    parsed.hash.length > 0 ||
    parsed.pathname !== "/"
  ) {
    return null;
  }
  return parsed.origin;
}

export function readWaitlistEnv(
  env: Readonly<Record<string, string | undefined>> = process.env,
): WaitlistEnvResult {
  const resendApiKey = cleanEnv(env.RESEND_API_KEY);
  const fromEmail = cleanEnv(env.RESEND_FROM_EMAIL);
  const tokenSecret = cleanEnv(env.WAITLIST_TOKEN_SECRET);
  if (!resendApiKey || !fromEmail || !tokenSecret || Buffer.byteLength(tokenSecret, "utf8") < 32) {
    return { ok: false, reason: "misconfigured" };
  }
  const siteUrl = parseSiteOrigin(env.NEXT_PUBLIC_SITE_URL);
  if (siteUrl === null) {
    return { ok: false, reason: "misconfigured" };
  }
  const turnstileSecretKey = cleanEnv(env.TURNSTILE_SECRET_KEY);
  const turnstileSiteKey = cleanEnv(env.NEXT_PUBLIC_TURNSTILE_SITE_KEY);
  if (turnstileSecretKey && !turnstileSiteKey) {
    return { ok: false, reason: "misconfigured" };
  }
  return {
    ok: true,
    config: {
      resendApiKey,
      fromEmail,
      tokenSecret,
      siteUrl,
      segmentId: cleanEnv(env.RESEND_WAITLIST_SEGMENT_ID),
      topicId: cleanEnv(env.RESEND_WAITLIST_TOPIC_ID),
      turnstileSecretKey,
      turnstileSiteKey,
    },
  };
}

type ResendErrorLike = {
  readonly name?: string;
  readonly message?: string;
  readonly statusCode?: number | null;
};

function classifyResendError(error: ResendErrorLike, signal?: AbortSignal): MailerOutcome {
  if (signal?.aborted) {
    return { ok: false, reason: "timeout" };
  }
  if (error.statusCode === 429 || error.name === "rate_limit_exceeded") {
    return { ok: false, reason: "rate_limited" };
  }
  return { ok: false, reason: "upstream_error" };
}

function isAlreadyExistsError(error: ResendErrorLike): boolean {
  const message = (error.message ?? "").toLowerCase();
  return error.statusCode === 409 || message.includes("already exists") || message.includes("duplicate");
}

function isNotFoundError(error: ResendErrorLike): boolean {
  const message = (error.message ?? "").toLowerCase();
  return error.statusCode === 404 || error.name === "not_found" || message.includes("not found");
}

function isMissingContactPropertyError(error: ResendErrorLike): boolean {
  const message = (error.message ?? "").toLowerCase();
  return (
    (error.statusCode === 422 || error.statusCode === 400 || error.name === "validation_error") &&
    message.includes("propert")
  );
}

function isAbortLike(error: unknown, signal?: AbortSignal): boolean {
  if (signal?.aborted) {
    return true;
  }
  return error instanceof Error && error.name === "AbortError";
}

async function withDeadline<T>(
  operation: (signal: AbortSignal) => Promise<T>,
  timeoutMs: number,
  externalSignal?: AbortSignal,
): Promise<{ readonly timedOut: false; readonly value: T } | { readonly timedOut: true }> {
  const controller = new AbortController();
  let timer: ReturnType<typeof setTimeout> | undefined;

  const onExternalAbort = () => {
    controller.abort(externalSignal?.reason);
  };

  if (externalSignal) {
    if (externalSignal.aborted) {
      return { timedOut: true };
    }
    externalSignal.addEventListener("abort", onExternalAbort, { once: true });
  }

  try {
    const abortPromise = new Promise<"__timeout__">((resolve) => {
      const finishTimeout = () => {
        controller.abort();
        resolve("__timeout__");
      };
      controller.signal.addEventListener("abort", () => resolve("__timeout__"), { once: true });
      timer = setTimeout(finishTimeout, timeoutMs);
    });

    const value = await Promise.race<T | "__timeout__">([operation(controller.signal), abortPromise]);
    if (value === "__timeout__" || controller.signal.aborted) {
      return { timedOut: true };
    }
    return { timedOut: false, value };
  } catch (error: unknown) {
    if (isAbortLike(error, controller.signal)) {
      return { timedOut: true };
    }
    throw error;
  } finally {
    if (timer !== undefined) {
      clearTimeout(timer);
    }
    if (externalSignal) {
      externalSignal.removeEventListener("abort", onExternalAbort);
    }
  }
}

function readExistingConfirmedAt(properties: unknown): string | undefined {
  if (typeof properties !== "object" || properties === null || !("confirmed_at" in properties)) {
    return undefined;
  }
  const entry = (properties as Record<string, unknown>).confirmed_at;
  if (typeof entry === "string" && entry.trim().length > 0) {
    return entry.trim();
  }
  if (
    typeof entry === "object" &&
    entry !== null &&
    "value" in entry &&
    typeof (entry as { readonly value: unknown }).value === "string"
  ) {
    const value = (entry as { readonly value: string }).value.trim();
    return value.length > 0 ? value : undefined;
  }
  return undefined;
}

async function ensureContactProperties(resend: Resend, signal: AbortSignal): Promise<MailerOutcome> {
  for (const prop of WAITLIST_CONTACT_PROPERTIES) {
    if (signal.aborted) {
      return { ok: false, reason: "timeout" };
    }
    const result = await resend.contactProperties.create(
      { key: prop.key, type: prop.type, fallbackValue: prop.fallbackValue },
      { signal },
    );
    if (signal.aborted) {
      return { ok: false, reason: "timeout" };
    }
    if (result.error && !isAlreadyExistsError(result.error)) {
      return classifyResendError(result.error, signal);
    }
  }
  return { ok: true };
}

export function createResendMailerPort(
  config: WaitlistEnvConfig,
  timeoutMs: number = RESEND_TIMEOUT_MS,
): WaitlistMailerPort {
  const resend = new Resend(config.resendApiKey);

  return {
    async sendVerify({ to, verifyUrl, plate, idempotencyKey, signal: externalSignal }) {
      const rendered = renderVerificationEmail({ verifyUrl, plate });
      try {
        const result = await withDeadline(
          (signal) =>
            resend.emails.send(
              {
                from: config.fromEmail,
                to,
                subject: rendered.subject,
                html: rendered.html,
                text: rendered.text,
                headers: {
                  "Auto-Submitted": "auto-generated",
                  "X-Auto-Response-Suppress": "OOF, AutoReply",
                },
                tags: [
                  { name: "flow", value: "waitlist_verify" },
                  { name: "plate", value: plate.code },
                ],
              },
              { idempotencyKey, signal },
            ),
          timeoutMs,
          externalSignal,
        );
        if (result.timedOut) {
          return { ok: false, reason: "timeout" };
        }
        if (result.value.error) {
          return classifyResendError(result.value.error, externalSignal);
        }
        return { ok: true, id: result.value.data?.id };
      } catch (error: unknown) {
        return { ok: false, reason: isAbortLike(error, externalSignal) ? "timeout" : "upstream_error" };
      }
    },

    async upsertContact(record) {
      const baseProperties = {
        mac_setup: record.choices.mac,
        client_device: record.choices.device,
        route_preference: record.choices.route,
        workflow_focus: record.choices.workflow,
        plate_code: record.plateCode,
        waitlist_source: record.source,
      };
      const segments = config.segmentId ? [{ id: config.segmentId }] : undefined;
      const topics = config.topicId ? [{ id: config.topicId, subscription: "opt_in" as const }] : undefined;

      try {
        const outcome = await withDeadline<MailerOutcome>(
          async (signal) => {
            const buildProps = (confirmedAt: string) => ({
              ...baseProperties,
              confirmed_at: confirmedAt,
            });

            const updateExisting = async (existingProperties: unknown): Promise<MailerOutcome> => {
              const confirmedAt = readExistingConfirmedAt(existingProperties) ?? record.confirmedAtIso;
              const properties = buildProps(confirmedAt);

              let updated = await resend.contacts.update(
                { email: record.email, properties },
                { signal },
              );
              if (signal.aborted) {
                return { ok: false, reason: "timeout" };
              }
              if (updated.error && isMissingContactPropertyError(updated.error)) {
                const ensured = await ensureContactProperties(resend, signal);
                if (!ensured.ok) {
                  return ensured;
                }
                updated = await resend.contacts.update(
                  { email: record.email, properties },
                  { signal },
                );
                if (signal.aborted) {
                  return { ok: false, reason: "timeout" };
                }
              }
              if (updated.error) {
                return classifyResendError(updated.error, signal);
              }

              if (config.segmentId) {
                const added = await resend.contacts.segments.add(
                  { email: record.email, segmentId: config.segmentId },
                  { signal },
                );
                if (signal.aborted) {
                  return { ok: false, reason: "timeout" };
                }
                if (added.error && !isAlreadyExistsError(added.error)) {
                  return classifyResendError(added.error, signal);
                }
              }

              if (config.topicId) {
                const topicUpdated = await resend.contacts.topics.update(
                  {
                    email: record.email,
                    topics: [{ id: config.topicId, subscription: "opt_in" }],
                  },
                  { signal },
                );
                if (signal.aborted) {
                  return { ok: false, reason: "timeout" };
                }
                if (topicUpdated.error) {
                  return classifyResendError(topicUpdated.error, signal);
                }
              }

              return { ok: true, id: updated.data?.id };
            };

            const existing = await resend.contacts.get({ email: record.email }, { signal });
            if (signal.aborted) {
              return { ok: false, reason: "timeout" };
            }
            if (!existing.error && existing.data) {
              return updateExisting(existing.data.properties);
            }
            if (existing.error && !isNotFoundError(existing.error)) {
              return classifyResendError(existing.error, signal);
            }

            const properties = buildProps(record.confirmedAtIso);
            let created = await resend.contacts.create(
              {
                email: record.email,
                properties,
                segments,
                topics,
              },
              { signal },
            );
            if (signal.aborted) {
              return { ok: false, reason: "timeout" };
            }
            if (created.error && isMissingContactPropertyError(created.error)) {
              const ensured = await ensureContactProperties(resend, signal);
              if (!ensured.ok) {
                return ensured;
              }
              created = await resend.contacts.create(
                {
                  email: record.email,
                  properties,
                  segments,
                  topics,
                },
                { signal },
              );
              if (signal.aborted) {
                return { ok: false, reason: "timeout" };
              }
            }
            if (!created.error) {
              return { ok: true, id: created.data?.id };
            }
            if (isAlreadyExistsError(created.error)) {
              const refetch = await resend.contacts.get({ email: record.email }, { signal });
              if (signal.aborted) {
                return { ok: false, reason: "timeout" };
              }
              if (refetch.error) {
                return classifyResendError(refetch.error, signal);
              }
              if (!refetch.data) {
                return { ok: false, reason: "upstream_error" };
              }
              return updateExisting(refetch.data.properties);
            }
            return classifyResendError(created.error, signal);
          },
          timeoutMs,
          record.signal,
        );

        if (outcome.timedOut) {
          return { ok: false, reason: "timeout" };
        }
        return outcome.value;
      } catch (error: unknown) {
        return { ok: false, reason: isAbortLike(error, record.signal) ? "timeout" : "upstream_error" };
      }
    },

    async sendPlate({ to, plate, idempotencyKey, signal: externalSignal }) {
      const downloadUrl = new URL(site.downloadPath, config.siteUrl).toString();
      const rendered = renderWelcomePlateEmail({ plate, downloadUrl });
      try {
        const result = await withDeadline(
          (signal) =>
            resend.emails.send(
              {
                from: config.fromEmail,
                to,
                subject: rendered.subject,
                html: rendered.html,
                text: rendered.text,
                ...(config.topicId ? { topicId: config.topicId } : {}),
                headers: {
                  "Auto-Submitted": "auto-generated",
                  "X-Auto-Response-Suppress": "OOF, AutoReply",
                },
                tags: [
                  { name: "flow", value: "waitlist_welcome_plate" },
                  { name: "plate", value: plate.code },
                ],
              },
              { idempotencyKey, signal },
            ),
          timeoutMs,
          externalSignal,
        );
        if (result.timedOut) {
          return { ok: false, reason: "timeout" };
        }
        if (result.value.error) {
          return classifyResendError(result.value.error, externalSignal);
        }
        return { ok: true, id: result.value.data?.id };
      } catch (error: unknown) {
        return { ok: false, reason: isAbortLike(error, externalSignal) ? "timeout" : "upstream_error" };
      }
    },
  };
}

export async function verifyTurnstileToken({
  secretKey,
  token,
  ip,
  fetchImpl = fetch,
  timeoutMs = 5_000,
}: {
  readonly secretKey: string;
  readonly token: string;
  readonly ip: string;
  readonly fetchImpl?: typeof fetch;
  readonly timeoutMs?: number;
}): Promise<boolean> {
  if (token.trim().length === 0) {
    return false;
  }
  try {
    const body = new URLSearchParams({ secret: secretKey, response: token, remoteip: ip });
    const result = await withDeadline(async (signal) => {
      const response = await fetchImpl("https://challenges.cloudflare.com/turnstile/v0/siteverify", {
        method: "POST",
        headers: { "Content-Type": "application/x-www-form-urlencoded" },
        body,
        signal,
      });
      if (!response.ok) {
        return false;
      }
      const data: unknown = await response.json();
      return typeof data === "object" && data !== null && "success" in data && data.success === true;
    }, timeoutMs);
    if (result.timedOut) {
      return false;
    }
    return result.value;
  } catch {
    return false;
  }
}

export async function requestVerify({
  submission,
  release,
  config,
  port,
  nowMs = Date.now(),
  timeoutMs = RESEND_TIMEOUT_MS,
}: {
  readonly submission: WaitlistSubmission;
  readonly release: MacRelease;
  readonly config: Pick<WaitlistEnvConfig, "tokenSecret" | "siteUrl">;
  readonly port: WaitlistMailerPort;
  readonly nowMs?: number;
  readonly timeoutMs?: number;
}): Promise<RequestVerifyResult> {
  const origin = parseSiteOrigin(config.siteUrl);
  if (origin === null) {
    return {
      ok: false,
      error: {
        code: "misconfigured",
        status: 503,
        message: "The release list is temporarily unavailable. Try again shortly.",
      },
    };
  }
  const issued = issueToken(submission, config.tokenSecret, nowMs);
  if (!issued.ok) {
    return {
      ok: false,
      error: {
        code: "misconfigured",
        status: 503,
        message: "The release list is temporarily unavailable. Try again shortly.",
      },
    };
  }
  const plate = buildPlate(submission.choices, release);
  const verifyTarget = new URL("/waitlist/confirm", origin);
  verifyTarget.searchParams.set("token", issued.signed.token);

  const shared = new AbortController();
  const timer = setTimeout(() => shared.abort(), timeoutMs);
  try {
    const outcome = await port.sendVerify({
      to: submission.email,
      verifyUrl: verifyTarget.toString(),
      plate,
      idempotencyKey: `waitlist-verify-${issued.signed.tokenId}`,
      signal: shared.signal,
    });
    if (!outcome.ok) {
      return {
        ok: false,
        error: {
          code: "upstream_unavailable",
          status: 503,
          message: "Could not send the confirmation email right now. Please try again shortly.",
        },
      };
    }
    return {
      ok: true,
      receipt: {
        status: "check_email",
        tokenId: issued.signed.tokenId,
        plateCode: plate.code,
      },
    };
  } finally {
    clearTimeout(timer);
  }
}

export async function finishVerify({
  token,
  release,
  tokenSecret,
  port,
  nowMs = Date.now(),
  timeoutMs = RESEND_TIMEOUT_MS,
}: {
  readonly token: string;
  readonly release: MacRelease;
  readonly tokenSecret: string;
  readonly port: WaitlistMailerPort;
  readonly nowMs?: number;
  readonly timeoutMs?: number;
}): Promise<FinishVerifyResult> {
  const verified = verifyClaim(token, tokenSecret, nowMs);
  if (!verified.ok) {
    if (verified.reason === "misconfigured_secret") {
      return {
        ok: false,
        error: {
          code: "misconfigured",
          status: 503,
          message: "The release list is temporarily unavailable. Try again shortly.",
        },
      };
    }
    const message =
      verified.reason === "expired"
        ? "This verification link has expired. Enter your email again to get a fresh link."
        : "This verification link is invalid. Enter your email again to get a fresh link.";
    return {
      ok: false,
      error: {
        code: "token_invalid",
        status: 400,
        reason: verified.reason,
        message,
      },
    };
  }

  return completeVerifiedClaim({ claim: verified.claim, release, port, nowMs, timeoutMs });
}

async function completeVerifiedClaim({
  claim,
  release,
  port,
  nowMs,
  timeoutMs,
}: {
  readonly claim: VerifiedClaim;
  readonly release: MacRelease;
  readonly port: WaitlistMailerPort;
  readonly nowMs: number;
  readonly timeoutMs: number;
}): Promise<FinishVerifyResult> {
  const plate = buildPlate(claim.choices, release);
  const code = plateCode(claim.choices);
  const shared = new AbortController();
  const timer = setTimeout(() => shared.abort(), timeoutMs);

  try {
    const contactOutcome = await port.upsertContact({
      email: claim.email,
      choices: claim.choices,
      plateCode: code,
      source: claim.source,
      confirmedAtIso: new Date(nowMs).toISOString(),
      signal: shared.signal,
    });
    if (!contactOutcome.ok) {
      return {
        ok: false,
        error: {
          code: "upstream_unavailable",
          status: 503,
          message: "Could not finish confirmation right now. Press confirm again in a moment.",
        },
      };
    }

    const emailOutcome = await port.sendPlate({
      to: claim.email,
      plate,
      idempotencyKey: `waitlist-plate-${claim.tokenId}`,
      signal: shared.signal,
    });
    if (!emailOutcome.ok) {
      return {
        ok: false,
        error: {
          code: "upstream_unavailable",
          status: 503,
          message: "Your email is on the list, but sending the setup guide failed. Press confirm again to retry.",
        },
      };
    }

    return {
      ok: true,
      receipt: {
        status: "confirmed",
        email: claim.email,
        plate,
        tokenId: claim.tokenId,
      },
    };
  } finally {
    clearTimeout(timer);
  }
}

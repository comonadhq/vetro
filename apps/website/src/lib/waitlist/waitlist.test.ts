import assert from "node:assert/strict";
import { readFileSync } from "node:fs";
import { test } from "node:test";
import React from "react";
import { renderToStaticMarkup } from "react-dom/server";

import { Field, FieldError } from "@ui-sdk/react/field";

import { POST as waitlistPost } from "@/app/api/waitlist/route";
import { POST as confirmPost } from "@/app/api/waitlist/confirm/route";
import WaitlistConfirmPage from "@/app/waitlist/confirm/page";
import { PointerTouchBand } from "@/components/home/pointer-touch-band";
import { RoutesCanvasBand } from "@/components/home/routes-canvas-band";
import {
  SegmentedControl,
  SegmentedControlIndicator,
  SegmentedControlItem,
} from "@/components/ui/segmented-control";
import { WaitlistForm } from "@/components/ui/waitlist-form";
import { createCanvasCoordinator, resolveCanvasPlayback } from "@/lib/canvas-coordinator";
import { publicRelease } from "@/lib/test-release";
import { buildPlate, plateCode } from "@/lib/waitlist/blueprint";
import { renderVerificationEmail, renderWelcomePlateEmail } from "@/lib/waitlist/emails";
import { createSlidingWindowLimiter } from "@/lib/waitlist/rate-limit";
import {
  createResendMailerPort,
  finishVerify,
  parseSiteOrigin,
  readWaitlistEnv,
  requestVerify,
  verifyTurnstileToken,
  WAITLIST_CONTACT_PROPERTIES,
  type ConfirmedContactRecord,
  type MailerOutcome,
  type WaitlistEnvConfig,
  type WaitlistMailerPort,
} from "@/lib/waitlist/resend-port";
import {
  clientDeviceOptions,
  defaultPlateChoices,
  macHardwareOptions,
  networkRouteOptions,
  parseEntry,
  workflowFocusOptions,
  type PlateChoices,
} from "@/lib/waitlist/schema";
import { issueToken, verifyClaim, WAITLIST_TOKEN_TTL_MS } from "@/lib/waitlist/token";

const release = publicRelease();
const SECRET = "a-very-strong-test-secret-of-at-least-32-bytes!!";
const OTHER_SECRET = "another-different-secret-of-at-least-32-bytes!!";
const NOW = Date.UTC(2026, 11, 28, 12, 0, 0);

const BASE_CONFIG: WaitlistEnvConfig = {
  resendApiKey: "re_test_key_123",
  fromEmail: "Vetro <hello@mail.vetro.comonad.co.uk>",
  tokenSecret: SECRET,
  siteUrl: "https://vetro.comonad.co.uk",
  segmentId: "seg_vetro_v1",
  topicId: "top_vetro_v1",
};

function createFakeMailer(overrides?: {
  readonly sendVerifyOutcome?: MailerOutcome;
  readonly upsertContactOutcome?: MailerOutcome;
  readonly sendPlateOutcome?: MailerOutcome;
}) {
  const verifyCalls: { to: string; verifyUrl: string; plateCode: string; idempotencyKey: string }[] = [];
  const contactCalls: ConfirmedContactRecord[] = [];
  const plateCalls: { to: string; plateCode: string; idempotencyKey: string }[] = [];

  const port: WaitlistMailerPort = {
    async sendVerify(input) {
      verifyCalls.push({
        to: input.to,
        verifyUrl: input.verifyUrl,
        plateCode: input.plate.code,
        idempotencyKey: input.idempotencyKey,
      });
      return overrides?.sendVerifyOutcome ?? { ok: true, id: "email_verify_1" };
    },
    async upsertContact(record) {
      contactCalls.push(record);
      return overrides?.upsertContactOutcome ?? { ok: true, id: "contact_1" };
    },
    async sendPlate(input) {
      plateCalls.push({
        to: input.to,
        plateCode: input.plate.code,
        idempotencyKey: input.idempotencyKey,
      });
      return overrides?.sendPlateOutcome ?? { ok: true, id: "email_plate_1" };
    },
  };

  return { port, verifyCalls, contactCalls, plateCalls };
}

async function withMockedFetch<T>(
  handler: (url: string, init?: RequestInit) => Promise<Response>,
  run: () => Promise<T>,
): Promise<T> {
  const originalFetch = globalThis.fetch;
  globalThis.fetch = (async (input: string | URL | Request, init?: RequestInit) => {
    const url = typeof input === "string" ? input : input instanceof URL ? input.toString() : input.url;
    return handler(url, init);
  }) as typeof fetch;
  try {
    return await run();
  } finally {
    globalThis.fetch = originalFetch;
  }
}

async function withTempEnv<T>(
  overrides: Readonly<Record<string, string | undefined>>,
  run: () => Promise<T>,
): Promise<T> {
  const previous = new Map<string, string | undefined>();
  for (const [key, value] of Object.entries(overrides)) {
    previous.set(key, process.env[key]);
    if (value === undefined) {
      delete process.env[key];
    } else {
      process.env[key] = value;
    }
  }
  try {
    return await run();
  } finally {
    for (const [key, value] of previous) {
      if (value === undefined) {
        delete process.env[key];
      } else {
        process.env[key] = value;
      }
    }
  }
}

test("invalid emails, CRLF headers, and unknown plate options reject with 0 Resend calls [control:wl-input-boundary]", () => {
  const invalidPayloads: unknown[] = [
    null,
    "alex@example.com",
    [],
    {},
    { email: "" },
    { email: "not-an-email" },
    { email: "alex@localhost" },
    { email: "alex@example.123" },
    { email: "alex@example.com\r\nBcc: evil@example.com" },
    { email: "alex\n@example.com" },
    { email: `${"a".repeat(250)}@example.com` },
    { email: ".leading@example.com" },
    { email: "double..dot@example.com" },
    { email: "alex@example.com", choices: { mac: "windows", device: "iphone", route: "wifi", workflow: "agents" } },
    { email: "alex@example.com", choices: "bad" },
    { email: "alex@example.com", source: "unknown-source" },
  ];

  for (const payload of invalidPayloads) {
    const parsed = parseEntry(payload, NOW);
    assert.equal(parsed.ok, false, JSON.stringify(payload));
  }

  const good = parseEntry(
    {
      email: "  Alex.Test+Vetro@Example.CO.UK  ",
      choices: { mac: "macbook", device: "ipad", route: "cloudflare", workflow: "workspace" },
      source: "blueprint",
      startedAt: NOW - 5_000,
    },
    NOW,
  );
  assert.equal(good.ok, true);
  assert.equal(good.kind, "submission");
  assert.equal(good.submission.email, "alex.test+vetro@example.co.uk");
  assert.equal(good.submission.source, "blueprint");
  assert.equal(good.submission.choices.route, "cloudflare");
});

test("tampered, malformed, wrong-secret, and expired HMAC tokens fail closed with 0 Resend writes [control:wl-token-verify]", async () => {
  const issued = issueToken(
    { email: "alex@example.com", choices: defaultPlateChoices, source: "blueprint" },
    SECRET,
    NOW,
  );
  assert.equal(issued.ok, true);
  const [payloadPart, sigPart] = issued.signed.token.split(".");
  assert.ok(payloadPart && sigPart);

  const flippedSig = `${payloadPart}.${sigPart[0] === "A" ? "B" : "A"}${sigPart.slice(1)}`;
  const fakePayload = Buffer.from(
    JSON.stringify({ v: 1, email: "attacker@example.com", choices: defaultPlateChoices, source: "hero", iat: NOW, exp: NOW + 1000 }),
    "utf8",
  ).toString("base64url");

  assert.deepEqual(verifyClaim("", SECRET, NOW), { ok: false, reason: "malformed" });
  assert.deepEqual(verifyClaim("not.a.valid.token", SECRET, NOW), { ok: false, reason: "malformed" });
  assert.deepEqual(verifyClaim(flippedSig, SECRET, NOW), { ok: false, reason: "invalid_signature" });
  assert.deepEqual(verifyClaim(`${fakePayload}.${sigPart}`, SECRET, NOW), { ok: false, reason: "invalid_signature" });
  assert.deepEqual(verifyClaim(issued.signed.token, OTHER_SECRET, NOW), { ok: false, reason: "invalid_signature" });
  assert.deepEqual(verifyClaim(issued.signed.token, SECRET, NOW + WAITLIST_TOKEN_TTL_MS), { ok: false, reason: "expired" });
  assert.deepEqual(verifyClaim(issued.signed.token, "too-short", NOW), { ok: false, reason: "misconfigured_secret" });

  const mailer = createFakeMailer();
  const failed = await finishVerify({
    token: flippedSig,
    release,
    tokenSecret: SECRET,
    port: mailer.port,
    nowMs: NOW + 10_000,
  });
  assert.equal(failed.ok, false);
  assert.equal(failed.error.status, 400);
  assert.equal(mailer.contactCalls.length, 0);
  assert.equal(mailer.plateCalls.length, 0);
});

test("double opt-in and repeat POST verify stay idempotent, preserve global unsubscribe and confirmed_at [control:wl-confirm-idempotent]", async () => {
  const existingEmail = "optedout@example.com";
  const initialConfirmedAt = new Date(NOW + 60_000).toISOString();
  const contacts = new Map<
    string,
    { id: string; email: string; unsubscribed: boolean; properties: Record<string, { type: "string"; value: string }> }
  >([
    [
      existingEmail,
      {
        id: "contact_existing",
        email: existingEmail,
        unsubscribed: true,
        properties: {},
      },
    ],
  ]);
  const sentByIdempotency = new Map<string, string>();
  let physicalPlateDispatches = 0;
  const patchPayloads: Record<string, unknown>[] = [];
  const topicPayloads: unknown[] = [];
  const segmentAdds: string[] = [];

  await withMockedFetch(
    async (url, init) => {
      const method = (init?.method ?? "GET").toUpperCase();
      const pathname = new URL(url).pathname;
      const body = typeof init?.body === "string" && init.body.length > 0 ? JSON.parse(init.body) : undefined;
      const headers = new Headers(init?.headers);

      if (pathname === "/emails" && method === "POST") {
        const key = headers.get("idempotency-key") ?? "";
        assert.ok(key.length > 0, "Resend email calls must pass Idempotency-Key");
        const existingId = sentByIdempotency.get(key);
        if (existingId) {
          return new Response(JSON.stringify({ id: existingId }), { status: 200 });
        }
        const id = `email_${sentByIdempotency.size + 1}`;
        sentByIdempotency.set(key, id);
        if (key.startsWith("waitlist-plate-")) {
          physicalPlateDispatches += 1;
        }
        return new Response(JSON.stringify({ id }), { status: 200 });
      }

      if (pathname.startsWith("/contacts/") && pathname.endsWith("/topics") && method === "PATCH") {
        topicPayloads.push(body);
        return new Response(JSON.stringify({ id: "contact_existing" }), { status: 200 });
      }

      if (pathname.startsWith("/contacts/") && pathname.includes("/segments/") && method === "POST") {
        segmentAdds.push(pathname);
        return new Response(JSON.stringify({ id: "seg_link_1" }), { status: 200 });
      }

      if (pathname.startsWith("/contacts/") && method === "GET") {
        const email = decodeURIComponent(pathname.slice("/contacts/".length));
        const record = contacts.get(email);
        if (!record) {
          return new Response(JSON.stringify({ name: "not_found", message: "Contact not found", statusCode: 404 }), {
            status: 404,
          });
        }
        return new Response(JSON.stringify({ object: "contact", ...record }), { status: 200 });
      }

      if (pathname.startsWith("/contacts/") && method === "PATCH") {
        const email = decodeURIComponent(pathname.slice("/contacts/".length));
        const record = contacts.get(email);
        assert.ok(record);
        patchPayloads.push(body as Record<string, unknown>);
        assert.equal("unsubscribed" in (body as Record<string, unknown>), false, "must never overwrite global unsubscribe");
        const incomingProps = (body as { properties?: Record<string, string> }).properties ?? {};
        for (const [k, v] of Object.entries(incomingProps)) {
          record.properties[k] = { type: "string", value: v };
        }
        return new Response(JSON.stringify({ object: "contact", id: record.id }), { status: 200 });
      }

      return new Response(JSON.stringify({ message: `Unhandled ${method} ${pathname}`, statusCode: 500 }), {
        status: 500,
      });
    },
    async () => {
      const port = createResendMailerPort(BASE_CONFIG, 2_000);
      const submission = {
        email: existingEmail,
        choices: { mac: "mac-mini", device: "both", route: "tailscale", workflow: "agents" } satisfies PlateChoices,
        source: "blueprint" as const,
      };

      const reqResult = await requestVerify({
        submission,
        release,
        config: BASE_CONFIG,
        port,
        nowMs: NOW,
      });
      assert.equal(reqResult.ok, true);
      assert.equal(patchPayloads.length, 0);
      assert.equal(physicalPlateDispatches, 0);

      const issued = issueToken(submission, SECRET, NOW);
      assert.equal(issued.ok, true);

      const first = await finishVerify({
        token: issued.signed.token,
        release,
        tokenSecret: SECRET,
        port,
        nowMs: NOW + 60_000,
      });
      assert.equal(first.ok, true);
      assert.equal(first.receipt.plate.code, "VB-M1-DU-TS-A1");
      assert.equal(contacts.get(existingEmail)?.unsubscribed, true);
      assert.equal(contacts.get(existingEmail)?.properties.confirmed_at?.value, initialConfirmedAt);
      assert.equal(physicalPlateDispatches, 1);
      assert.equal(segmentAdds.length, 1);
      assert.deepEqual(topicPayloads[0], [{ id: BASE_CONFIG.topicId, subscription: "opt_in" }]);

      const second = await finishVerify({
        token: issued.signed.token,
        release,
        tokenSecret: SECRET,
        port,
        nowMs: NOW + 180_000,
      });
      assert.equal(second.ok, true);
      assert.equal(physicalPlateDispatches, 1, "idempotent transport dispatches exactly 1 welcome email");
      assert.equal(contacts.get(existingEmail)?.unsubscribed, true, "global unsubscribe remains preserved");
      assert.equal(
        contacts.get(existingEmail)?.properties.confirmed_at?.value,
        initialConfirmedAt,
        "repeat confirmation preserves original confirmed_at",
      );
    },
  );

  // Duplicate-contact race (GET 404 -> POST 409 -> GET 503) must fail closed without PATCHing confirmed_at.
  let raceGetCalls = 0;
  let racePatchCalls = 0;
  await withMockedFetch(
    async (url, init) => {
      const method = (init?.method ?? "GET").toUpperCase();
      const pathname = new URL(url).pathname;
      if (pathname.startsWith("/contacts/") && method === "GET") {
        raceGetCalls += 1;
        if (raceGetCalls === 1) {
          return new Response(JSON.stringify({ name: "not_found", message: "Contact not found", statusCode: 404 }), {
            status: 404,
          });
        }
        return new Response(JSON.stringify({ name: "internal_server_error", message: "Unavailable", statusCode: 503 }), {
          status: 503,
        });
      }
      if (pathname === "/contacts" && method === "POST") {
        return new Response(JSON.stringify({ name: "conflict", message: "Contact already exists", statusCode: 409 }), {
          status: 409,
        });
      }
      if (pathname.startsWith("/contacts/") && method === "PATCH") {
        racePatchCalls += 1;
        return new Response(JSON.stringify({ id: "contact_race" }), { status: 200 });
      }
      return new Response(JSON.stringify({ statusCode: 500, message: "unexpected" }), { status: 500 });
    },
    async () => {
      const port = createResendMailerPort(BASE_CONFIG, 2_000);
      const raceOutcome = await port.upsertContact({
        email: "race@example.com",
        choices: defaultPlateChoices,
        plateCode: plateCode(defaultPlateChoices),
        source: "hero",
        confirmedAtIso: new Date(NOW).toISOString(),
      });
      assert.deepEqual(raceOutcome, { ok: false, reason: "upstream_error" });
      assert.equal(raceGetCalls, 2);
      assert.equal(racePatchCalls, 0, "failed refetch after 409 must not PATCH and overwrite confirmed_at");
    },
  );

  // Duplicate-contact race with malformed null refetch body (GET 404 -> POST 409 -> GET 200 null) must fail closed.
  let nullRaceGets = 0;
  let nullRacePatches = 0;
  let nullRaceEmails = 0;
  await withMockedFetch(
    async (url, init) => {
      const method = (init?.method ?? "GET").toUpperCase();
      const pathname = new URL(url).pathname;
      if (pathname.startsWith("/contacts/") && method === "GET") {
        nullRaceGets += 1;
        if (nullRaceGets === 1) {
          return new Response(JSON.stringify({ name: "not_found", message: "Contact not found", statusCode: 404 }), {
            status: 404,
          });
        }
        return new Response("null", { status: 200, headers: { "content-type": "application/json" } });
      }
      if (pathname === "/contacts" && method === "POST") {
        return new Response(JSON.stringify({ name: "conflict", message: "Contact already exists", statusCode: 409 }), {
          status: 409,
        });
      }
      if (pathname.startsWith("/contacts/") && method === "PATCH") {
        nullRacePatches += 1;
        return new Response(JSON.stringify({ id: "contact_race_null" }), { status: 200 });
      }
      if (pathname === "/emails" && method === "POST") {
        nullRaceEmails += 1;
        return new Response(JSON.stringify({ id: "email_should_not_send" }), { status: 200 });
      }
      return new Response(JSON.stringify({ statusCode: 500, message: "unexpected" }), { status: 500 });
    },
    async () => {
      const issuedRace = issueToken(
        { email: "racenull@example.com", choices: defaultPlateChoices, source: "hero" },
        SECRET,
        NOW,
      );
      assert.equal(issuedRace.ok, true);
      const port = createResendMailerPort(BASE_CONFIG, 2_000);
      const result = await finishVerify({
        token: issuedRace.signed.token,
        release,
        tokenSecret: SECRET,
        port,
        nowMs: NOW + 1_000,
      });
      assert.equal(result.ok, false);
      assert.equal(result.error.status, 503);
      assert.equal(nullRaceGets, 2);
      assert.equal(nullRacePatches, 0);
      assert.equal(nullRaceEmails, 0, "null refetch body must fail closed without sending welcome email");
    },
  );
});

test("missing Resend secrets, invalid origin, or unpaired Turnstile fail closed with 503 and 0 leaked values [control:wl-fail-closed]", async () => {
  assert.deepEqual(readWaitlistEnv({}), { ok: false, reason: "misconfigured" });
  assert.deepEqual(
    readWaitlistEnv({
      RESEND_API_KEY: "re_secret_123",
      RESEND_FROM_EMAIL: "Vetro <hello@mail.vetro.comonad.co.uk>",
      WAITLIST_TOKEN_SECRET: "short",
    }),
    { ok: false, reason: "misconfigured" },
  );

  for (const badOrigin of [
    "javascript:alert(1)",
    "http://vetro.comonad.co.uk",
    "https://user:pass@vetro.comonad.co.uk",
    "https://vetro.comonad.co.uk/subpath",
    "https://vetro.comonad.co.uk/?x=1",
    "not-a-url",
  ]) {
    assert.equal(parseSiteOrigin(badOrigin), null, badOrigin);
    assert.deepEqual(
      readWaitlistEnv({
        RESEND_API_KEY: "re_secret_123",
        RESEND_FROM_EMAIL: "Vetro <hello@mail.vetro.comonad.co.uk>",
        WAITLIST_TOKEN_SECRET: SECRET,
        NEXT_PUBLIC_SITE_URL: badOrigin,
      }),
      { ok: false, reason: "misconfigured" },
      badOrigin,
    );
  }
  assert.equal(parseSiteOrigin("https://vetro.comonad.co.uk/"), "https://vetro.comonad.co.uk");

  assert.deepEqual(
    readWaitlistEnv({
      RESEND_API_KEY: "re_secret_123",
      RESEND_FROM_EMAIL: "Vetro <hello@mail.vetro.comonad.co.uk>",
      WAITLIST_TOKEN_SECRET: SECRET,
      TURNSTILE_SECRET_KEY: "ts_secret_without_site_key",
    }),
    { ok: false, reason: "misconfigured" },
  );

  const validEnv = readWaitlistEnv({
    RESEND_API_KEY: "re_secret_123",
    RESEND_FROM_EMAIL: "Vetro <hello@mail.vetro.comonad.co.uk>",
    WAITLIST_TOKEN_SECRET: SECRET,
    RESEND_WAITLIST_SEGMENT_ID: "seg_123",
    RESEND_WAITLIST_TOPIC_ID: "top_456",
    TURNSTILE_SECRET_KEY: "ts_secret_123",
    NEXT_PUBLIC_TURNSTILE_SITE_KEY: "0x4AAAA_site_key",
  });
  assert.equal(validEnv.ok, true);
  assert.equal(validEnv.config.segmentId, "seg_123");
  assert.equal(validEnv.config.topicId, "top_456");
  assert.equal(validEnv.config.turnstileSiteKey, "0x4AAAA_site_key");

  const mailer = createFakeMailer();
  const reqFail = await requestVerify({
    submission: { email: "alex@example.com", choices: defaultPlateChoices, source: "hero" },
    release,
    config: { tokenSecret: "too-short", siteUrl: "https://vetro.comonad.co.uk" },
    port: mailer.port,
    nowMs: NOW,
  });
  assert.equal(reqFail.ok, false);
  assert.equal(reqFail.error.status, 503);
  assert.doesNotMatch(reqFail.error.message, /RESEND_API_KEY|WAITLIST_TOKEN_SECRET|too-short/);
  assert.equal(mailer.verifyCalls.length, 0);

  const plate = buildPlate(defaultPlateChoices, release);
  assert.throws(() => renderVerificationEmail({ verifyUrl: "javascript:alert(1)", plate }));
  assert.throws(() => renderWelcomePlateEmail({ plate, downloadUrl: "http://evil.example/file.dmg" }));
});

test("honeypot, hashed rate-limit pruning, Turnstile body timeout, and shared AbortSignal deadlines return typed outcomes [control:wl-abuse-and-timeout]", async () => {
  const honeypot = parseEntry({ email: "bot@example.com", company: "Spam Inc", startedAt: NOW - 5_000 }, NOW);
  assert.deepEqual(honeypot, { ok: true, kind: "decoy" });

  const tooFast = parseEntry({ email: "bot@example.com", startedAt: NOW - 150 }, NOW);
  assert.deepEqual(tooFast, { ok: true, kind: "decoy" });

  const limiter = createSlidingWindowLimiter({ maxRequests: 2, windowMs: 60_000, maxKeys: 4 });
  assert.equal(limiter.check("alice@example.com", NOW).allowed, true);
  assert.equal(limiter.check("alice@example.com", NOW + 1_000).allowed, true);
  const blocked = limiter.check("alice@example.com", NOW + 2_000);
  assert.equal(blocked.allowed, false);
  assert.ok(blocked.retryAfterSeconds >= 58);
  assert.equal(limiter.size(), 1);
  assert.equal(limiter.prune(NOW + 65_000), 1);
  assert.equal(limiter.size(), 0);
  assert.equal(limiter.check("alice@example.com", NOW + 65_000).allowed, true);

  const turnstileEmpty = await verifyTurnstileToken({ secretKey: "ts_secret", token: "", ip: "1.2.3.4" });
  assert.equal(turnstileEmpty, false);

  const slowBodyPassed = await verifyTurnstileToken({
    secretKey: "ts_secret",
    token: "valid-token",
    ip: "1.2.3.4",
    timeoutMs: 15,
    fetchImpl: async () =>
      ({
        ok: true,
        async json() {
          await new Promise((resolve) => setTimeout(resolve, 75));
          return { success: true };
        },
      }) as Response,
  });
  assert.equal(slowBodyPassed, false, "slow Turnstile JSON body must fail within timeout");

  let observedSignal: AbortSignal | undefined;
  await withMockedFetch(
    async (_url, init) => {
      observedSignal = init?.signal ?? undefined;
      return await new Promise<Response>((_resolve, reject) => {
        init?.signal?.addEventListener("abort", () => {
          const err = new Error("Aborted");
          err.name = "AbortError";
          reject(err);
        });
      });
    },
    async () => {
      const port = createResendMailerPort(BASE_CONFIG, 25);
      const outcome = await port.sendVerify({
        to: "alex@example.com",
        verifyUrl: "https://vetro.comonad.co.uk/waitlist/confirm?token=abc",
        plate: buildPlate(defaultPlateChoices, release),
        idempotencyKey: "waitlist-verify-timeout",
      });
      assert.deepEqual(outcome, { ok: false, reason: "timeout" });
      assert.ok(observedSignal, "Resend transport must receive an AbortSignal");
      assert.equal(observedSignal.aborted, true, "AbortSignal must be aborted when deadline expires");
    },
  );

  // Verify shared confirmation deadline spans both upsertContact and sendPlate.
  const issued = issueToken(
    { email: "deadline@example.com", choices: defaultPlateChoices, source: "hero" },
    SECRET,
    NOW,
  );
  assert.equal(issued.ok, true);
  let secondStepAborted = false;
  await withMockedFetch(
    async (url, init) => {
      const pathname = new URL(url).pathname;
      if (pathname.startsWith("/contacts/")) {
        await new Promise((resolve) => setTimeout(resolve, 35));
        return new Response(JSON.stringify({ name: "not_found", message: "Contact not found", statusCode: 404 }), {
          status: 404,
        });
      }
      if (pathname === "/contacts") {
        return new Response(JSON.stringify({ id: "contact_new" }), { status: 200 });
      }
      return await new Promise<Response>((_resolve, reject) => {
        if (init?.signal?.aborted) {
          secondStepAborted = true;
          const err = new Error("Aborted");
          err.name = "AbortError";
          reject(err);
          return;
        }
        init?.signal?.addEventListener("abort", () => {
          secondStepAborted = true;
          const err = new Error("Aborted");
          err.name = "AbortError";
          reject(err);
        });
      });
    },
    async () => {
      const port = createResendMailerPort(BASE_CONFIG, 500);
      const started = Date.now();
      const result = await finishVerify({
        token: issued.signed.token,
        release,
        tokenSecret: SECRET,
        port,
        nowMs: NOW + 1_000,
        timeoutMs: 60,
      });
      const elapsed = Date.now() - started;
      assert.equal(result.ok, false);
      assert.equal(result.error.status, 503);
      assert.equal(secondStepAborted, true);
      assert.ok(elapsed < 250, `shared confirmation deadline should fire quickly, got ${elapsed}ms`);
    },
  );
});

test("fresh Resend accounts auto-provision missing contact properties or fail cleanly [control:wl-contact-properties]", async () => {
  const provisioned = new Set<string>();
  let createAttempts = 0;

  await withMockedFetch(
    async (url, init) => {
      const method = (init?.method ?? "GET").toUpperCase();
      const pathname = new URL(url).pathname;
      const body = typeof init?.body === "string" && init.body.length > 0 ? JSON.parse(init.body) : undefined;

      if (pathname.startsWith("/contacts/") && method === "GET") {
        return new Response(JSON.stringify({ name: "not_found", message: "Contact not found", statusCode: 404 }), {
          status: 404,
        });
      }
      if (pathname === "/contact-properties" && method === "POST") {
        const key = (body as { key?: string }).key ?? "";
        provisioned.add(key);
        return new Response(JSON.stringify({ id: `prop_${key}`, object: "contact_property" }), { status: 201 });
      }
      if (pathname === "/contacts" && method === "POST") {
        createAttempts += 1;
        const missing = WAITLIST_CONTACT_PROPERTIES.filter((prop) => !provisioned.has(prop.key));
        if (missing.length > 0) {
          return new Response(
            JSON.stringify({
              name: "validation_error",
              message: `Contact property '${missing[0]?.key}' does not exist.`,
              statusCode: 422,
            }),
            { status: 422 },
          );
        }
        return new Response(JSON.stringify({ id: "contact_fresh_1", object: "contact" }), { status: 201 });
      }
      return new Response(JSON.stringify({ statusCode: 500, message: "unexpected" }), { status: 500 });
    },
    async () => {
      const port = createResendMailerPort(BASE_CONFIG, 2_000);
      const okOutcome = await port.upsertContact({
        email: "fresh@example.com",
        choices: defaultPlateChoices,
        plateCode: plateCode(defaultPlateChoices),
        source: "hero",
        confirmedAtIso: new Date(NOW).toISOString(),
      });
      assert.equal(okOutcome.ok, true);
      assert.equal(createAttempts, 2);
      assert.equal(provisioned.size, WAITLIST_CONTACT_PROPERTIES.length);
      for (const prop of WAITLIST_CONTACT_PROPERTIES) {
        assert.equal(provisioned.has(prop.key), true, prop.key);
      }
    },
  );

  // Restricted key unable to create properties fails closed with upstream_error.
  await withMockedFetch(
    async (url, init) => {
      const method = (init?.method ?? "GET").toUpperCase();
      const pathname = new URL(url).pathname;
      if (pathname.startsWith("/contacts/") && method === "GET") {
        return new Response(JSON.stringify({ name: "not_found", message: "Contact not found", statusCode: 404 }), {
          status: 404,
        });
      }
      if (pathname === "/contacts" && method === "POST") {
        return new Response(
          JSON.stringify({ name: "validation_error", message: "Contact property 'mac_setup' does not exist.", statusCode: 422 }),
          { status: 422 },
        );
      }
      if (pathname === "/contact-properties" && method === "POST") {
        return new Response(JSON.stringify({ name: "restricted_api_key", message: "Forbidden", statusCode: 403 }), {
          status: 403,
        });
      }
      return new Response(JSON.stringify({ statusCode: 500, message: "unexpected" }), { status: 500 });
    },
    async () => {
      const port = createResendMailerPort(BASE_CONFIG, 2_000);
      const failOutcome = await port.upsertContact({
        email: "restricted@example.com",
        choices: defaultPlateChoices,
        plateCode: plateCode(defaultPlateChoices),
        source: "hero",
        confirmedAtIso: new Date(NOW).toISOString(),
      });
      assert.deepEqual(failOutcome, { ok: false, reason: "upstream_error" });
    },
  );
});

test("route handlers enforce HTTP statuses, no-store headers, Turnstile gating, and 0 writes on GET confirm [control:wl-route-handlers]", async () => {
  await withTempEnv(
    {
      RESEND_API_KEY: undefined,
      RESEND_FROM_EMAIL: undefined,
      WAITLIST_TOKEN_SECRET: undefined,
      TURNSTILE_SECRET_KEY: undefined,
      NEXT_PUBLIC_TURNSTILE_SITE_KEY: undefined,
    },
    async () => {
      const badJson = await waitlistPost(
        new Request("https://vetro.comonad.co.uk/api/waitlist", {
          method: "POST",
          headers: { "x-forwarded-for": "198.51.100.1" },
          body: "{not-json",
        }),
      );
      assert.equal(badJson.status, 400);
      assert.equal(badJson.headers.get("cache-control"), "no-store");

      const tooBig = await waitlistPost(
        new Request("https://vetro.comonad.co.uk/api/waitlist", {
          method: "POST",
          headers: { "x-forwarded-for": "198.51.100.2" },
          body: "x".repeat(9_000),
        }),
      );
      assert.equal(tooBig.status, 413);

      const decoy = await waitlistPost(
        new Request("https://vetro.comonad.co.uk/api/waitlist", {
          method: "POST",
          headers: { "x-forwarded-for": "198.51.100.3", "content-type": "application/json" },
          body: JSON.stringify({ email: "bot@example.com", company: "Bots LLC" }),
        }),
      );
      assert.equal(decoy.status, 202);
      assert.equal(decoy.headers.get("cache-control"), "no-store");

      const failClosed = await waitlistPost(
        new Request("https://vetro.comonad.co.uk/api/waitlist", {
          method: "POST",
          headers: { "x-forwarded-for": "198.51.100.4", "content-type": "application/json" },
          body: JSON.stringify({ email: "human@example.com", startedAt: Date.now() - 5_000 }),
        }),
      );
      assert.equal(failClosed.status, 503);

      const confirmMissingToken = await confirmPost(
        new Request("https://vetro.comonad.co.uk/api/waitlist/confirm", {
          method: "POST",
          headers: { "x-forwarded-for": "198.51.100.5", "content-type": "application/json" },
          body: JSON.stringify({}),
        }),
      );
      assert.equal(confirmMissingToken.status, 400);
      assert.equal(confirmMissingToken.headers.get("cache-control"), "no-store");

      const confirmNoEnv = await confirmPost(
        new Request("https://vetro.comonad.co.uk/api/waitlist/confirm", {
          method: "POST",
          headers: { "x-forwarded-for": "198.51.100.6", "content-type": "application/json" },
          body: JSON.stringify({ token: "some.token" }),
        }),
      );
      assert.equal(confirmNoEnv.status, 503);
    },
  );

  // Turnstile enabled: missing token returns 400 with 0 Resend calls; GET confirm performs 0 Resend writes.
  let resendOrTurnstileCalls = 0;
  const sampleFeedXml = `<?xml version="1.0" encoding="utf-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <item>
      <title>Vetro for Mac ${release.version}</title>
      <pubDate>Thu, 25 Dec 2026 12:00:00 +0000</pubDate>
      <sparkle:version>100</sparkle:version>
      <sparkle:shortVersionString>${release.version}</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>${release.minimumMacOS}.0</sparkle:minimumSystemVersion>
      <enclosure url="https://github.com/comonadhq/vetro/releases/download/v${release.version}/VetroHost-${release.version}.dmg" type="application/octet-stream" />
    </item>
  </channel>
</rss>`;
  await withTempEnv(
    {
      RESEND_API_KEY: BASE_CONFIG.resendApiKey,
      RESEND_FROM_EMAIL: BASE_CONFIG.fromEmail,
      WAITLIST_TOKEN_SECRET: SECRET,
      TURNSTILE_SECRET_KEY: "ts_secret_live",
      NEXT_PUBLIC_TURNSTILE_SITE_KEY: "0x4AAAA_live",
    },
    async () => {
      await withMockedFetch(
        async (url) => {
          if (url.includes("appcast.xml")) {
            return new Response(sampleFeedXml, { status: 200, headers: { "content-type": "application/xml" } });
          }
          resendOrTurnstileCalls += 1;
          return new Response(JSON.stringify({ success: false }), { status: 200 });
        },
        async () => {
          const missingTs = await waitlistPost(
            new Request("https://vetro.comonad.co.uk/api/waitlist", {
              method: "POST",
              headers: { "x-forwarded-for": "198.51.100.7", "content-type": "application/json" },
              body: JSON.stringify({ email: "visitor@example.com", startedAt: Date.now() - 5_000 }),
            }),
          );
          assert.equal(missingTs.status, 400);
          assert.equal(resendOrTurnstileCalls, 0);

          const issued = issueToken(
            { email: "getonly@example.com", choices: defaultPlateChoices, source: "hero" },
            SECRET,
            Date.now(),
          );
          assert.equal(issued.ok, true);
          const element = await WaitlistConfirmPage({ searchParams: Promise.resolve({ token: issued.signed.token }) });
          const html = renderToStaticMarkup(element);
          assert.match(html, /Confirm email/);
          assert.equal(resendOrTurnstileCalls, 0, "GET /waitlist/confirm must perform 0 Resend writes");
        },
      );
    },
  );
});

test("all 81 setup plates include install, pairing, route, workflow, final check, and safe escaping [control:wl-blueprint-all-81]", () => {
  const seenCodes = new Set<string>();
  for (const mac of macHardwareOptions) {
    for (const device of clientDeviceOptions) {
      for (const route of networkRouteOptions) {
        for (const workflow of workflowFocusOptions) {
          const choices: PlateChoices = { mac, device, route, workflow };
          const plate = buildPlate(choices, release);
          assert.equal(plate.code, plateCode(choices));
          seenCodes.add(plate.code);
          assert.doesNotMatch(plate.plainText, /self-build|TestFlight|Coming in 1\.0|Wake-on-LAN/i);
          assert.ok(plate.plainText.includes(release.version));
          assert.equal(plate.steps[0]?.number, 1);
          plate.steps.forEach((step, idx) => {
            assert.equal(step.number, idx + 1, `${plate.code} contiguous step numbers`);
          });
          assert.ok(
            plate.steps.some((step) => /Install Vetro for Mac/i.test(step.title) && Boolean(step.command)),
            `${plate.code} must include install step`,
          );
          assert.ok(
            plate.steps.some((step) => /Pair/i.test(step.title) && /QR code/i.test(step.detail) && /Noise_IKpsk2/.test(step.detail)),
            `${plate.code} must include explicit pairing step`,
          );
          if (mac === "mac-mini") {
            assert.ok(
              plate.steps.some((step) => /Vetro Display/i.test(step.title)),
              `${plate.code} must include headless Vetro Display step`,
            );
          }
          if (route === "tailscale") {
            assert.ok(plate.steps.some((step) => /Tailscale/i.test(step.title)));
          } else if (route === "cloudflare") {
            assert.ok(plate.steps.some((step) => /Cloudflare/i.test(step.title)));
          } else {
            assert.ok(plate.steps.some((step) => /Wi-Fi/i.test(step.title)));
          }
          assert.ok(plate.finalCheck.length > 20);
        }
      }
    }
  }
  assert.equal(seenCodes.size, 81);

  const plate = buildPlate(defaultPlateChoices, release);
  const verifyEmail = renderVerificationEmail({
    verifyUrl: 'https://vetro.comonad.co.uk/waitlist/confirm?token="><script>alert(1)</script>',
    plate,
  });
  assert.doesNotMatch(verifyEmail.html, /<script>/);
  assert.match(verifyEmail.html, /%3Cscript%3E/);

  const welcomeEmail = renderWelcomePlateEmail({
    plate: { ...plate, title: 'Plate <script>alert("x")</script>' },
  });
  assert.doesNotMatch(welcomeEmail.html, /<script>/);
  assert.match(welcomeEmail.html, /&lt;script&gt;/);
  assert.match(welcomeEmail.html, new RegExp(plate.code));
  assert.doesNotMatch(welcomeEmail.html, /self-build|TestFlight/i);
  for (const email of [verifyEmail, welcomeEmail]) {
    assert.match(email.html, /company number 15713725/);
    assert.match(email.text, /company number 15713725/);
  }
});

test("FieldError alerts render visibly, Turnstile mounts when configured, and SSR controls keep contrast [control:wl-ui-errors-and-turnstile]", () => {
  const errMarkup = renderToStaticMarkup(
    React.createElement(
      Field,
      { invalid: true },
      React.createElement(FieldError, { match: true, role: "alert" }, "Upstream failure"),
    ),
  );
  assert.match(errMarkup, /role="alert"/);
  assert.match(errMarkup, /Upstream failure/);

  const formSource = readFileSync("src/components/ui/waitlist-form.tsx", "utf8");
  assert.doesNotMatch(formSource, /match="customError"/);
  assert.match(formSource, /<FieldError[\s\S]*?\bmatch\b[\s\S]*?role="alert"/);
  assert.match(formSource, /status\.scope === "turnstile"/, "Turnstile token refresh must clear only turnstile errors");

  const withoutTs = renderToStaticMarkup(
    React.createElement(WaitlistForm, { source: "hero", turnstileSiteKey: null }),
  );
  assert.doesNotMatch(withoutTs, /data-slot="turnstile-widget"/);

  const withTs = renderToStaticMarkup(
    React.createElement(WaitlistForm, { source: "hero", turnstileSiteKey: "0x4AAAAtest" }),
  );
  assert.match(withTs, /data-slot="turnstile-widget"/);

  const privacySource = readFileSync("src/lib/privacy-policy.ts", "utf8");
  assert.match(privacySource, /Cloudflare Turnstile/);

  const segmented = renderToStaticMarkup(
    React.createElement(
      SegmentedControl,
      { value: "mac-mini" },
      React.createElement(SegmentedControlIndicator),
      React.createElement(SegmentedControlItem, { value: "mac-mini" }, "Mac mini"),
      React.createElement(SegmentedControlItem, { value: "macbook" }, "MacBook"),
    ),
  );
  assert.match(segmented, /data-checked=""/);

  const css = readFileSync("src/app/globals.css", "utf8");
  assert.match(css, /segmented-control-indicator"\]\[data-visible\]\)\)\s*\[data-slot="segmented-control-item"\]\[data-checked\]/);
  assert.match(css, /tabs-indicator"\]\[data-visible\]\)\)\s*\[data-slot="tabs-tab"\]\[data-selected\]/);
});

test("print isolates the setup plate and canvas motion exposes pause while honoring OS preference changes [control:wl-print-and-motion]", () => {
  // Motion preference state machine: monotonic OS transition epoch invalidates prior manual overrides.
  assert.equal(resolveCanvasPlayback(false, 0, null), true);
  assert.equal(resolveCanvasPlayback(true, 0, null), false);

  const pausedManually = { epochSnapshot: 0, playing: false };
  assert.equal(resolveCanvasPlayback(false, 0, pausedManually), false);
  assert.equal(resolveCanvasPlayback(true, 1, pausedManually), false);

  // Critical regression: reduced(epoch 0) manual play -> ordinary(epoch 1) -> reduced(epoch 2) must stop ([true, true, false]).
  const playedUnderReduced = { epochSnapshot: 0, playing: true };
  assert.deepEqual(
    [
      resolveCanvasPlayback(true, 0, playedUnderReduced),
      resolveCanvasPlayback(false, 1, playedUnderReduced),
      resolveCanvasPlayback(true, 2, playedUnderReduced),
    ],
    [true, true, false],
  );

  const playedUnderOrdinary = { epochSnapshot: 0, playing: true };
  assert.equal(resolveCanvasPlayback(true, 1, playedUnderOrdinary), false, "switching OS to reduced motion stops prior manual playback");

  // Single-canvas coordinator guarantees at most 1 active canvas and honors interactive priority.
  const coord = createCanvasCoordinator();
  coord.reportVisibility("pointer-trackpad", 0.4);
  coord.reportVisibility("routes-failover", 0.7);
  assert.equal(coord.activeId(), "routes-failover");
  coord.reportVisibility("pointer-trackpad", 0.4, { interactive: true });
  assert.equal(coord.activeId(), "pointer-trackpad");
  coord.reportVisibility("pointer-trackpad", 0.4, { interactive: false });
  assert.equal(coord.activeId(), "routes-failover");
  coord.reportVisibility("routes-failover", 0);
  assert.equal(coord.activeId(), "pointer-trackpad");
  coord.remove("pointer-trackpad");
  assert.equal(coord.activeId(), null);

  // Pause/Play controls render unconditionally (never hidden behind reducedMotion) for every visitor.
  const routesHtml = renderToStaticMarkup(React.createElement(RoutesCanvasBand));
  assert.match(routesHtml, /(?:Play|Pause) routes/);
  const pointerHtml = renderToStaticMarkup(React.createElement(PointerTouchBand));
  assert.match(pointerHtml, /(?:Play|Pause) physics/);
  assert.doesNotMatch(readFileSync("src/components/home/routes-canvas-band.tsx", "utf8"), /reducedMotion\s*\?\s*\(/);
  assert.doesNotMatch(readFileSync("src/components/home/pointer-touch-band.tsx", "utf8"), /reducedMotion\s*\?\s*\(/);

  // Print CSS isolates .print-plate and avoids clipping multi-page plates.
  const css = readFileSync("src/app/globals.css", "utf8");
  assert.match(css, /body:has\(\.print-plate\)\s*main\s*>\s*:not\(:has\(\.print-plate\)\)/);
  assert.match(css, /\.print-plate[\s\S]*break-inside:\s*auto/);
});

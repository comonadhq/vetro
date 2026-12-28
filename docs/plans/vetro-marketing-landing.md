---
plan: vetro-marketing-landing
tier: standard
status: active
home: repo
tracker: none
delegate: off
checkpoints: report
owner-gates: [production merge, hosted migration, money, legal, accounts, secrets, client messages, destructive resets]
execute: S1
reviewed: 2026-12-28
terms: [Host, Client, Pairing, Session, Transport Route, Dual-WSS, Tailnet Node, Vetro Display, Window Arrangement, Menu Command, Vetro Plan, Care Preview, Approval, Agent Request, Ask Step]
---

# Vetro launches an optical glass marketing site with a Resend waitlist and setup plate

Vetro rebuilds `apps/website` with the Vetro Glass visual language, four interactive demos on `@ui-sdk/react`, and an ungated setup blueprint plate wired to Resend Marketing.
Live App Store and Sparkle routes (`/appcast.xml`, `/download/vetro-for-mac.dmg`, `/mac`, `/privacy` in `PlainFrame`, `/guides`, `/changelog`) and Guideline 3.1.1 rules stay intact.
The same cross-platform color and typography tokens align Web with `ClientApple` and `HostMac`.

## Context

- `apps/website` runs Next.js 16.5, React 19, Tailwind CSS v4, and `@ui-sdk/react` at `vetro.comonad.co.uk`.
- `apps/website` has 0 waitlist routes, 0 Resend code, and 0 interactive demos for `v1.0.0-rc.6` through `v1.0.0-rc.8` features.
- Those features include Pointer and Touch models, `Menu Command` search, `Agent Request` `Approval`, local `Ask Step` highlights, hardware icons, Pencil, gamepad, and 10-group `Care Preview`.
- `docs/reference/website-mac-build-contract.md` and `.astack/matrix.json` enforce 13 automated controls (`SITE-OFFER-1` to `SITE-PRIVACY-POLICY-1`).
- `apps/website` has no database, so waitlist double opt-in runs statelessly on Vercel.
- Verified contrast math on the unified Vetro Glass palette hits a minimum ratio of 5.10 on light and dark surfaces and 6.99 on obsidian stages.
- Closed-app alerts are not shipped yet, so marketing headlines use "The Mac asks. You decide." for connected Sessions.
- The native thread confirmed `v1.0` includes exact-name Ask and standalone Mac voice (Apple Speech plus optional 148 MB Whisper Base). It excludes color/image inspection, Live Activities, closed-app alerts, virtual HID, and phone microphone driving the Mac assistant.

## Goal

Goal. Visitors explore optical glass demos, generate an ungated setup plate, and join the verified Resend waitlist while all store routes stay compliant.
Decision. Does the redesigned site and Resend double opt-in waitlist convert visitors cleanly while passing every store, Sparkle, privacy, contrast, and build gate?
Done when. `apps/website` passes all 13 `SITE-*` and 10 `WL-*` controls, ships four demos and the plate, and verifies Resend opt-in (0 waitlist routes exist today).

## Scope

- In. Evolve `docs/brand.md` and `apps/website` tokens into the Vetro Glass optical system ("Bend, don't blur", Cobalt and Copper semantics). Keep the two-pane V SVG paths pinned.
- In. Add pure waitlist validation, HMAC-SHA256 verification tokens, deterministic setup plate generation, rate limits, and a typed Resend adapter (`POST /api/waitlist`, `GET /waitlist/confirm`, `POST /api/waitlist/confirm`).
- In. Rebuild `/` on `@ui-sdk/react` across 10 bands (Mineral, Obsidian, Copper, White). Ship four demos (Through the pane, Space is the click, Approve or let it lapse, Cut the Wi-Fi).
- In. Ship the ungated Setup Blueprint spec plate with instant Copy, A4 Print, and Resend double opt-in. Reuse the same plate layout across web, verify page, email, and print.
- In. Update `/privacy` (`PlainFrame`) for Resend waitlist disclosures, and refresh social cards, JSON-LD, `llms.txt`, and `apps/website/README.md`.
- In. Deliver the unified Vetro Glass visual language spec for `ClientApple` and `HostMac`. Include the WCAG-verified palette and fixes for 3 native contrast gaps.
- Out. Editing SwiftUI files inside `apps/ClientApple` or `apps/HostMac` from this branch, because the native thread owns those apps.
- Out. Adding a database, extra analytics beyond Plausible, Vetro accounts, or any self-build references on `/` or `/privacy` and `/mac`.
- Out. Claiming deferred items such as Comonad relay, browser `Client`, closed-app alerts, Live Activities, virtual HID, phone microphone driving Mac voice, or color inspection.

## Decisions

| # | Kind | Decision | Rejected | Door | Settled | Record |
|---|---|---|---|---|---|---|
| D1 | goal | Upgrade `apps/website` in-place at `vetro.comonad.co.uk` and preserve `/appcast.xml`, `/download/vetro-for-mac.dmg`, `/mac`, `/privacy` (`PlainFrame`), `/guides`, `/changelog`, and Guideline 3.1.1 rules | Build a separate `apps/landing` app on a second domain | two-way | user R1 | plan |
| D2 | goal | Ship the interactive Remote Mac Setup Blueprint as an ungated spec plate (Copy and Print work immediately) with "Email me this plate" joining the Resend waiting list | Gate the blueprint behind an email wall or ship a static PDF | two-way | user R1 | plan |
| D3 | tech | Use stateless HMAC-SHA256 double opt-in (`GET` view plus `POST` verify) synced to Resend Global Contacts, Segment, Topic, and branded blueprint email with 0 database | Instant 1-step write on submit or adding a database | two-way | user R1 | plan |
| D4 | goal | Adopt the Vetro Glass optical brand ("Bend, don't blur", warm mineral `#F4F3EF`, obsidian `#0C0D10`, Cobalt `#2F6FE4` for navigation, Copper `#B9500F` for human hand actions, Archivo plus Geist) while keeping pinned Panes V paths | Retire the two-pane V mark or keep generic glassmorphism blur | two-way | user R1 | plan |
| D5 | tech | Build all interactive controls, waitlist fields, blueprint controls, demos, tabs, carousel, dialogs, and FAQ on `@ui-sdk/core` and `@ui-sdk/react` | Replace `@ui-sdk/react` with another widget library | two-way | user R1 | plan |
| D6 | rule | Restrict all coding, verification, and Sol Loop reviews to `gpt-6.3-astra`, `gemini-4-neon`, and `grok-4.7`. Allow `claude-opus-5-6` strictly for read-only design advice in this thread | Use Claude or Sol models for coding or pull-request review | two-way | user R2 | plan |
| D7 | goal | Push all Vetro Glass visual language conceptions and WCAG-verified `KitPalette` tokens to the iOS and macOS engineering thread so Web, `ClientApple`, and `HostMac` share one identity | Design the web brand independently from the Apple apps | two-way | user R2 | plan |
| D8 | tech | Isolate pure waitlist parsing, HMAC crypto, rate limits, and plate rendering from Resend network I/O behind `WaitlistMailerPort`, protected by honeypot, fill-time check, IP/email caps, optional Turnstile, and Resend idempotency keys | Call the Resend SDK directly inside route handlers with no abuse controls | two-way | user R3 | plan |
| D9 | rule | Limit `/` v1.0 claims to exact-name Ask, standalone Mac voice (Apple Speech and optional 148 MB Whisper Base), and connected-Session approvals. Exclude color/image inspection, Live Activities, closed-app alerts, virtual HID, and phone microphone driving Mac voice | Advertise deferred phone-side or always-on voice items as shipped v1.0 scope | two-way | evidence | docs/reference/ask-contract.md |
| D10 | tech | Configure production Resend sender (`hello@mail.vetro.comonad.co.uk`), Segment, Topic, and HMAC secret strictly through Vercel env vars (`RESEND_API_KEY`, `RESEND_WAITLIST_SEGMENT_ID`, `RESEND_WAITLIST_TOPIC_ID`, `RESEND_FROM_EMAIL`, `WAITLIST_TOKEN_SECRET`) | Hardcode a production sender or block local previews on live Resend keys | two-way | user R3 | plan |

## Domain and effects

```domain
context Client
agg  WaitlistEntry @ apps/website/src/lib/waitlist/schema.ts: WaitlistSubmission
inv  WL1 WaitlistEntry: accepted entries hold normalized email, closed plate choices, and clean bot signals
inv  WL2 WaitlistEntry: GET verify mutates 0 state, and POST verify requires valid constant-time HMAC before expiry
inv  WL3 WaitlistEntry: verified entries upsert Resend Contacts idempotently and fail closed on missing env or Resend errors
cap  ResendMail [network, env] @ apps/website/src/lib/waitlist/resend-port.ts: sendVerify(write), upsertContact(write), sendPlate(write)
step parseEntry : unknown -> Eff<never, WaitlistInputError, WaitlistSubmission>
step verifyClaim : (string, SecretKey) -> Eff<never, TokenVerifyError, VerifiedClaim>
step requestVerify : WaitlistSubmission -> Eff<ResendMail, WaitlistDeliveryError, VerifyReceipt>
step finishVerify : VerifiedClaim -> Eff<ResendMail, WaitlistDeliveryError, ConfirmedReceipt>
law  L1 WL1 bad emails, CRLF headers, and unknown plate options reject with 0 Resend calls  check: prop wl-input-boundary
law  L2 WL2 GET verify does 0 writes and tampered or expired tokens fail closed  check: prop wl-token-verify
law  L3 WL3 repeat POST verify stays idempotent, sends 1 welcome email, and fails closed with 503 on missing env  check: prop wl-confirm-idempotent
law  L4 ResendMail honeypot, rate bursts, and 8s timeouts return typed responses with 0 throws  check: prop wl-abuse-and-timeout
rung R3
```

## Sessions

### S1 Vetro Glass brand tokens, Resend double opt-in backend, and privacy updates pass all automated tests

State. now
Depends on. None.
Baseline. `0` waitlist routes, `0` `WL-*` controls, and `13` `SITE-*` controls exist on `main` today (`apps/website` runs `npm ci`, lint, typecheck, test, and build in CI).
Exit.
- Given `apps/website/src/lib/waitlist/` tests, then `WL-1` through `WL-8` pass with deterministic Resend fakes and 0 live network calls.
- Given `GET /waitlist/confirm?token=...`, then 0 Resend writes occur until `POST /api/waitlist/confirm` verifies the HMAC token.
- Given `/privacy` in `PlainFrame`, then it discloses Resend waitlist handling and keeps 0 home, guide, source, or self-build hrefs (`SITE-APP-PAGES-1`).
- Given `docs/brand.md`, `globals.css`, and `layout.tsx`, then the Vetro Glass palette passes >= 5.10 contrast math and `test/brand.test.mjs` passes with 0 failures.
Proof. `npm --prefix apps/website run lint && npm --prefix apps/website run typecheck && npm --prefix apps/website test && npm --prefix apps/website run build`

| # | Step | Wave | Lane | Files | Covers | Exit | Proof | Checkpoint |
|---|---|---|---|---|---|---|---|---|
| 1 | Evolve `docs/brand.md`, optical glass CSS tokens, and Archivo plus Geist fonts | W1 | a | docs/brand.md, apps/website/src/app/globals.css, apps/website/src/app/layout.tsx, apps/website/test/brand.test.mjs | D4, D7 | Contrast check >= 5.10 and `brand.test.mjs` pass with 0 failures | `npm --prefix apps/website test` | report |
| 2 | Implement pure waitlist parser, HMAC tokens, rate limits, and setup plate builder | W1 | b | apps/website/src/lib/waitlist/schema.ts#parseEntry, apps/website/src/lib/waitlist/token.ts#verifyClaim, apps/website/src/lib/waitlist/blueprint.ts, apps/website/src/lib/waitlist/rate-limit.ts | D2, D3, D8 | Invalid input, bad HMAC, expiry, and bursts return 0 Resend writes | `npm --prefix apps/website test` | report |
| 3 | Add typed Resend adapter, plate emails, and waitlist API plus verify routes | W2 | b | apps/website/package.json, apps/website/src/lib/waitlist/resend-port.ts#requestVerify, apps/website/src/lib/waitlist/resend-port.ts#finishVerify, apps/website/src/lib/waitlist/emails.ts, apps/website/src/app/api/waitlist/route.ts, apps/website/src/app/api/waitlist/confirm/route.ts, apps/website/src/app/waitlist/confirm/page.tsx | D3, D5, D8, D10 | Double opt-in, idempotent repeat verify, and missing-env 503 pass | `npm --prefix apps/website test` | report |
| 4 | Update `/privacy` for Resend waitlist disclosures and run all S1 web gates | W3 | integrator | apps/website/src/lib/privacy-policy.ts, apps/website/src/lib/copy-contract.test.tsx, apps/website/src/lib/waitlist/waitlist.test.ts | D1, D3, D9 | `/privacy` keeps 0 disallowed hrefs and all `WL-*` plus `SITE-*` tests pass | `npm --prefix apps/website run lint && npm --prefix apps/website run typecheck && npm --prefix apps/website test && npm --prefix apps/website run build` | report |

### S2 Optical glass landing page, four interactive demos, and ungated Setup Blueprint plate launch on `/`

State. next
Depends on. S1.
Exit.
- Given `/` on desktop and mobile in light and dark modes, then all 10 tonal bands render on `@ui-sdk/react` primitives with 0 hydration warnings.
- Given the four interactive demos, then at most 1 canvas runs at DPR <= 2 with keyboard controls and text equivalents.
- Given the Setup Blueprint plate, then Copy and A4 Print work without an email, and "Email me this plate" submits to `POST /api/waitlist`.
- Given `prefers-reduced-motion: reduce`, then every canvas and the hero clip stay still until a person presses Play (`SITE-CLIP-1`).
- Given the hero and closing download band, then "$24.99 a year" precedes "Download for Mac", 0 self-build hrefs appear on `/`, and every named mark is credited (`SITE-HOME-1`, `SITE-PLAN-1`, `SITE-CREDIT-1`).
Proof. `npm --prefix apps/website run lint && npm --prefix apps/website run typecheck && npm --prefix apps/website test && npm --prefix apps/website run build`

### S3 Social cards, contract sync, Playwright audit, and cross-model review complete release readiness

State. later
Depends on. S2.
Fog. Refresh OpenGraph and Twitter cards for the Vetro Glass identity. Sync `docs/reference/website-mac-build-contract.md`, `.astack/matrix.json`, and `apps/website/README.md` with `WL-1` to `WL-10` and Resend env vars. Run live Playwright visual, keyboard, contrast, print, and reduced-motion audits, plus a 2-round Sol Loop review on `gpt-6.3-astra` or `grok-4.7`.

## How each step runs

- Keep all prose, identifiers, and comments clean-room with 0 references to external commercial origins (`AGENTS.md`).
- Use only `gpt-6.3-astra`, `gemini-4-neon`, and `grok-4.7` for coding, verification, and Sol Loop review (`D6`).
- Run `astack check-plan --strict` and `astack check ste <file> --surface doc --mode deny` standalone on changed docs before any commit.
- Never commit live Resend API keys, signing secrets, or Turnstile keys. Production Vercel secrets and Resend DNS records remain behind owner gates.

## Proof

- `npm --prefix apps/website run lint && npm --prefix apps/website run typecheck && npm --prefix apps/website test && npm --prefix apps/website run build` passes on the session branch with 0 errors.
- `astack check spec-drift .astack/matrix.json` and `astack check ste` pass with 0 deny findings.
- Live Playwright checks verify desktop and mobile light and dark screenshots, A4 print layout, and reduced-motion stills against a local Resend stub.

## Premises

- P1. Stateless HMAC-SHA256 verification tokens plus Resend `Idempotency-Key` deliver reliable double opt-in with 0 database on Vercel. Falsifier. Repeat verify submits create duplicate Resend contacts or send more than 1 welcome email in `wl-confirm-idempotent` or staging tests.
- P2. `@ui-sdk/react` `0.1.0-beta.24` supplies `Field`, `Input`, `Button`, `Tabs`, `Accordion`, `Carousel`, `Collapsible`, `Popover`, and `Dialog` cleanly on Next.js 16.5 and React 19.3. Falsifier. Any required primitive fails `next build` or hydration in S1, requiring an `@ui-sdk/react` update or `createParts` over `@ui-sdk/core`.
- P3. Lazy `@vgpu/core` `0.7.1` WebGPU with Canvas 2D and SVG fallbacks holds 60 fps. One active surface runs at DPR <= 2, without delaying LCP or breaking `SITE-CLIP-1`. Falsifier. Playwright trace shows main-thread blocking above 50 ms on load or motion under `prefers-reduced-motion: reduce`.

## Risks

- Resend Global Contacts, Segments, and Topics SDK shapes evolve across versions. Pin the `resend` package version and test against exact SDK types before wiring `resend-port.ts`.
- Replacing `/` sections updates section-order checks in `copy-contract.test.tsx`. Keep every legal, pricing, release-feed, and Guideline 3.1.1 check intact while updating layout checks.
- Deferred items (color/image inspection, Live Activities, closed-app alerts, virtual HID, and phone microphone driving Mac voice) stay excluded from `/` (`D9`).

## Gates

None.

## Unresolved questions

None.

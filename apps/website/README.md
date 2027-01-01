# Vetro website

Public site for [Vetro](https://github.com/comonadhq/vetro). Next.js App Router, TypeScript, Tailwind CSS, `@ui-sdk/react`, and Resend Marketing. The canonical URL is [https://vetro.comonad.co.uk](https://vetro.comonad.co.uk).

## Run

From this directory, on Node 22 (see `.nvmrc`):

```sh
npm install
npm run dev
```

`npm run dev` serves the site at [http://localhost:3000](http://localhost:3000).

## Checks

```sh
npm run lint
npm run typecheck
npm test
npm run build
```

`npm run build` is the production build. `npm run start` serves that build.

## Release waiting list (Resend Marketing)

The home page includes an ungated Setup Blueprint spec plate and a stateless HMAC-SHA256 double opt-in release list connected to Resend Global Contacts, Segments, and Topics (`/api/waitlist`, `/waitlist/confirm`, `/api/waitlist/confirm`). No database is required.

Configure these environment variables in Vercel for production:

- `RESEND_API_KEY` — Resend API key with email and contacts permissions.
- `RESEND_FROM_EMAIL` — Verified sender, e.g. `Vetro <hello@mail.vetro.comonad.co.uk>`.
- `WAITLIST_TOKEN_SECRET` — Random secret of at least 32 UTF-8 bytes used to sign 24-hour confirmation links.
- `RESEND_WAITLIST_SEGMENT_ID` — Optional Resend Segment ID for Vetro 1.0 release list broadcasts.
- `RESEND_WAITLIST_TOPIC_ID` — Optional Resend Topic ID for preference management.
- `NEXT_PUBLIC_TURNSTILE_SITE_KEY` and `TURNSTILE_SECRET_KEY` — Optional Cloudflare Turnstile pair for extra anti-bot verification. Configure both together; setting `TURNSTILE_SECRET_KEY` without `NEXT_PUBLIC_TURNSTILE_SITE_KEY` fails closed with `503`.
- `NEXT_PUBLIC_SITE_URL` — Optional HTTPS origin override with no path, query, or credentials (defaults to `https://vetro.comonad.co.uk`).

### Resend contact properties

Confirmation stores seven `string` contact properties on each verified contact:

- `mac_setup` (`string`) — `mac-mini`, `macbook`, or `multi-mac`
- `client_device` (`string`) — `iphone`, `ipad`, or `both`
- `route_preference` (`string`) — `tailscale`, `cloudflare`, or `wifi`
- `workflow_focus` (`string`) — `agents`, `workspace`, or `care`
- `plate_code` (`string`) — deterministic `VB-*` blueprint code
- `waitlist_source` (`string`) — `hero`, `blueprint`, or `footer`
- `confirmed_at` (`string`) — ISO-8601 first-confirmation timestamp

Create these seven `string` properties in Resend Contacts → Properties ahead of time, or grant your `RESEND_API_KEY` permission to create contact properties so the adapter provisions them automatically on first missing-property response.

Without `RESEND_API_KEY`, `RESEND_FROM_EMAIL`, and `WAITLIST_TOKEN_SECRET`, the site still builds and serves every static page cleanly while waitlist API routes fail closed with `503`.

## Deploy

Create a Vercel project from this repository with:

- Root Directory: `apps/website`
- Framework preset: Next.js
- Production domain: `vetro.comonad.co.uk`

The version, the download address, and the install command come from the update feed (`src/lib/mac-release.ts`). A new Mac release needs no change here, because the texts about the Mac app follow the release (`whileMacBeta` in `src/lib/release-copy.ts`). A build of the site needs the network, because it reads that feed.

The texts about the iPhone and iPad app follow one constant, because the App Store has no feed. When the App Store page is public, set `phoneRelease` in `src/lib/phone-release.ts` to `"app-store"` and deploy. Do not change it when only the Mac app is public.

## Analytics

Production deployments (`VERCEL_ENV=production`) load Plausible for page views on `vetro.comonad.co.uk`. Local dev and Vercel preview deployments do not. `PLAUSIBLE_DOMAIN` overrides that domain. The default is `vetro.comonad.co.uk`, so the Vercel project needs no setting.

Add `vetro.comonad.co.uk` in the Plausible dashboard or visits are dropped. The script also counts outbound link clicks and file downloads. `.dmg` is one of Plausible's default download types. The Mac download starts at `/download/vetro-for-mac.dmg`, so that click is recorded as a file download.

GitHub Actions runs lint, type-check, test, and build only when `apps/website` or `.github/workflows/website.yml` changes. The macOS CI workflow ignores those paths.

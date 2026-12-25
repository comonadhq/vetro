# Vetro website

Public site for [Vetro](https://github.com/comonadhq/vetro). Next.js App Router, TypeScript, Tailwind CSS, and `@ui-sdk/react`. The canonical URL is [https://vetro.comonad.co.uk](https://vetro.comonad.co.uk).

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
npm run build
```

`npm run build` is the production build. `npm run start` serves that build.

## Deploy

Create a Vercel project from this repository with:

- Root Directory: `apps/website`
- Framework preset: Next.js
- Production domain: `vetro.comonad.co.uk`

No environment variables are required. The version, the download address and the install command come from the update feed (`src/lib/mac-release.ts`). A new Mac release needs no change here, because the texts about the Mac app follow the release (`since27` and `whileBeta` in `src/lib/release-copy.ts`). The pictures of the guides and the texts about the phone app do not follow it. A build of the site needs the network, because it reads that feed.

## Analytics

Production deployments (`VERCEL_ENV=production`) load Plausible for page views on `vetro.comonad.co.uk`. Local dev and Vercel preview deployments do not. `PLAUSIBLE_DOMAIN` overrides that domain. The default is `vetro.comonad.co.uk`, so the Vercel project needs no setting.

Add `vetro.comonad.co.uk` in the Plausible dashboard or visits are dropped. The script also counts outbound link clicks and file downloads. `.dmg` is one of Plausible's default download types. The Mac download starts at `/download/vetro-for-mac.dmg`, so that click is recorded as a file download.

GitHub Actions runs lint, type-check, and build only when `apps/website` or `.github/workflows/website.yml` changes. The macOS CI workflow ignores those paths.

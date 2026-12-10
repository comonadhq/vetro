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

No environment variables are required. The install command, DMG URL, and version string live in `src/lib/site.ts`. Update that file when a new Mac release is published.

## Analytics

Production deployments (`VERCEL_ENV=production`) load Plausible for page views on `vetro.comonad.co.uk`. Local dev and Vercel preview deployments do not. `PLAUSIBLE_DOMAIN` overrides that domain. The default is `vetro.comonad.co.uk`, so the Vercel project needs no setting.

Add `vetro.comonad.co.uk` in the Plausible dashboard or visits are dropped. The script also counts outbound link clicks and file downloads. `.dmg` is one of Plausible's default download types. The Mac download is hosted on GitHub, so that click is recorded as an outbound link.

GitHub Actions runs lint, type-check, and build only when `apps/website` or `.github/workflows/website.yml` changes. The macOS CI workflow ignores those paths.

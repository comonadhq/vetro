# Vetro website

Public site for [Vetro](https://github.com/comonadhq/vetro). Next.js App Router, TypeScript, Tailwind CSS, and shadcn/ui. The canonical URL is [https://vetro.comonad.co.uk](https://vetro.comonad.co.uk).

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

No environment variables are required. The install command, DMG URL, and version string live in `src/lib/site.ts`. Update that file when a new Vetro Host release is published.

GitHub Actions runs lint, type-check, and build only when `apps/website` or `.github/workflows/website.yml` changes. The macOS CI workflow ignores those paths.

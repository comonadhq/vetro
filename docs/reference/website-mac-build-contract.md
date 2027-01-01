# Website Mac Build and Feature Labels Contract

This document gives the facts of the website change for issue 84, each with its file.
It maps the criteria of that change to automated controls.

## Mac build

- The site holds no typed version. `apps/website/src/lib/mac-release.ts` reads the releases from the update feed on the branch `sparkle-appcast`. The version, the day, the stage and the macOS that a release needs all come from its item in that feed.
- The site offers the newest stable release. While no stable release exists, it offers the newest beta.
- `/download/vetro-for-mac.dmg` redirects to the disk image of that release on GitHub. Each download button and the page `/mac` use this address.
- A text with a fact of the release has a mark such as `{macNeeds}` in its source (`apps/website/src/lib/release-copy.ts`). Each page fills the marks from the release. macOS 27 runs only on Apple silicon, so the text names Intel only below 27.
- Version 1.0 changed some buttons and steps of both apps. The Mac app has them since `1.0.0-rc.15`, so each text about the Mac app has only the new form. `whileMacBeta` marks the sentence about the public beta, and the update feed selects its form [criterion:SITE-RELEASE-3].
- The Mac app can be public some days before the phone app. So `whilePhoneBeta` marks a text about the phone app, and the constant `phoneRelease` in `apps/website/src/lib/phone-release.ts` selects its form. A Mac release changes no text about the phone app [criterion:SITE-RELEASE-4].
- The guides finish the sign-in to Tailscale on the phone. The Mac offers its sign-in page only during a Session on the same Wi-Fi, and a Session needs a plan. So a guide names that page only for a person whom Vetro asks to click it.
- Fit to iPhone moves the front window, and with no window it makes no display. So each text that turns on Fit first opens a window on the Mac, also for a Mac with no screen.
- The owner changes `phoneRelease` from `beta` to `app-store` when the App Store page is public. The texts that say where the phone app is change at the same time.
- The pictures of the guides show version 1.0. A picture of a page that looks different in the published app has the mark `newIn` with the name of its app. A guide step shows no such picture while that app is in beta. The Mac app has no such page [criterion:SITE-RELEASE-5].
- The cover pictures of `/guides` and the pictures of the first page show version 1.0 at all times.
- The need of the phone app comes from `minimumIOS` in `apps/website/src/lib/site.ts`. The copy test compares it with `project.yml`.
- The pages refresh after 5 minutes with no new deploy. So a new release shows on the site without a change in this repository [criterion:SITE-RELEASE-1].
- When the feed does not answer or has an item that Vetro cannot read, a page keeps its last good state. A build of the site then stops, so the older site stays live [criterion:SITE-RELEASE-2].
- The update feed URL points to `https://vetro.comonad.co.uk/appcast.xml`.
- The copy test reads `Sources/CoreProtocol/ControlMessage.swift` at the tag of the newest release and in the current source. It requires the Host and Client protocol versions to match [criterion:SITE-OFFER-1].
- The same test reads `Config/Base.xcconfig` at that tag. It requires the update feed of `vetro.comonad.co.uk`, so each installed Mac app gets updates.
- The website job fetches the full history, so the tags and the branch of the feed are there.

## What's new

- `/changelog` gives each public version, the newest first (`apps/website/src/lib/changelog.ts`). `releaseNotes` holds one text for each public release. A release that left the feed keeps its text and its link.
- `nextNotes` holds the text of the next version. A pull request that changes something for a person adds its line there, in the group that fits.
- A build with no text of its own belongs to the next version. So the page shows its number and its day a few minutes after a release. Before that, it says `Not released yet`.
- The section of the next version has the download button only when the site offers one of its builds.
- After a stable release, move its text from `nextNotes` to `releaseNotes` under its version. Give each candidate of that version its own short text too. Then start the next text.
- The text of 1.0 starts with the advice to update both apps together for a tunnel. No text promises a function that is off or waits for a permission [criterion:SITE-CHANGELOG-1].
- The website calls Ask a beta wherever it offers it. No other function of 1.0 has this word [criterion:SITE-ASK-1].
- The guide for Codex and OpenCode has the exact commands of the app. It says what a connection needs and when it ends [criterion:SITE-ASK-2].

## First page and the self-build guide

- The first page has no link to the self-build guide or to `docs/self-building.md`, also not in its footer. No text on it tells a person to build the apps [criterion:SITE-HOME-1].
- The guide stays on `/guides`.

## Clip on the first page

- The first page shows a clip of 18 seconds with no sound. It comes from the sample screens of iPhone and iPad and a drawn sample Mac, and from no real Mac.
- The page sends only a still picture. It is the first moment of the clip, and it has a preload for each look and each width. The film loads after that, when 35% of its place is in view or a person selects the button [criterion:SITE-CLIP-1].
- The clip does not move for a person who asked for less motion, until that person selects `Play the clip`. The same button stops the clip. When a browser cannot play the film, the still picture and `Play the clip` stay (`apps/website/src/lib/hero-clip.ts`).
- Each of the 4 films stays below 1.5 MB, and each still picture stays below 150 KB. A film has its index at the start, so it plays while it loads [criterion:SITE-CLIP-2].

## Pictures for the website and the store

- `scripts/make-release-media.sh` makes the clip and the picture of the social card again. It also makes 6 pictures of 1270 by 760 and one of 240 by 240 for a store page.
- The command saves all files in `.build/release-media`. With `--install`, it also copies the clip and the social card to the website.
- Run it after the last change of the interface. It needs `xcodegen`, `ffmpeg`, `cwebp` and `jq`. With `--screens <folder>`, it uses sample screens that exist.
- With `--store`, it also makes the pictures of the App Store: 8 for iPhone in two sizes, 7 for iPad and 3 for iPhone Duo. They are in `.build/release-media/store/<language>/<size>` and have no alpha channel.
- The Duo needs an open simulator, and `VETRO_DUO_SIMULATOR` gives its id. A picture of a closed Duo stops the command.
- The pictures show only the functions of a release. The command builds the app with no extra part. To use a build that exists, set `VETRO_READY_BUILD` to its folder. A build that has an extra part stops the command.
- The words of the clip are in `scripts/release-media/Story.swift`. The sentences of the App Store are in `scripts/release-media/store-texts/en-GB.json`, one file for each language. A file with a missing key or an unknown key stops the command. All words promise only what is on `main`.
- No picture of the store shows a price, or the name of a network or tool of another company.
- The social card of the first page puts its text from `apps/website/src/lib/site.ts` on the picture `apps/website/assets/social-card.png`. So a new text needs no new picture.

## Feature labels

- The site is the public page for the 1.0 release. It does not put `"Coming in 1.0"` or `"Later"` on a feature.
- Dictation, Mac sound, clipboard, file transfer, CPU, memory and disk readings, clean-up, app removal, keep awake, sleep and lock are written as available. None of them carries an availability label.
- Wake stays out of the page. Index decision D21 keeps wake in M4, so the site does not offer it and does not label it.
- `availabilityLabels` still defines `"Later"` (`apps/website/src/lib/rich-text.ts`) so a future line can use it. No current line does.
- The copy test makes sure that `"Coming in 1.0"`, `"Later You can"` and a wake offer do not appear, and that Tailscale lines have no label [criterion:SITE-LABEL-1].
- The iOS App Store name, decided on 10 December 2026, is `Vetro: Open-Source Mac Remote`. The subtitle is `Open-source remote for Mac`. The website quotes that name where it talks about the App Store listing. Bundle display names are unchanged.

## Trademark credit

- `trademarkCredit` gives one credit line for the Apple, Cloudflare, Tailscale and WireGuard marks that the site names (`apps/website/src/lib/page-copy.ts`).
- The footer shows that line under its columns (`apps/website/src/components/site-footer.tsx`).
- The copy test renders the footer and finds each known mark that the site copy names. It makes sure that the credit line names each of them [criterion:SITE-CREDIT-1].

## One plan

- The site offers one plan at $24.99 a year after 3 free days, or $49.99 once. `docs/reference/b11-s1-pricing-contract.md` gives the places.
- The copy test makes sure that no source text names a free Mac or the older plan. In the hero and in the download section of the home page, the price stands before the download button [criterion:SITE-PLAN-1].
- The first step of the install guide gives the price before its download link. The download buttons in the header and at the end of a guide have no price of their own.
- The owner approved the privacy text for the one plan on 24 December 2026, and the new steps to delete data on 25 December 2026. The copy test makes sure that the phone app has each button that these steps name.

## Pages that the App Store app opens

- The iPhone app opens `/privacy` and `/terms`, and `/mac` is the address that it names. All three use `PlainFrame` (`apps/website/src/components/site-frame.tsx`), which has no home link, no guide list and no source link.
- On a Mac, `/mac` starts the download of `/download/vetro-for-mac.dmg` (`apps/website/src/components/mac-download-start.tsx`). On each other device, it only shows its page.
- The browser decides, because an iPad can send the user agent of a Mac. A Mac reports 0 touch points, and an iPad reports more (`apps/website/src/lib/mac-download.ts`).
- The page keeps a download link for a browser that starts nothing.
- The App Store opens `/support`. Its answer about privacy says that the apps have no tracking, and it also says what the website counts. The text about the website is `websiteAnalyticsNote`, as in the footer and in the privacy policy [criterion:SITE-SUPPORT-2].
- The page Plan of the phone app has `See Prices` with no plan or an ended plan, and `Restore Purchases` after a failed payment. With a trial or an active yearly plan, it has `Pay Once Instead`. Each of them opens the page with `Restore Purchases`. The answer about the plan names all three [criterion:SITE-SUPPORT-3].
- The tests render each page and read each address on it. None leads to the home page, to a guide, to the source or to a self-build [criterion:SITE-APP-PAGES-1].

## Model

- `formal/WebsiteCopyContract.tla` models a site publish behind the copy test.
- A publish needs an offer with the Client protocol version, the required label of each feature and a credit for each named mark. It also needs one plan and clean pages for the app.
- The model has 2 protocol versions, 2 features and 2 marks. It has no git, no release files and no rendered markup.
- `formal/WebsiteFirstPage.tla` models the release on the first page, its link to the self-build guide and the clip. The update feed can stop at any time, and a person can scroll, ask for less motion and press the button in any order.

## Tests

| Criterion | Control | Test file |
|---|---|---|
| SITE-RELEASE-1 | `site-release-source`, `site-release-copy`, `site-download-address` | `apps/website/src/lib/mac-release.test.ts` |
| SITE-RELEASE-1 | `site-no-typed-version` | `apps/website/src/lib/copy-contract.test.tsx` |
| SITE-RELEASE-2 | `site-release-broken-feed` | `apps/website/src/lib/mac-release.test.ts` |
| SITE-RELEASE-3 | `site-release-words` | `apps/website/src/lib/copy-contract.test.tsx` |
| SITE-RELEASE-4 | `site-phone-release`, `site-sign-in-place`, `site-fit-window`, `site-no-monitor` | `apps/website/src/lib/copy-contract.test.tsx` |
| SITE-RELEASE-5 | `site-guide-pictures` | `apps/website/src/lib/copy-contract.test.tsx` |
| SITE-SUPPORT-2 | `site-support-tracking` | `apps/website/src/lib/copy-contract.test.tsx` |
| SITE-SUPPORT-3 | `site-support-restore` | `apps/website/src/lib/copy-contract.test.tsx` |
| SITE-ASK-1 | `site-ask-beta` | `apps/website/src/lib/copy-contract.test.tsx` |
| SITE-ASK-2 | `site-assistant-guide` | `apps/website/src/lib/copy-contract.test.tsx` |
| SITE-CHANGELOG-1 | `site-changelog-complete`, `site-changelog-next`, `site-changelog-truth`, `site-changelog-links` | `apps/website/src/lib/changelog.test.tsx` |
| SITE-HOME-1 | `site-home-no-self-build` | `apps/website/src/lib/copy-contract.test.tsx` |
| SITE-CLIP-1 | `site-clip-still-first`, `site-clip-motion`, `site-clip-failure` | `apps/website/src/lib/hero-clip.test.tsx` |
| SITE-CLIP-2 | `site-clip-files` | `apps/website/src/lib/hero-clip.test.tsx` |
| WL-1 | `wl-input-boundary` | `apps/website/src/lib/waitlist/waitlist.test.ts` |
| WL-2 | `wl-token-verify` | `apps/website/src/lib/waitlist/waitlist.test.ts` |
| WL-3 | `wl-confirm-idempotent` | `apps/website/src/lib/waitlist/waitlist.test.ts` |
| WL-4 | `wl-fail-closed` | `apps/website/src/lib/waitlist/waitlist.test.ts` |
| WL-5 | `wl-abuse-and-timeout` | `apps/website/src/lib/waitlist/waitlist.test.ts` |
| WL-6 | `wl-contact-properties` | `apps/website/src/lib/waitlist/waitlist.test.ts` |
| WL-7 | `wl-route-handlers` | `apps/website/src/lib/waitlist/waitlist.test.ts` |
| WL-8 | `wl-blueprint-all-81` | `apps/website/src/lib/waitlist/waitlist.test.ts` |
| WL-9 | `wl-ui-errors-and-turnstile` | `apps/website/src/lib/waitlist/waitlist.test.ts` |
| WL-10 | `wl-print-and-motion` | `apps/website/src/lib/waitlist/waitlist.test.ts` |

## Release waiting list and setup plate

- The home page renders an ungated setup blueprint plate (`apps/website/src/lib/waitlist/blueprint.ts`). Copy and A4 print work with no email.
- `POST /api/waitlist` parses emails and closed plate choices, and rejects bad emails, CRLF headers, or unknown choices with 0 Resend calls [criterion:WL-1].
- `GET /waitlist/confirm` mutates 0 state. `POST /api/waitlist/confirm` verifies a 24-hour HMAC-SHA256 token in constant time and rejects tampered or expired tokens with 0 writes [criterion:WL-2].
- Verified entries upsert Resend Global Contacts without changing global unsubscribe state. They keep the first confirmation timestamp and send 1 idempotent welcome email [criterion:WL-3].
- Missing `RESEND_API_KEY`, `RESEND_FROM_EMAIL`, or `WAITLIST_TOKEN_SECRET`, invalid `NEXT_PUBLIC_SITE_URL`, or unpaired `TURNSTILE_SECRET_KEY` fail closed with HTTP 503 and leak 0 secret values [criterion:WL-4].
- Honeypots, short fill times, hashed rate limits, Turnstile timeouts, and shared 8-second `AbortSignal` deadlines return typed responses with 0 unhandled throws [criterion:WL-5].
- Missing Resend contact properties provision all 7 string keys automatically or return a typed error when restricted [criterion:WL-6].
- Route handlers enforce `Cache-Control: no-store`, body limits, Turnstile checks, and 0 Resend writes on `GET /waitlist/confirm` [criterion:WL-7].
- All 81 generated setup plates include install, pairing with `Noise_IKpsk2`, route, workflow, final check, safe HTML escape, and 0 disallowed promises [criterion:WL-8].
- Waitlist form errors render visibly with `role="alert"`. Turnstile mounts when a site key exists, and controls keep contrast before hydration [criterion:WL-9].
- Print media isolates the setup plate for A4 pages. Route and trackpad canvases expose pause controls to all visitors and follow OS motion changes [criterion:WL-10].

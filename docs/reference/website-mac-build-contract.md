# Website Mac Build and Feature Labels Contract

This document gives the facts of the website change for issue 84, each with its file.
It maps the criteria of that change to automated controls.

## Mac build

- `site.version` holds the version of the Mac build that the site offers (`apps/website/src/lib/site.ts`).
- The release URL, the DMG URL and the update feed URL come from one releases URL. The release URL and the DMG URL also take that version.
- The site offers `0.2.0-beta.3`. Tag `v0.2.0-beta.3` has protocol version 3, and the iPhone app on main has protocol version 3.
- The Homebrew cask and the update feed already gave `0.2.0-beta.3`. Only the site gave `0.2.0-beta.2`.
- The copy test reads `Sources/CoreProtocol/ControlMessage.swift` at the tag of `site.version` with git. It compares that protocol version with the protocol version of the current source [criterion:SITE-OFFER-1].
- The website job fetches the full history, so the tags are there.

## Feature labels

- A label is one `Availability` value, `"1.0"` or `"later"` (`apps/website/src/lib/rich-text.ts`).
- `availabilityLabels` gives the text of each value. "Coming in 1.0" is for a feature of version 1.0 that the beta builds do not have. "Later" is for a feature after version 1.0.
- `AvailabilityBadge` shows that text (`apps/website/src/components/availability-badge.tsx`).
- The Tailscale sign-in is in the beta builds, so its copy has no label.
- Sleep, lock, keep awake, the load view, the clean-up, dictation, audio, file drop and the clipboard keep "Coming in 1.0".
- Wake is not in version 1.0, as the B14 brief and index question 3 say. Each wake line says "Later".
- B18 plans wake on the same network only. Each "Later" line names the same network. A scene, an FAQ answer or a guide that names Tailscale does not offer wake.
- The copy test finds each run, item and scene that names Tailscale or wake. A Tailscale line has no label, a wake line has "later", and each "later" line names the same network [criterion:SITE-LABEL-1].

## Trademark credit

- `trademarkCredit` gives one credit line for the Apple, Cloudflare, Tailscale and WireGuard marks that the site names (`apps/website/src/lib/page-copy.ts`).
- The footer shows that line under its columns (`apps/website/src/components/site-footer.tsx`).
- The copy test renders the footer and finds each known mark that the site copy names. It makes sure that the credit line names each of them [criterion:SITE-CREDIT-1].

## Model

- `formal/WebsiteCopyContract.tla` models a site publish behind the copy test.
- A publish needs an offer with the Client protocol version, the required label of each feature and a credit for each named mark.
- The model has 2 protocol versions, 3 features and 2 marks. It has no git, no release files and no rendered markup.

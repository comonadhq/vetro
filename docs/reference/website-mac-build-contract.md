# Website Mac Build and Feature Labels Contract

This document gives the facts of the website change for issue 84, each with its file.
It maps the criteria of that change to automated controls.

## Mac build

- `site.version` holds the version of the Mac build that the site offers (`apps/website/src/lib/site.ts`).
- The release URL, the DMG URL and the update feed URL come from one releases URL. The release URL and the DMG URL also take that version.
- The site offers `1.0.0-beta.1`. Tag `v1.0.0-beta.1` has protocol version 6. B05/S2 (#98) raised the in-tree iPhone app to protocol version 7 and did not publish a newer Mac build, so the site still offers the tagged build.
- The Homebrew cask and the update feed give `1.0.0-beta.1` as well.
- The copy test reads `Sources/CoreProtocol/ControlMessage.swift` at the tag of `site.version` with git. It requires that tag to be protocol 6 and the current source to be protocol 7 [criterion:SITE-OFFER-1].
- The website job fetches the full history, so the tags are there.

## Feature labels

- The site is the public page for the 1.0 release. It does not put `"Coming in 1.0"` or `"Later"` on a feature.
- Dictation, Mac sound, clipboard, file transfer, CPU, memory and disk readings, clean-up, app removal, keep awake, sleep and lock are written as available. None of them carries an availability label.
- Wake stays out of the page. Index decision D21 keeps wake in M4, so the site does not offer it and does not label it.
- `availabilityLabels` still defines `"Later"` (`apps/website/src/lib/rich-text.ts`) so a future line can use it. No current line does.
- The copy test makes sure that `"Coming in 1.0"`, `"Later You can"` and a wake offer do not appear, and that Tailscale lines have no label [criterion:SITE-LABEL-1].
- The iOS App Store name, decided on 8 December 2026, is `Vetro: Mac Remote Control`. The subtitle is `Trackpad & keyboard, encrypted`. The website quotes that name where it talks about the App Store listing. Bundle display names are unchanged.

## Trademark credit

- `trademarkCredit` gives one credit line for the Apple, Cloudflare, Tailscale and WireGuard marks that the site names (`apps/website/src/lib/page-copy.ts`).
- The footer shows that line under its columns (`apps/website/src/components/site-footer.tsx`).
- The copy test renders the footer and finds each known mark that the site copy names. It makes sure that the credit line names each of them [criterion:SITE-CREDIT-1].

## Model

- `formal/WebsiteCopyContract.tla` models a site publish behind the copy test.
- A publish needs an offer with the Client protocol version, the required label of each feature and a credit for each named mark.
- The model has 2 protocol versions, 3 features and 2 marks. It has no git, no release files and no rendered markup.

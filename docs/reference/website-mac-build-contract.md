# Website Mac Build and Feature Labels Contract

This document gives the facts of the website change for issue 84, each with its file.
It maps the criteria of that change to automated controls.

## Mac build

- `site.version` holds the version of the Mac build that the site offers (`apps/website/src/lib/site.ts`).
- The release URL and the DMG URL come from one releases URL and take that version. The update feed URL points to `https://vetro.comonad.co.uk/appcast.xml`.
- The site, the Homebrew beta cask and the beta update feed offer `1.0.0-rc.5`. This Host requires a Client that uses protocol 11.
- The copy test reads `Sources/CoreProtocol/ControlMessage.swift` at the release tag and in the current source. It requires the Host and Client protocol versions to match [criterion:SITE-OFFER-1].
- The same test reads `Config/Base.xcconfig` at the release tag. It requires the update feed of `vetro.comonad.co.uk`, so each installed Mac app gets updates.
- The website job fetches the full history, so the tags are there.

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

- The iPhone app opens `/privacy`, and `/mac` is the address that it names. Both use `PlainFrame` (`apps/website/src/components/site-frame.tsx`), which has no home link, no guide list and no source link.
- On a Mac, `/mac` starts the download of `site.dmgUrl` (`apps/website/src/components/mac-download-start.tsx`). On each other device, it only shows its page.
- The browser decides, because an iPad can send the user agent of a Mac. A Mac reports 0 touch points, and an iPad reports more (`apps/website/src/lib/mac-download.ts`).
- The page keeps a download link for a browser that starts nothing.
- The copy test renders both pages and reads each address on them. None leads to the home page, to a guide, to the source or to a self-build [criterion:SITE-APP-PAGES-1].

## Model

- `formal/WebsiteCopyContract.tla` models a site publish behind the copy test.
- A publish needs an offer with the Client protocol version, the required label of each feature and a credit for each named mark. It also needs one plan and clean pages for the app.
- The model has 2 protocol versions, 2 features and 2 marks. It has no git, no release files and no rendered markup.

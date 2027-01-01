# B06/S3 Client Legal Links and Privacy Policy Contract

This document records the facts of `#76` in `B06/S3`.
It maps each legal link and privacy policy criterion to automated tests and the formal model.
The plan in `docs/plans/vetro-v1/B06.md` records the decisions of this block.

## Client legal links

- `apps/ClientApple/UI/ClientLegalLinks.swift` defines `ClientLegalLinkKind`, `ClientLegalLink`, `ClientLegalLinks`, and `ClientLegalLinkRow`.
- `Terms of Use` opens the standard Apple EULA at `https://www.apple.com/legal/internet-services/itunes/dev/stdeula/`.
- `Privacy Policy` opens `https://vetro.comonad.co.uk/privacy`.
- `apps/ClientApple/UI/PersonalUpgradeSheetView.swift` places both legal links below the price rows and above `Restore Purchases`.
- `apps/ClientApple/UI/Settings/PrivacySettingsView.swift` shows a `Legal` section with `Privacy Policy`.
- `apps/ClientApple/UI/Settings/PlanSettingsView.swift` shows a `Legal` section with `Terms of Use` and `Privacy Policy`.
- A search for `Legal`, `Privacy Policy` or `Terms of Use` finds `VetroFunction.legalTexts`, which opens the `Legal` section of `Plan` (`apps/ClientApple/UI/Functions/VetroFunction+Device.swift`).
- Settings has the row `Help`. Its page has a Connection Check for each Mac, `Get Help` and Diagnostics. `Get Help` opens `https://vetro.comonad.co.uk/support` (Guideline 1.5).
- About shows the version and the licenses, and no word of a builder.
- `apps/ClientApple/Localizable.xcstrings` translates `Get Help`, `Legal`, `Terms of Use`, and `Privacy Policy` into all 9 Client languages with zero URLs in the catalog.
- `apps/ClientApple/UI/Settings/AboutSettingsView.swift` and `apps/ClientApple/UI/Settings/ThirdPartyNoticesView.swift` stay free of web links under Guideline 3.1.1.

## Website privacy policy

- `apps/website/src/lib/privacy-policy.ts` stores the privacy policy copy for `Vetro` and `Vetro for Mac`.
- The copy covers local Wi-Fi, Tailscale, Cloudflare routes, App Store requests, dictation models, updates, Plausible analytics, retention, deletion, and contact details.
- `apps/website/src/app/privacy/page.tsx` renders `/privacy` with canonical and social metadata plus `opengraph-image.tsx` and `twitter-image.tsx`.
- `apps/website/src/app/sitemap.ts`, `apps/website/src/components/site-footer.tsx`, and `apps/website/src/lib/llms.ts` link to `/privacy`.
- Owner legal approval is required before `#76` merges or publishes.

## Website support page

- `/support` gives a contact address, six short answers and the name of the company (`apps/website/src/lib/support.ts`). App Store Connect needs this address, because Guideline 1.5 asks for an easy way to write to us.
- The page has the plain frame of `/privacy`. It links no home page, no guide, no source and no self-build (Guideline 3.1.1).
- The sitemap, the footer and `llms.txt` link to it.

## Acceptance criteria

- The Client upgrade sheet, Privacy settings, and Plan settings expose localized `Terms of Use` and `Privacy Policy` links with exact URLs [criterion:CLIENT-LEGAL-LINKS-1].
- The Help page of Settings leads to the support page, and About has no word of a builder [criterion:CLIENT-HELP-1].
- The website serves `/privacy`, lists it in the sitemap, footer, and `llms.txt`, and waits for owner legal approval [criterion:SITE-PRIVACY-POLICY-1].
- The website serves `/support` with a contact and short answers, and with no link to the source or a self-build [criterion:SITE-SUPPORT-1].

## Controls

| Criterion | Control | Test file | Test |
|---|---|---|---|
| CLIENT-LEGAL-LINKS-1 | `client-upgrade-legal-links` | `apps/ClientAppleTests/ClientLegalLinksTests.swift` | "Upgrade sheet renders Terms and Privacy links with and without prices" |
| CLIENT-LEGAL-LINKS-1 | `client-settings-privacy-link` | `apps/ClientAppleTests/ClientLegalLinksTests.swift` | "Security and Plan settings render Privacy Policy and Terms links" |
| CLIENT-LEGAL-LINKS-1 | `client-legal-links-laws` | `apps/ClientAppleTests/ClientLegalLinksTests.swift` | "Legal links stay unconditional in Release builds and obey resolver laws" |
| CLIENT-LEGAL-LINKS-1 | `client-legal-links-ui` | `apps/ClientAppleUITests/LegalLinksUITests.swift` | "testUpgradeSheetOpensTermsOfUseAndPrivacyPolicy" |
| CLIENT-HELP-1 | `client-help-link` | `apps/ClientAppleTests/ClientLegalLinksTests.swift` | "The Help page of Settings leads to the support page" |
| CLIENT-HELP-1 | `settings-about-plain` | `apps/ClientAppleTests/SettingsIndexTests.swift` | "About shows no word of a builder" |
| SITE-PRIVACY-POLICY-1 | `site-privacy-policy` | `apps/website/src/lib/copy-contract.test.tsx` | "the website exposes the privacy policy in sitemap, footer, and llms" |
| SITE-SUPPORT-1 | `site-support-page` | `apps/website/src/lib/copy-contract.test.tsx` | "the support page, which the App Store opens, gives a contact and short answers with no source and no self-build" |

## Formal model

- `formal/ClientLegalLinks.tla` and `formal/ClientLegalLinks.cfg` check upgrade sheet links, settings links, 9-language catalog checks, sitemap entries, and the owner legal merge gate.
- Negative controls drop `upgradeHasPrivacy` in `RenderUpgradeSheet`, `securityHasPrivacy` in `RenderSettingsLegalSections`, `sitemapHasPrivacy` in `VerifyDraftPrivacyPage`, or `ownerLegalApproved` in `MergeRelease`.

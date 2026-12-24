# B11/S1 Tailnet Route and Pricing Contract

This document gives the facts of the B11/S1 code, each with its file.
It maps the criteria of B11/S1 to automated controls.
ADR 0014 ended the limits of ADR 0010, and `docs/reference/b11-s3-one-plan-contract.md` gives the rule that replaced them.
The prices of ADR 0010 stay in the Client until the payment page of B11/S3.
The B10/S2 contract in `docs/reference/b10-s2-remote-setup-contract.md` gives the facts of node loss, Sign Out and Renew on the Host.

## Route check for each Host

- `routeAccess` decides one route for one Host allowance (`Sources/TransportCore/RouteAccess.swift`). It is a pure function with no I/O.
- `HostAllowance` has 3 cases: `free(.included)` or `free(.extra)`, `personal` and `selfBuilt`.
- A local network route gives `allowed` on each allowance.
- A tailnet route gives `allowed` on `personal`, on `selfBuilt` and on `free(.included)`. On `free(.extra)` it gives `needsPersonal(.extraHost)`.
- A Named or Quick Cloudflare Tunnel route gives `allowed` on `personal` and `selfBuilt`. On Free it gives `needsPersonal(.cloudflareTunnel)`.
- The Client passes `personal` for each Host, so the rule refuses no route now.

## Client Tailnet Node

- `clientNodeCommand` reads only the app presence and the Remote access switch (`Sources/TransportCore/TailnetNodeState.swift`). The plan is not an input.
- The command is `run` in the foreground with Remote access on. It is `stop` in the background and with Remote access off.
- `ClientTailnet.apply` takes the same 2 inputs and the stored sign-in state (`Sources/NetworkAdapters/ClientTailnet.swift`).
- The Client store applies that command after each change of presence or switch (`enqueueTailnetPolicy` in `apps/ClientApple/State/WorkspaceStore+Tailnet.swift`).

## Prices in StoreKit

- The yearly and one-time product IDs do not change (`StoreKitProductID` in `StoreKitEntitlementAdapter.swift`).
- The test file `apps/ClientAppleTests/Resources/Vetro.storekit` sells the yearly product at 15.99 and the one-time product at 39.99.
- The product load gives `StoreProductLoad.loaded` with the products and the storefront code, or `StoreProductLoad.failed` (`apps/ClientApple/Billing/StoreKitBillingClient.swift`). The Client makes up no price.
- A failed load shows 0 buy rows, no country line, and one line that prices are not available, with a retry. A partial load shows only its loaded rows.
- The Client has no Tunnels plan, product ID or purchase path.

## Payment page

- `PersonalUpgradePlanRow.rows(for:)` takes the title and the price of each row from its loaded product (`apps/ClientApple/UI/PersonalUpgradeSheetView.swift`).
- The page has one headline, and it names no limit (`PersonalUpgradeCopy.headline` in `apps/ClientApple/Billing/StoreKitUpgradeCopy.swift`).
- `PersonalUpgradeCopy.appStoreVisibleStrings` holds 0 old prices, 0 Tunnels strings and 0 self-build links.
- Below the price rows, the sheet names the App Store country of its prices (`PersonalUpgradeCopy.appStoreCountryLine`).
- That line reads "App Store country or region: `<country>`". With no storefront, or with an unknown country code, the sheet shows no line.
- The Client reads the storefront country code when it loads the products (`storefrontCountryCode` in `apps/ClientApple/Billing/StoreKitBillingClient.swift`).

## Renew on the lobby card

- `reachHost` gives `renew` for `signedOut(.keyExpired)` and for `awaitingLogin` with the `keyExpired` reason (`Sources/TransportCore/TailnetReach.swift`).
- `reachHost` gives `signIn` for `stopped` and for `signedOut(.notSignedIn)`. It gives `finishSignIn` for `awaitingLogin` with the `notSignedIn` reason.
- The lobby card and the Tailscale page read the same renew words from `TailnetReachSummary.renew` (`apps/ClientApple/State/TailnetReachSummary.swift`).
- For an expired key, the Host row shows "Expired". The card line says "Renew sign-in to keep remote access. This device keeps its name and its pairings."
- The card button is Renew Sign-In. It runs `renewTailnetSignIn` on the same node state (`apps/ClientApple/UI/TailnetJoinCardView.swift`).

## Website and docs

- The website shows Free with 1 Mac at home or over Tailscale, and Personal at $15.99 a year or $39.99 once (`apps/website/src/lib/`).
- The JSON-LD offers give the prices 0, 15.99 and 39.99 in US dollars (`apps/website/src/lib/json-ld.ts`).
- The website shows no Tunnels price. It keeps the line "A hosted relay from Comonad is planned for later".
- `docs/self-building.md` names the Tunnels plan and no older plan name.

## Acceptance criteria

- For a Free allowance, `routeAccess` passes the local network route of each Host, the tailnet route of the included Host only, and 0 Cloudflare routes. On Personal and self-built, it passes each route [criterion:FREE-ROUTE-1].
- The Client node stops in the background, with the switch off and with no sign-in [criterion:FREE-TAILNET-1].
- A StoreKit test session on `Vetro.storekit` returns 2 products at 15.99 a year and 39.99 once, with the same 2 product IDs [criterion:PRICE-1].
- With the 2 products loaded, the upgrade sheet rows show $15.99 a year and $39.99 once. Each row takes its price from its loaded product. A failed load shows 0 buy rows [criterion:PRICE-2].
- A storefront of GB gives the country line for the United Kingdom. No storefront gives no country line [criterion:STOREFRONT-1].
- `reachHost` gives the renew state for an expired key and the sign-in state for a node that never signed in. The lobby card for an expired key names Renew [criterion:RENEW-1].

## Controls

| Criterion | Control | Test file | Test |
|---|---|---|---|
| FREE-ROUTE-1 | `free-route-access` | `Tests/TransportCoreTests/RouteAccessTests.swift` | "Free passes LAN and included Host tailnet only. Personal and self-built pass all" |
| FREE-TAILNET-1 | `tn-client-node-gate` | `Tests/NetworkAdaptersTests/ClientTailnetTests.swift` | "Background, switch off or no sign-in opens 0 node sockets" |
| PRICE-1 | `upgrade-sheet-prices` | `apps/ClientAppleTests/ClientTierAndGroupsTests+UpgradeSheet.swift` | "The sheet rows show $15.99 a year and $39.99 once from the 2 loaded products" |
| PRICE-2 | `upgrade-sheet-prices` | `apps/ClientAppleTests/ClientTierAndGroupsTests+UpgradeSheet.swift` | "The sheet rows show $15.99 a year and $39.99 once from the 2 loaded products" |
| PRICE-2 | `price-load-failure` | `apps/ClientAppleTests/ClientTierAndGroupsTests+UpgradeSheet.swift` | "A failed load shows no buy row or country line, and a partial load only its rows" |
| STOREFRONT-1 | `storefront-line` | `apps/ClientAppleTests/ClientTierAndGroupsTests+UpgradeSheet.swift` | "A storefront code gives its country line, and no known storefront gives none" |
| RENEW-1 | `renew-expired-key` | `Tests/TransportCoreTests/TailnetReachTests.swift` | "An expired key gives Renew, and a node that never signed in gives Sign in" |

These tests also guard the criteria, with no marker:

- STOREFRONT-1: "A GBR test storefront reaches the upgrade sheet as the United Kingdom line" in `ClientTierAndGroupsTests+UpgradeSheet.swift`.
- RENEW-1: "Each reach case gives one Host row word, one reach line and one action" in `apps/ClientAppleTests/TailnetPageMappingTests.swift`.

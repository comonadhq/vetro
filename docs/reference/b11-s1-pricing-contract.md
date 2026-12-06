# B11/S1 Free Tailnet Route and Pricing Contract

This document gives the facts of the B11/S1 code, each with its file.
It maps the criteria of B11/S1 to automated controls.
ADR 0010 records the limits and prices that this code applies.
The B10/S2 contract in `docs/reference/b10-s2-remote-setup-contract.md` gives the facts of node loss, Sign Out and Renew on the Host.

## Route check for each Host

- `routeAccess` decides one route for one Host allowance (`Sources/TransportCore/RouteAccess.swift`). It is a pure function with no I/O.
- `HostAllowance` has 3 cases: `free(.included)` or `free(.extra)`, `personal` and `selfBuilt`.
- A local network route gives `allowed` on each allowance.
- A tailnet route gives `allowed` on `personal`, on `selfBuilt` and on `free(.included)`. On `free(.extra)` it gives `needsPersonal(.extraHost)`.
- A Named or Quick Cloudflare Tunnel route gives `allowed` on `personal` and `selfBuilt`. On Free it gives `needsPersonal(.cloudflareTunnel)`.
- On Free, the included Host is the earliest paired Host. A tie on the pairing time goes to the lower public key (`includedHost` in `apps/ClientApple/Billing/StoreKitEntitlementAdapter.swift`).
- With no paired Host, the Host of a new pairing payload is the included Host (`hostAllowance(forHostPublicKeyHex:in:)` in the same file).
- An extra Host on Free shows as read-only. The included Host keeps full control (`accessLevel(for:in:)`).
- `canUseBYORemote`, `canUseRemoteRoutes` and `TailnetClientTier` have 0 uses.

## Client Tailnet Node on Free

- `clientNodeCommand` reads only the app presence and the Remote access switch (`Sources/TransportCore/TailnetNodeState.swift`). The tier is not an input.
- The command is `run` in the foreground with Remote access on. It is `stop` in the background and with Remote access off, on each tier.
- `ClientTailnet.apply` takes the same 2 inputs and the stored sign-in state (`Sources/NetworkAdapters/ClientTailnet.swift`).
- The Client store applies that command after each change of presence, switch or entitlement (`enqueueTailnetPolicy` in `apps/ClientApple/State/WorkspaceStore+Tailnet.swift`).

## Remote dials and pairing dials

- The route dialer asks `routeAccess` for each route before it resolves, probes and dials that route (`apps/ClientApple/State/ClientRouteDialer.swift`).
- A denied route gives a `RouteDenial` and starts 0 transports. With no route left, the dial result carries that denial.
- `PairingExecutionContext` gives the Host allowance of the payload Host to the pairing adapter (`apps/ClientApple/Security/ClientKeychainStore.swift`).
- `QRScannerAdapter` and its Dual-WSS extension check `routeAccess` before each pairing dial (`apps/ClientApple/Pairing/QRScannerAdapter.swift` and `QRScannerAdapter+DualWSS.swift`).
- A denied pairing dial fails as `ClientPairingError.routeNeedsPersonal` with its denial (`apps/ClientApple/Pairing/ClientPairingError.swift`).
- Each denial opens the upgrade sheet with the prompt for that denial (`presentRouteDenial` in `apps/ClientApple/State/WorkspaceStore+Policy.swift`).
- Connection Check probes the tailnet route of the included Host on Free (`Sources/NetworkAdapters/ConnectionCheckEngine.swift`).

## Lapse to Free

- After each new entitlement snapshot, the Client examines the route of the active Session again (`reconcileActiveHostAccessPolicy` in `WorkspaceStore+Policy.swift`).
- A tailnet Session to the included Host stays after a lapse to Free.
- A Session to an extra Host over a remote route ends, and the upgrade sheet opens. Each Pairing stays.
- A failover that reconnects on a denied route starts a new failover, which skips the denied route (`handleRemoteEntitlementDowngradeDuringFailover` in `apps/ClientApple/State/WorkspaceStore+Failover.swift`).

## Prices in StoreKit

- The yearly and one-time product IDs do not change (`StoreKitProductID` in `StoreKitEntitlementAdapter.swift`).
- The test file `apps/ClientAppleTests/Resources/Vetro.storekit` sells the yearly product at 15.99 and the one-time product at 39.99.
- The product load gives `StoreProductLoad.loaded` with the products and the storefront code, or `StoreProductLoad.failed` (`apps/ClientApple/Billing/StoreKitBillingClient.swift`). The Client makes up no price.
- A failed load shows 0 buy rows, no country line, and one line that prices are not available, with a retry. A partial load shows only its loaded rows.
- `canUseManagedRelay` stays false. The Client has no Tunnels tier, product ID or purchase path.

## Upgrade sheet and prompts

- `PersonalUpgradePlanRow.rows(for:)` takes the title and the price of each row from its loaded product (`apps/ClientApple/UI/PersonalUpgradeSheetView.swift`).
- The extra-Host prompt starts with "Free includes 1 Mac on the local network or Tailscale." (`UpgradePromptReason` in `StoreKitEntitlementAdapter.swift`).
- The Cloudflare prompt names the own Cloudflare Tunnel of the user and Vetro Personal.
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

## Formal model

- `formal/TailscaleTransportSafety.tla` models an included Host and an extra Host.
- `NodeRunsOnlyInForeground` replaces `FreeNeverRunsNode`. The Client node runs only in the foreground, on each tier.
- `FreeTailnetReachesOnlyIncludedHost` replaces `FreeTierNeverDialsOrHoldsTailscale`. A live tailnet Session of a Free Client reaches only the included Host.
- The dial gate `TailnetRouteAllowed` passes each Host on Personal and only the included Host on Free.
- A lapse to Free keeps the node and a Session to the included Host. It ends a Session to the extra Host and stops a dial to it.

## Acceptance criteria

- On Free, `routeAccess` passes the local network route of each Host, the tailnet route of the included Host only, and 0 Cloudflare routes. On Personal and self-built, it passes each route [criterion:FREE-ROUTE-1].
- The route rule applies before each pairing dial and each Session dial. A tailnet dial to an extra Host, and each Cloudflare dial on Free, start 0 transports and open the upgrade sheet. The Client node stops in the background on each tier [criterion:FREE-TAILNET-1].
- A StoreKit test session on `Vetro.storekit` returns 2 products at 15.99 a year and 39.99 once, with the same 2 product IDs [criterion:PRICE-1].
- With the 2 products loaded, the upgrade sheet rows show $15.99 a year and $39.99 once. Each row takes its price from its loaded product. A failed load shows 0 buy rows [criterion:PRICE-2].
- A storefront of GB gives the country line for the United Kingdom. No storefront gives no country line [criterion:STOREFRONT-1].
- `reachHost` gives the renew state for an expired key and the sign-in state for a node that never signed in. The lobby card for an expired key names Renew [criterion:RENEW-1].

## Controls

| Criterion | Control | Test file | Test |
|---|---|---|---|
| FREE-ROUTE-1 | `free-route-access` | `Tests/TransportCoreTests/RouteAccessTests.swift` | "Free passes LAN and included Host tailnet only. Personal and self-built pass all" |
| FREE-TAILNET-1 | `client-tailscale-tier-gate` | `apps/ClientAppleTests/ClientTailscaleTests+FreeTailnet.swift` | "Free extra-Host tailnet dials and pairing start 0 transports" |
| FREE-TAILNET-1 | `tn-client-node-gate` | `Tests/NetworkAdaptersTests/ClientTailnetTests.swift` | "Background, switch off or no sign-in opens 0 node sockets" |
| PRICE-1 | `storekit-prices` | `apps/ClientAppleTests/ClientTierAndGroupsTests+StoreKitPrices.swift` | "StoreKit sells Personal at 15.99 a year and 39.99 once with the same 2 product IDs" |
| PRICE-2 | `upgrade-sheet-prices` | `apps/ClientAppleTests/ClientTierAndGroupsTests+UpgradeSheet.swift` | "The sheet rows show $15.99 a year and $39.99 once from the 2 loaded products" |
| PRICE-2 | `price-load-failure` | `apps/ClientAppleTests/ClientTierAndGroupsTests+UpgradeSheet.swift` | "A failed load shows no buy row or country line, and a partial load only its rows" |
| STOREFRONT-1 | `storefront-line` | `apps/ClientAppleTests/ClientTierAndGroupsTests+UpgradeSheet.swift` | "A storefront code gives its country line, and no known storefront gives none" |
| RENEW-1 | `renew-expired-key` | `Tests/TransportCoreTests/TailnetReachTests.swift` | "An expired key gives Renew, and a node that never signed in gives Sign in" |

These tests also guard the criteria, with no marker:

- FREE-TAILNET-1: "A Free Client pairs its first Host over a tailnet route and dials it over the tailnet", and the 2 lapse tests of `ClientTailscaleTests+FreeTailnet.swift`.
- FREE-TAILNET-1: "A Free Cloudflare dial or pairing dial to the included Host starts 0 transports and opens the upgrade sheet" in `apps/ClientAppleTests/ClientCloudflareTests.swift`.
- STOREFRONT-1: "A GBR test storefront reaches the upgrade sheet as the United Kingdom line" in `ClientTierAndGroupsTests+UpgradeSheet.swift`.
- RENEW-1: "Each reach case gives one Host row word, one reach line and one action" in `apps/ClientAppleTests/TailnetPageMappingTests.swift`.

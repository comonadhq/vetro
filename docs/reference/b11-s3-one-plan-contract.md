# B11/S3 One Plan Contract

This document gives the rule that opens each function of the Client (`#267`). `docs/reference/b11-s3-payment-page-contract.md` gives the facts of the payment page.
ADR 0014 records the plan, its price and the trial. `docs/plans/vetro-v1/B11.md` holds the decisions D18 to D20.

## The rule

- `planAccess` takes the Entitlement Mode, the plan and the time. It gives `open` or `needsPlan` (`apps/ClientApple/Billing/StoreKitEntitlementAdapter.swift`).
- A self-build is always open. A one-time purchase is open. A yearly plan is open until its end.
- A trial is a yearly plan with an end date, so it has no case of its own.
- The Client asks the App Store again before each refusal (`hasPlanToStart` in `apps/ClientApple/State/WorkspaceStore+Policy.swift`). So an old answer never refuses a person who paid.
- An open plan and a self-build ask nothing, so a start does not wait.
- A tap claims its connection before it asks. The lobby shows the Mac with a Cancel button. A lock, a removal of the Mac, Cancel or a newer start stops it. A stopped start opens no page.
- The rule never waits for a Tailscale step.
- The end of a caller does not end its App Store read, because StoreKit then gives an empty list.
- Each App Store read has a number. A slow old answer never replaces the answer of a later read.

## What needs a plan

| Start | With no plan |
|---|---|
| A tap on a Mac, a chosen route, a widget, Siri or the Connect control | 0 dials, and the payment page opens |
| An automatic reconnect | 0 probes, and the payment page opens |
| Lock, Sleep and Wake with no Session | 0 packets, and the payment page opens |
| Lock, Sleep and Wake from Siri with no open app | 0 packets, and Siri names the plan |
| Unlock, file send, menus, cleanup and input in a Session | There is no Session |

- The payment page closes each other sheet of the main screen first (`openPlanPage`).
- A refusal by the plan shows no error text, because the page tells the next step.
- A build that cannot send a wake packet says so first, because a plan does not change that.
- A refusal during a pairing opens no page, so the code stays on the screen.

## What needs no plan

- Pairing on each route, Connection Check, Device Groups, the sign-in to Tailscale and Cloudflare, and Remove Mac.
- A widget for a Device Group with 2 or more Macs shows the group and starts nothing.
- The Tailscale node runs in the foreground with no plan.

## The end of a plan

- When the plan ends, the Client releases the held keys and ends the Session. It opens the payment page and shows no error.
- It drops a care request that waits, and it closes an open unlock prompt. The Mac gets no approval.
- It stops a dial and a reconnect. A connection that arrives later is closed.
- A reconnect that waits for a network asks when the network returns.
- At the end date, the Client asks the App Store before it ends the Session. The input is off in that time, and the picture stays.
- A power action that passed the question before the end can still go out. The next one gets a refusal.
- Each Pairing stays. The person can remove a Mac.
- A pairing that runs goes on, and its code stays on the screen.
- The Client learns the end from a timer at the end date, from the App Store and at each return to the app.

## Payments

- A plan is open while the App Store lists it (`LiveStoreKitBillingClient`). The list also holds a plan in the Billing Grace Period. After the paid date, the Client reads the list again each minute. It reads one minute early, so the input stays on during the answer.
- At a renewal the list can be empty for a moment. So a yearly plan stays open for 60 seconds after its paid date. The Client reads the last payment before the list, because both change at the same moment.
- For a yearly payment outside that list, the Client asks the App Store for the state. The plan opens only when the state is subscribed or in the grace period.
- So a refund closes the plan, and a clock that a person sets back does not open an ended trial.

## Limits

- No route has a limit of its own. The packages know no plan, so a start path that forgets the question has no second check.
- When the App Store gives no answer, a tap waits. Nobody measured this time on a device.
- After a failed payment, the local test store of Xcode 27.3 moves the paid date one time. The one of Xcode 27.2 does not. So no live test shows the grace period.
- StoreKit can report the new paid date up to 2 seconds late. So the test looks at the last paid date that StoreKit reports when the plan ends.
- That test needs 6 seconds, so only the full run has it. The quick run buys a plan with a first day 400 days ago. The test store then gives the renewals or the end at once.
- Nobody held a Session open over a renewal in the sandbox yet.

## Formal model

- `ClientSecurityAndBillingSafety` holds that no Session and no power command starts with no plan. Pairing and removal are always possible.
- `TailscaleTransportSafety` and `TransportFailoverSafety` hold the same rule for a Tailscale Session and for a reconnect. `scripts/verify-plan-tla.sh` runs both with 4 planted faults.
- These two models have no pairing dial. A pairing dial needs no plan.

## Acceptance criteria

- Given a mode, a plan and a time, then `planAccess` gives one answer. A yearly plan is closed at its end [criterion:PLAN-1].
- Given no plan, then each start path starts 0 transports and opens the payment page. With a plan, it starts its one action [criterion:PLAN-2].
- Given no plan, then a person pairs a Mac on each route and runs Connection Check [criterion:PLAN-3].
- Given taps before the first App Store answer, then they wait and 1 connection starts [criterion:PLAN-4].
- Given the end of a plan, then the Session ends, a held key is released and each Pairing stays [criterion:PLAN-5].
- Given a yearly plan, then it is open while the App Store lists it and for 60 seconds after its paid date [criterion:PLAN-6].
- Given no open app, then Siri sends nothing and names the plan [criterion:PLAN-7].
- Given a self-build, then each start path works with 0 App Store calls [criterion:PLAN-8].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| PLAN-1 | `client-plan-access-rule` | `apps/ClientAppleTests/ClientPlanAccessTests.swift` |
| PLAN-2 | `client-plan-access` | `apps/ClientAppleTests/ClientPlanAccessTests.swift` |
| PLAN-3 | `client-no-plan-pairing` | `apps/ClientAppleTests/ClientPlanAccessTests.swift` |
| PLAN-3 | `client-cf-auth-and-wss` | `apps/ClientAppleTests/ClientCloudflareTests.swift` |
| PLAN-4 | `client-plan-cold-start` | `apps/ClientAppleTests/ClientPlanAccessTests.swift` |
| PLAN-5 | `client-plan-lapse` | `apps/ClientAppleTests/ClientTierAndGroupsTests.swift` |
| PLAN-5 | `unlock-plan-ends` | `apps/ClientAppleTests/ClientBiometricUnlockOwnerTests.swift` |
| PLAN-6 | `client-plan-grace`, `client-plan-renewal` | `apps/ClientAppleTests/ClientTierAndGroupsTests+StoreKitSession.swift` |
| PLAN-7 | `client-plan-fallback` | `apps/ClientAppleTests/ClientPlanAccessTests.swift` |
| PLAN-8 | `client-self-build-access` | `apps/ClientAppleTests/ClientPlanAccessTests.swift` |

These tests also guard the criteria, with no marker:

- PLAN-4: a lock, a removal of the Mac, a newer start, Cancel and a pairing during the App Store answer (`ClientPlanAccessTests+Waiting.swift`).
- PLAN-5: a plan that ends in the background, during a dial, before the Mac answers and with no network (`ClientPlanAccessTests.swift` and `WorkspaceStoreLifecycleTests.swift`).
- PLAN-6: "The store keeps a yearly plan open after each paid date, and ends it after the last one" (`ClientTierAndGroupsTests+StoreKitSession.swift`).

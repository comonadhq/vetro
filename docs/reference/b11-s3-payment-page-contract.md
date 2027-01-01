# B11/S3 Payment Page Contract

This document gives the facts of the payment page of the Client (`#267`).
ADR 0014 records the plan, its price and the trial. `docs/reference/b11-s3-one-plan-contract.md` gives the rule that opens the page.

## What the page shows

- `PaymentPageState` takes the answer of the App Store, the facts of the plan and the time. It gives one state (`apps/ClientApple/UI/PaymentPageState.swift`).
- With no plan, the page shows both products and selects the yearly one.
- `PlanPageIntro` gives the first lines of the page (`apps/ClientApple/State/MacAfterPlan.swift`). For a Mac with no Session yet, the page first says that the Mac is paired. For another Mac, it says that one step is left. With no Mac, it says what the plan gives. After the end of a plan, a Mac with an earlier Session keeps the line of the plan. A failed payment always keeps it.
- For a new Mac, one line says that the Mac opens right away after the purchase. While a purchase waits for approval, this line says that the Mac opens after the approval.
- For a new Mac, the page asks the Mac one time. After an answer, it shows the time of the answer and the picture of the way. Before the answer and with no answer, it shows neither of them, and the line about the pairing stays.
- In the free days or in a paid year, it shows only the one-time purchase.
- After a one-time purchase, a subscription can still renew. Then the page shows no price and one Cancel Subscription button.
- When the App Store could not take a payment, the page shows no price and one Manage Subscription button. A second subscription does not help there.
- Each full price uses the largest text of the page. The free days use a smaller text.
- One sentence above the button gives the amount, the first payment date and the 24-hour rule of Apple.
- Below the prices, a summary names each product on offer, the free days, the renewal and the refunds. It names the way to cancel when a subscription is on offer or renews. It links `/terms#cancel` and the refund page of Apple (`apps/ClientApple/Billing/PlanDisclosureCopy.swift`).
- In the App Store of the UK, the summary gives 5 more facts while the yearly subscription is on offer. The first 2 facts are the price for one month with the least amount, and the notice of a new price. The other 3 are the last time to cancel, the reminders of Apple, and the 14 days to withdraw. The facts about the subscription stand together, and the button stands below them at each text size. The sentence about the reminders is correct only for 7 free days or less. The UK rules for subscriptions ask for them since 1 January 2027. Section 5 of the Terms has the details.
- The main button names the exact purchase. A tap on a price row buys nothing.
- On an iPhone on its side, the prices stand beside the text, and one low bar holds the sentence and the button.
- At the largest text sizes, the prices come first and nothing stays fixed at the bottom.
- The names, the prices and the free days come from the App Store. The Client calculates only the price for one month, as the yearly price divided by 12. The Client makes up no value, so the owner can change each one with no new build.

## The first payment date

- Before a purchase, StoreKit gives no date. The Client adds the free days to the present time in the calendar of the person.
- After a purchase, the Client shows the end date of the transaction.
- The free days show only when the App Store says that this person can still get them.

## Failures

`StoreFailure` has 5 cases, and each text gives one next step (`apps/ClientApple/Billing/StoreKitBillingClient.swift`).

| Case | Cause |
|---|---|
| `offline` | The device has no network |
| `noAnswer` | Each other error of the App Store |
| `purchasesOff` | Purchases are off on the device |
| `notForSale` | The App Store has no product for this country |
| `unverified` | The App Store cannot confirm the purchase |

- When a person closes a dialog of the App Store, the page shows no text.
- A failure of a purchase and the result of a restore stand in the bar above the button. At the largest text sizes, there is no bar, so a restore result stands above its own button. VoiceOver speaks each of them.
- App Lock can close the page during a dialog of the App Store. The page comes back with its result, but not after the person closed the dialog.
- A restore that finds no new purchase says so, also with an open plan or after the end of a plan.
- A purchase that waits for approval keeps the rows in use, because the App Store sends no message after a refusal. The Client remembers each product that waits, so the free days do not hide a one-time purchase that waits.

## After a purchase

- The verified purchase opens the plan at once. The Client keeps it until the App Store lists it.
- The page closes. The Mac that needed the plan opens by itself (`WorkspaceStore.openMacAfterPlan()`). The person taps nothing. After Use This Way Now, the Mac opens on the way that the person chose.
- The Client keeps the wish for this Mac when a connection stops because of the plan. This is so for a new connection, and also for an open Session, a dial and a reconnection at the end of a plan. The change of the plan starts the Mac. So a restore, a purchase on another device and an approval by a parent open it too.
- The wish ends when the person closes the page, opens another Mac, or removes the Mac. It also ends when another sheet takes the place of the page, or when a page is open at the moment when the plan opens. It also ends at App Lock. A purchase that waits for approval keeps the wish after the person closes the page. It does not keep the wish after another sheet took the place of the page, or after the app closes.
- After a one-time purchase, the Client reads the subscription. If it still renews, the Client opens the subscription page of the App Store one time (D20). The payment page stays open behind it, also after App Lock closed it.
- An approval can open a one-time purchase later, also while the app is closed. Then the payment page opens at the next read of the plan and names the subscription. It does this until the person closes the page or opens the subscription page, and then again only for the next renewal date.
- This page waits for the end of a pairing, because the code must stay on the screen.
- With no answer about the renewal, the Client treats the subscription as one that renews. A page that nobody needs costs one tap, and a missed one costs a second payment.
- The page closes when the subscription stops.

## Plan in Settings

- `PlanDetails` gives the plan word and one line with its date (`apps/ClientApple/Billing/PlanDetails.swift`).
- A subscription that renews, or whose payment failed, has the row Cancel Subscription. A cancelled one has Manage Subscription.
- No start path reads `PlanDetails`. A start never waits for the renewal information.
- After a failed payment, the text never says that the person pays nothing. Only a cancelled trial says this.
- A self-build shows its own row and no price, and it asks the App Store nothing.

## Limits

- An approval can come while the app is in the background. The Mac then opens at the return to the app.
- Nobody bought the plan in the sandbox with this page yet.
- After a restart of the app, the Client does not know that a purchase waits. The approval itself still works.
- The first payment date before a purchase can differ by one day from the App Store near midnight.
- No native speaker read the 8 translations.
- Apple does not say when the call for the subscription page returns. So the Client also listens for a change of the subscription.

## Acceptance criteria

- Given a plan and an answer of the App Store, then the page shows one state with the correct products [criterion:PAGE-1].
- Given a page, then both full prices are its largest texts [criterion:PAGE-6].
- Given a product, then the button and the sentence name its amount, its first payment date and its terms [criterion:PAGE-2].
- Given a first yearly purchase, then it starts 3 free days, and the next offer has none [criterion:PAGE-3].
- Given a one-time purchase and a subscription that renews, then the payment page stays and names the subscription one time. After an own purchase, the subscription page opens too [criterion:PAGE-4].
- Given an error or a restore, then the page names one result with a next step. A page that opens again starts with no old result [criterion:PAGE-5].
- Given a Mac that needs the plan, when a purchase, a restore or an approval opens the plan, then this Mac opens with 0 taps. A wish that ended opens 0 Macs [criterion:PAGE-7].
- Given a new Mac and no failed payment, then the page first says that the Mac is paired. The prices stay the largest texts [criterion:PAGE-8].
- Given a plan, then the summary says only what this person can buy and cancel. It names the button to cancel that Settings shows in each language. In the App Store of the UK, a yearly offer also gives the 5 UK facts [criterion:PAGE-9].

## Controls

| Criterion | Control | Test file |
|---|---|---|
| PAGE-1 | `payment-page-states` | `apps/ClientAppleTests/PaymentPageTests.swift` |
| PAGE-1 | `plan-details` | `apps/ClientAppleTests/PaymentPageTests.swift` |
| PAGE-2 | `payment-charge` | `apps/ClientAppleTests/PaymentPageTests.swift` |
| PAGE-3 | `client-trial-store` | `apps/ClientAppleTests/ClientTierAndGroupsTests+Payment.swift` |
| PAGE-4 | `client-once-cancels-trial` | `apps/ClientAppleTests/ClientTierAndGroupsTests+Payment.swift` |
| PAGE-4 | `client-late-approval` | `apps/ClientAppleTests/ClientTierAndGroupsTests+Payment.swift` |
| PAGE-5 | `payment-failures` | `apps/ClientAppleTests/PaymentPageTests.swift` |
| PAGE-5 | `client-restore-results`, `plan-page-old-result` | `apps/ClientAppleTests/ClientTierAndGroupsTests+Payment.swift` |
| PAGE-6 | `payment-price-size` | `apps/ClientAppleTests/PaymentPageLayoutTests.swift` |
| PAGE-7 | `plan-opens-mac`, `plan-keeps-way`, `plan-renewed-mac`, `plan-wish-ends`, `plan-mac-after-page` | `apps/ClientAppleTests/MacAfterPlanTests.swift` |
| PAGE-8 | `plan-page-intro`, `plan-page-silent`, `plan-page-pending` | `apps/ClientAppleTests/MacAfterPlanTests.swift` |
| PAGE-9 | `client-plan-summary`, `client-plan-uk` | `apps/ClientAppleTests/PlanSummaryTests.swift` |
| PAGE-9 | `client-plan-cancel` | `apps/ClientAppleTests/ClientTierAndGroupsTests+Payment.swift` |

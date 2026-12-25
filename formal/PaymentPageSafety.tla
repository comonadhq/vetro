------------------------- MODULE PaymentPageSafety -------------------------
EXTENDS Integers

Plans == {"none", "yearly", "once"}
Pages == {"closed", "offers", "fixPayment", "cancel"}
Steps == {"idle", "bought", "approved", "openStore"}

VARIABLES
    plan,
    renews,
    waits,
    page,
    step,
    openings,
    ownPurchases,
    isWarned

vars == <<plan, renews, waits, page, step, openings, ownPurchases, isWarned>>

TypeOK ==
    /\ plan \in Plans
    /\ renews \in BOOLEAN
    /\ waits \in BOOLEAN
    /\ page \in Pages
    /\ step \in Steps
    /\ openings \in 0..2
    /\ ownPurchases \in 0..1
    /\ isWarned \in BOOLEAN

Init ==
    /\ plan \in {"none", "yearly"}
    /\ renews \in BOOLEAN
    /\ waits = FALSE
    /\ page = "closed"
    /\ step = "idle"
    /\ openings = 0
    /\ ownPurchases = 0
    /\ isWarned = FALSE

SellsYearly == plan = "none"

OpenPage ==
    /\ page = "closed"
    /\ step = "idle"
    /\ plan # "once"
    /\ page' = IF plan = "none" /\ renews THEN "fixPayment" ELSE "offers"
    /\ UNCHANGED <<plan, renews, waits, step, openings, ownPurchases, isWarned>>

ClosePage ==
    /\ page # "closed"
    /\ step = "idle"
    /\ page' = "closed"
    /\ UNCHANGED <<plan, renews, waits, step, openings, ownPurchases, isWarned>>

BuyYearly ==
    /\ page = "offers"
    /\ step = "idle"
    /\ SellsYearly
    /\ plan' = "yearly"
    /\ renews' = TRUE
    /\ step' = "bought"
    /\ UNCHANGED <<waits, page, openings, ownPurchases, isWarned>>

BuyOnce ==
    /\ page = "offers"
    /\ step = "idle"
    /\ plan' = "once"
    /\ waits' = FALSE
    /\ ownPurchases' = ownPurchases + 1
    /\ step' = "bought"
    /\ UNCHANGED <<renews, page, openings, isWarned>>

ReadSubscriptionAfterPurchase ==
    /\ step = "bought"
    /\ IF plan = "once" /\ renews
       THEN /\ page' = "cancel"
            /\ isWarned' = TRUE
            /\ step' = "openStore"
       ELSE /\ page' = "closed"
            /\ isWarned' = isWarned
            /\ step' = "idle"
    /\ UNCHANGED <<plan, renews, waits, openings, ownPurchases>>

OpenSubscriptionPage ==
    /\ step = "openStore"
    /\ openings < 2
    /\ openings' = openings + 1
    /\ step' = "idle"
    /\ UNCHANGED <<plan, renews, waits, page, ownPurchases, isWarned>>

WaitForApproval ==
    /\ page = "offers"
    /\ step = "idle"
    /\ ~waits
    /\ waits' = TRUE
    /\ UNCHANGED <<plan, renews, page, step, openings, ownPurchases, isWarned>>

ApproveOneTimePurchase ==
    /\ waits
    /\ step = "idle"
    /\ plan' = "once"
    /\ waits' = FALSE
    /\ step' = "approved"
    /\ UNCHANGED <<renews, page, openings, ownPurchases, isWarned>>

ReadSubscriptionAfterApproval ==
    /\ step = "approved"
    /\ page' = IF renews THEN "cancel" ELSE "closed"
    /\ isWarned' = (isWarned \/ renews)
    /\ step' = "idle"
    /\ UNCHANGED <<plan, renews, waits, openings, ownPurchases>>

StopRenewal ==
    /\ renews
    /\ step = "idle"
    /\ renews' = FALSE
    /\ page' = CASE page = "cancel" -> "closed"
                 [] page = "fixPayment" -> "offers"
                 [] OTHER -> page
    /\ UNCHANGED <<plan, waits, step, openings, ownPurchases, isWarned>>

EndYearlyPlan ==
    /\ plan = "yearly"
    /\ step = "idle"
    /\ plan' = "none"
    /\ page' = IF renews THEN "fixPayment" ELSE "offers"
    /\ UNCHANGED <<renews, waits, step, openings, ownPurchases, isWarned>>

TakeFailedPayment ==
    /\ plan = "none"
    /\ renews
    /\ step = "idle"
    /\ plan' = "yearly"
    /\ page' = "closed"
    /\ UNCHANGED <<renews, waits, step, openings, ownPurchases, isWarned>>

UseThePlan ==
    /\ plan = "once"
    /\ page = "closed"
    /\ step = "idle"
    /\ UNCHANGED vars

Next ==
    \/ OpenPage
    \/ ClosePage
    \/ BuyYearly
    \/ BuyOnce
    \/ ReadSubscriptionAfterPurchase
    \/ OpenSubscriptionPage
    \/ WaitForApproval
    \/ ApproveOneTimePurchase
    \/ ReadSubscriptionAfterApproval
    \/ StopRenewal
    \/ EndYearlyPlan
    \/ TakeFailedPayment
    \/ UseThePlan

Spec ==
    /\ Init
    /\ [][Next]_vars
    /\ WF_vars(ReadSubscriptionAfterPurchase)
    /\ WF_vars(OpenSubscriptionPage)
    /\ WF_vars(ReadSubscriptionAfterApproval)

NoSilentSecondPayment ==
    (plan = "once" /\ renews /\ step = "idle") => isWarned

OneOpeningForEachPurchase ==
    openings <= ownPurchases

NoSecondSubscription ==
    (step = "idle" /\ page = "offers" /\ renews) => ~SellsYearly

NoPriceAfterAOneTimePurchase ==
    (plan = "once" /\ step = "idle") => page \in {"closed", "cancel"}

APurchaseEndsInAStillPage ==
    [](step # "idle" => <>(step = "idle"))

=============================================================================

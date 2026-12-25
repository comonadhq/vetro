---------------------------- MODULE SessionCard ----------------------------
EXTENDS Naturals

CONSTANT MaxNetworks

VARIABLES phone, card, target, app, networks, startedBy, mac, notice, session, silentEnd

phoneVars == <<phone, card, target, app, networks, startedBy>>
macVars == <<mac, notice, session, silentEnd>>
vars == <<phone, card, target, app, networks, startedBy, mac, notice, session, silentEnd>>

TypeOK ==
    /\ phone \in {"trying", "rest", "session"}
    /\ card \in BOOLEAN
    /\ target \in BOOLEAN
    /\ app \in {"front", "back"}
    /\ networks \in 0..MaxNetworks
    /\ startedBy \in {"loss", "card", "nothing"}
    /\ mac \in {"awake", "asleep"}
    /\ notice \in BOOLEAN
    /\ session \in {"none", "open", "refused"}
    /\ silentEnd \in BOOLEAN

Init ==
    /\ phone = "trying"
    /\ card = FALSE
    /\ target = TRUE
    /\ app = "front"
    /\ networks = 0
    /\ startedBy = "loss"
    /\ mac = "awake"
    /\ notice = FALSE
    /\ session = "none"
    /\ silentEnd = FALSE

GiveUp ==
    /\ phone = "trying"
    /\ phone' = "rest"
    /\ card' = TRUE
    /\ target' = (app = "front")
    /\ UNCHANGED <<app, networks, startedBy, macVars>>

Reconnect ==
    /\ phone = "trying"
    /\ phone' = "session"
    /\ target' = FALSE
    /\ UNCHANGED <<card, app, networks, startedBy, macVars>>

CloseTheCard ==
    /\ card
    /\ app = "front"
    /\ card' = FALSE
    /\ target' = FALSE
    /\ UNCHANGED <<phone, app, networks, startedBy, macVars>>

ShowAnotherMessage ==
    /\ card
    /\ card' = FALSE
    /\ UNCHANGED <<phone, target, app, networks, startedBy, macVars>>

HearTheMacAnswer ==
    /\ card
    /\ card' = FALSE
    /\ target' = FALSE
    /\ UNCHANGED <<phone, app, networks, startedBy, macVars>>

LeaveTheApp ==
    /\ app = "front"
    /\ app' = "back"
    /\ target' = (target /\ phone = "trying")
    /\ UNCHANGED <<phone, card, networks, startedBy, macVars>>

ReturnToTheApp ==
    /\ app = "back"
    /\ app' = "front"
    /\ UNCHANGED <<phone, card, target, networks, startedBy, macVars>>

ChangeTheNetwork ==
    /\ networks < MaxNetworks
    /\ networks' = networks + 1
    /\ phone = "rest"
    /\ target
    /\ IF card
          THEN /\ phone' = "trying"
               /\ startedBy' = "card"
               /\ card' = FALSE
               /\ UNCHANGED target
          ELSE /\ target' = FALSE
               /\ UNCHANGED <<phone, startedBy, card>>
    /\ UNCHANGED <<app, macVars>>

HearTheSleepNotice ==
    /\ mac = "awake"
    /\ ~notice
    /\ notice' = TRUE
    /\ session' = "none"
    /\ UNCHANGED <<mac, silentEnd, phoneVars>>

TakeANewSession ==
    /\ mac = "awake"
    /\ session # "open"
    /\ session' = IF notice THEN "refused" ELSE "open"
    /\ UNCHANGED <<mac, notice, silentEnd, phoneVars>>

FallAsleep ==
    /\ mac = "awake"
    /\ notice
    /\ mac' = "asleep"
    /\ silentEnd' = (silentEnd \/ session = "open")
    /\ session' = "none"
    /\ UNCHANGED <<notice, phoneVars>>

WakeUp ==
    /\ mac = "asleep"
    /\ mac' = "awake"
    /\ notice' = FALSE
    /\ UNCHANGED <<session, silentEnd, phoneVars>>

StayAwake ==
    /\ mac = "awake"
    /\ notice
    /\ notice' = FALSE
    /\ UNCHANGED <<mac, session, silentEnd, phoneVars>>

Next ==
    \/ GiveUp
    \/ Reconnect
    \/ CloseTheCard
    \/ ShowAnotherMessage
    \/ HearTheMacAnswer
    \/ LeaveTheApp
    \/ ReturnToTheApp
    \/ ChangeTheNetwork
    \/ HearTheSleepNotice
    \/ TakeANewSession
    \/ FallAsleep
    \/ WakeUp
    \/ StayAwake

Spec ==
    /\ Init
    /\ [][Next]_vars
    /\ WF_vars(WakeUp)
    /\ WF_vars(StayAwake)

TheCardDecidesTheNextTry == startedBy # "nothing"

NothingWaitsInTheBackground == app = "back" /\ phone = "rest" => ~target

ACardIsForAFailedTry == card => phone = "rest"

NoSessionEndsWithNoReason == ~silentEnd

NewSessionsReturn == notice ~> ~notice

=============================================================================

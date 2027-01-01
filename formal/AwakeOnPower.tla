---- MODULE AwakeOnPower ----

VARIABLES wanted, sharing, device, power, app, held, answered, offered

vars == <<wanted, sharing, device, power, app, held, answered, offered>>

Holds(w, s, d, p, a) == w /\ s /\ d /\ p /\ a

Init ==
    /\ wanted = FALSE
    /\ sharing = FALSE
    /\ device = FALSE
    /\ power \in BOOLEAN
    /\ app = TRUE
    /\ held = FALSE
    /\ answered = FALSE
    /\ offered = FALSE

Say(yes) ==
    /\ app
    /\ wanted' = yes
    /\ answered' = TRUE
    /\ held' = Holds(yes, sharing, device, power, app)
    /\ UNCHANGED <<sharing, device, power, app, offered>>

Offer ==
    /\ app
    /\ ~offered
    /\ ~answered
    /\ offered' = TRUE
    /\ UNCHANGED <<wanted, sharing, device, power, app, held, answered>>

ChangeSharing ==
    /\ app
    /\ sharing' = ~sharing
    /\ held' = Holds(wanted, sharing', device, power, app)
    /\ UNCHANGED <<wanted, device, power, app, answered, offered>>

ChangeDevice ==
    /\ app
    /\ device' = ~device
    /\ held' = Holds(wanted, sharing, device', power, app)
    /\ UNCHANGED <<wanted, sharing, power, app, answered, offered>>

ChangePower ==
    /\ power' = ~power
    /\ held' = Holds(wanted, sharing, device, power', app)
    /\ UNCHANGED <<wanted, sharing, device, app, answered, offered>>

EndOrOpenApp ==
    /\ app' = ~app
    /\ held' = Holds(wanted, sharing, device, power, app')
    /\ UNCHANGED <<wanted, sharing, device, power, answered, offered>>

Next ==
    \/ \E yes \in BOOLEAN : Say(yes)
    \/ Offer
    \/ ChangeSharing
    \/ ChangeDevice
    \/ ChangePower
    \/ EndOrOpenApp

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ wanted \in BOOLEAN
    /\ sharing \in BOOLEAN
    /\ device \in BOOLEAN
    /\ power \in BOOLEAN
    /\ app \in BOOLEAN
    /\ held \in BOOLEAN
    /\ answered \in BOOLEAN
    /\ offered \in BOOLEAN

NobodyStaysAwakeWithoutAYes == held => (wanted /\ answered)
NoHoldOnTheBattery == held => power
NoHoldForNobody == held => (sharing /\ device /\ app)
AYesHoldsWhenAllIsTrue == Holds(wanted, sharing, device, power, app) => held

====

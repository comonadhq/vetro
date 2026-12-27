------------------------- MODULE SimulatorFingers -------------------------
EXTENDS Sequences, Integers

CONSTANTS MaxWire, MaxChanges

VARIABLES front, seen, open, fingers, sent, wire, mac, option, wrongPress, changes

vars == <<front, seen, open, fingers, sent, wire, mac, option, wrongPress, changes>>

Fronts == {"other", "deviceHub", "olderApp"}
Touches == {"none", "one", "two"}

Ready(app) == app # "other"

TypeOK ==
    /\ front \in Fronts
    /\ seen \in Fronts
    /\ open \in BOOLEAN
    /\ fingers \in 0..2
    /\ sent \in Touches
    /\ wire \in Seq({"one", "two", "lift"})
    /\ mac \in Touches
    /\ option \in BOOLEAN
    /\ wrongPress \in BOOLEAN
    /\ changes \in 0..MaxChanges

Init ==
    /\ front \in Fronts
    /\ seen = "other"
    /\ open = TRUE
    /\ fingers = 0
    /\ sent = "none"
    /\ wire = <<>>
    /\ mac = "none"
    /\ option = FALSE
    /\ wrongPress = FALSE
    /\ changes = 0

ChangeFront ==
    /\ changes < MaxChanges
    /\ front' \in Fronts \ {front}
    /\ changes' = changes + 1
    /\ UNCHANGED <<seen, open, fingers, sent, wire, mac, option, wrongPress>>

PhoneLearns ==
    /\ seen # front
    /\ seen' = front
    /\ sent' = "none"
    /\ wire' = IF sent = "none" THEN wire ELSE Append(wire, "lift")
    /\ UNCHANGED <<front, open, fingers, mac, option, wrongPress, changes>>

Touch ==
    /\ fingers < 2
    /\ Len(wire) < MaxWire
    /\ fingers' = fingers + 1
    /\ IF open /\ Ready(seen) /\ (fingers = 0 \/ sent = "one")
       THEN /\ sent' = IF fingers = 0 THEN "one" ELSE "two"
            /\ wire' = Append(wire, sent')
       ELSE UNCHANGED <<sent, wire>>
    /\ UNCHANGED <<front, seen, open, mac, option, wrongPress, changes>>

LiftFingers ==
    /\ fingers > 0
    /\ fingers' = 0
    /\ sent' = "none"
    /\ wire' = IF sent = "none" THEN wire ELSE Append(wire, "lift")
    /\ UNCHANGED <<front, seen, open, mac, option, wrongPress, changes>>

DeliverLift ==
    /\ wire # <<>>
    /\ Head(wire) = "lift"
    /\ wire' = Tail(wire)
    /\ mac' = "none"
    /\ option' = FALSE
    /\ UNCHANGED <<front, seen, open, fingers, sent, wrongPress, changes>>

DeliverOne ==
    /\ wire # <<>>
    /\ Head(wire) = "one"
    /\ wire' = Tail(wire)
    /\ mac' = IF open THEN "one" ELSE mac
    /\ UNCHANGED <<front, seen, open, fingers, sent, option, wrongPress, changes>>

DeliverTwo ==
    /\ wire # <<>>
    /\ Head(wire) = "two"
    /\ wire' = Tail(wire)
    /\ IF open /\ Ready(front)
       THEN /\ mac' = "two"
            /\ option' = (front = "olderApp")
            /\ wrongPress' = (wrongPress \/ ~Ready(front))
       ELSE /\ mac' = "none"
            /\ option' = FALSE
            /\ UNCHANGED wrongPress
    /\ UNCHANGED <<front, seen, open, fingers, sent, changes>>

Block ==
    /\ open
    /\ changes < MaxChanges
    /\ open' = FALSE
    /\ mac' = "none"
    /\ option' = FALSE
    /\ sent' = "none"
    /\ wire' = IF sent = "none" THEN wire ELSE Append(wire, "lift")
    /\ changes' = changes + 1
    /\ UNCHANGED <<front, seen, fingers, wrongPress>>

Unblock ==
    /\ ~open
    /\ open' = TRUE
    /\ UNCHANGED <<front, seen, fingers, sent, wire, mac, option, wrongPress, changes>>

Next ==
    \/ ChangeFront
    \/ PhoneLearns
    \/ Touch
    \/ LiftFingers
    \/ DeliverLift
    \/ DeliverOne
    \/ DeliverTwo
    \/ Block
    \/ Unblock

Spec ==
    /\ Init
    /\ [][Next]_vars
    /\ WF_vars(DeliverLift)
    /\ WF_vars(DeliverOne)
    /\ WF_vars(DeliverTwo)
    /\ WF_vars(PhoneLearns)

OnlyTheSimulatorGetsTwoFingers == ~wrongPress

ABlockedMacHoldsNothing == ~open => mac = "none" /\ ~option

OptionNeedsTwoFingers == option => mac = "two"

NothingStaysDown == fingers = 0 /\ wire = <<>> => mac = "none"

EachLiftArrives == (fingers = 0) ~> (fingers > 0 \/ mac = "none")

=============================================================================

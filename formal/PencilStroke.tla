--------------------------- MODULE PencilStroke ---------------------------
EXTENDS Sequences, Integers

CONSTANTS MaxWire, MaxChanges

VARIABLES draws, phone, palm, wire, mac, open, dragsWithoutPress, palmMessages, changes

vars == <<draws, phone, palm, wire, mac, open, dragsWithoutPress, palmMessages, changes>>

Places == {"away", "near", "down"}
Messages == {"hover", "down", "move", "lift", "leave", "finger"}

HasRoom == Len(wire) < MaxWire

TypeOK ==
    /\ draws \in BOOLEAN
    /\ phone \in Places
    /\ palm \in BOOLEAN
    /\ wire \in Seq(Messages)
    /\ mac \in Places
    /\ open \in BOOLEAN
    /\ dragsWithoutPress \in BOOLEAN
    /\ palmMessages \in BOOLEAN
    /\ changes \in 0..MaxChanges

Init ==
    /\ draws \in BOOLEAN
    /\ phone = "away"
    /\ palm = FALSE
    /\ wire = <<>>
    /\ mac = "away"
    /\ open = TRUE
    /\ dragsWithoutPress = FALSE
    /\ palmMessages = FALSE
    /\ changes = 0

Hover ==
    /\ draws
    /\ phone # "down"
    /\ HasRoom
    /\ phone' = "near"
    /\ wire' = Append(wire, "hover")
    /\ UNCHANGED <<draws, palm, mac, open, dragsWithoutPress, palmMessages, changes>>

Land ==
    /\ draws
    /\ phone # "down"
    /\ HasRoom
    /\ phone' = "down"
    /\ wire' = Append(wire, "down")
    /\ UNCHANGED <<draws, palm, mac, open, dragsWithoutPress, palmMessages, changes>>

Move ==
    /\ phone = "down"
    /\ HasRoom
    /\ wire' = Append(wire, "move")
    /\ UNCHANGED <<draws, phone, palm, mac, open, dragsWithoutPress, palmMessages, changes>>

LiftPencil ==
    /\ phone = "down"
    /\ phone' = "near"
    /\ wire' = Append(wire, "lift")
    /\ UNCHANGED <<draws, palm, mac, open, dragsWithoutPress, palmMessages, changes>>

GoAway ==
    /\ phone = "near"
    /\ phone' = "away"
    /\ wire' = Append(wire, "leave")
    /\ UNCHANGED <<draws, palm, mac, open, dragsWithoutPress, palmMessages, changes>>

EndMode ==
    /\ draws
    /\ changes < MaxChanges
    /\ draws' = FALSE
    /\ phone' = "away"
    /\ wire' = CASE phone = "down" -> wire \o <<"lift", "leave">>
                [] phone = "near" -> Append(wire, "leave")
                [] OTHER -> wire
    /\ changes' = changes + 1
    /\ UNCHANGED <<palm, mac, open, dragsWithoutPress, palmMessages>>

RestPalm ==
    /\ ~palm
    /\ HasRoom
    /\ palm' = TRUE
    /\ IF draws
       THEN UNCHANGED <<wire, palmMessages>>
       ELSE /\ wire' = Append(wire, "finger")
            /\ palmMessages' = draws
    /\ UNCHANGED <<draws, phone, mac, open, dragsWithoutPress, changes>>

LiftPalm ==
    /\ palm
    /\ palm' = FALSE
    /\ UNCHANGED <<draws, phone, wire, mac, open, dragsWithoutPress, palmMessages, changes>>

DeliverMove ==
    /\ wire # <<>>
    /\ Head(wire) = "move"
    /\ wire' = Tail(wire)
    /\ IF open /\ mac = "down"
       THEN dragsWithoutPress' = (dragsWithoutPress \/ mac # "down")
       ELSE UNCHANGED dragsWithoutPress
    /\ UNCHANGED <<draws, phone, palm, mac, open, palmMessages, changes>>

DeliverOther ==
    /\ wire # <<>>
    /\ Head(wire) # "move"
    /\ wire' = Tail(wire)
    /\ mac' = IF ~open THEN mac
              ELSE CASE Head(wire) = "hover" -> IF mac = "down" THEN mac ELSE "near"
                     [] Head(wire) = "down" -> "down"
                     [] Head(wire) = "lift" -> IF mac = "down" THEN "near" ELSE mac
                     [] Head(wire) = "leave" -> "away"
                     [] OTHER -> mac
    /\ UNCHANGED <<draws, phone, palm, open, dragsWithoutPress, palmMessages, changes>>

Block ==
    /\ open
    /\ changes < MaxChanges
    /\ open' = FALSE
    /\ mac' = "away"
    /\ changes' = changes + 1
    /\ UNCHANGED <<draws, phone, palm, wire, dragsWithoutPress, palmMessages>>

Unblock ==
    /\ ~open
    /\ open' = TRUE
    /\ UNCHANGED <<draws, phone, palm, wire, mac, dragsWithoutPress, palmMessages, changes>>

Next ==
    \/ Hover
    \/ Land
    \/ Move
    \/ LiftPencil
    \/ GoAway
    \/ EndMode
    \/ RestPalm
    \/ LiftPalm
    \/ DeliverMove
    \/ DeliverOther
    \/ Block
    \/ Unblock

Spec ==
    /\ Init
    /\ [][Next]_vars
    /\ WF_vars(DeliverMove)
    /\ WF_vars(DeliverOther)

APalmSendsNothing == ~palmMessages

EachDragHasAPress == ~dragsWithoutPress

ABlockedMacHoldsNoPen == ~open => mac = "away"

NoPenStaysNear == phone = "away" /\ wire = <<>> => mac = "away"

EachPenGoesAway == (phone = "away") ~> (phone # "away" \/ mac = "away")

=============================================================================

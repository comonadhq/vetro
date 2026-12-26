------------------------------ MODULE OpenTools ------------------------------
EXTENDS Naturals

CONSTANT KeyLimit

VARIABLES tools, draft, typed, arrived, refused, late

vars == <<tools, draft, typed, arrived, refused, late>>

TypeOK ==
    /\ tools \in BOOLEAN
    /\ draft \in 0..KeyLimit
    /\ typed \in 0..KeyLimit
    /\ arrived \in 0..KeyLimit
    /\ refused \in 0..KeyLimit
    /\ late \in BOOLEAN

Init ==
    /\ tools = FALSE
    /\ draft = 0
    /\ typed = 0
    /\ arrived = 0
    /\ refused = 0
    /\ late = FALSE

Compose ==
    /\ ~tools
    /\ typed < KeyLimit
    /\ typed' = typed + 1
    /\ draft' = draft + 1
    /\ UNCHANGED <<tools, arrived, refused, late>>

Commit ==
    /\ draft > 0
    /\ arrived' = arrived + draft
    /\ draft' = 0
    /\ late' = (late \/ tools)
    /\ UNCHANGED <<tools, typed, refused>>

Press ==
    /\ typed < KeyLimit
    /\ typed' = typed + 1
    /\ arrived' = IF tools THEN arrived ELSE arrived + draft + 1
    /\ draft' = IF tools THEN draft ELSE 0
    /\ refused' = IF tools THEN refused + 1 ELSE refused
    /\ late' = late
    /\ UNCHANGED tools

OpenTheTools ==
    /\ ~tools
    /\ tools' = TRUE
    /\ arrived' = arrived + draft
    /\ draft' = 0
    /\ UNCHANGED <<typed, refused, late>>

CloseTheTools ==
    /\ tools
    /\ tools' = FALSE
    /\ UNCHANGED <<draft, typed, arrived, refused, late>>

Next ==
    \/ Compose
    \/ Commit
    \/ Press
    \/ OpenTheTools
    \/ CloseTheTools

Spec == Init /\ [][Next]_vars /\ WF_vars(Commit)

NoKeyIsLost == typed = arrived + refused + draft

NothingArrivesBehindTheTools == ~late

TheDraftArrives == (draft > 0) ~> (draft = 0)
=============================================================================

------------------------------ MODULE QuickSleep ------------------------------
EXTENDS Naturals

VARIABLES
    start,
    session,
    mark,
    opened,
    asleep,
    text,
    forged

vars == <<start, session, mark, opened, asleep, text, forged>>

TypeOK ==
    /\ start \in {"none", "waits", "dials"}
    /\ session \in BOOLEAN
    /\ mark \in BOOLEAN
    /\ opened \in BOOLEAN
    /\ asleep \in BOOLEAN
    /\ text \in {"none", "network", "pairAgain"}
    /\ forged \in BOOLEAN

Init ==
    /\ start = "none"
    /\ session = FALSE
    /\ mark = FALSE
    /\ opened = FALSE
    /\ asleep = FALSE
    /\ text = "none"
    /\ forged = FALSE

Launch ==
    /\ start = "none"
    /\ ~session
    /\ mark
    /\ start' = "waits"
    /\ mark' = FALSE
    /\ UNCHANGED <<session, opened, asleep, text, forged>>

TapTheMac ==
    /\ start = "none"
    /\ ~session
    /\ start' = "dials"
    /\ asleep' = FALSE
    /\ opened' = FALSE
    /\ UNCHANGED <<session, mark, text, forged>>

FindARoute ==
    /\ start = "waits"
    /\ start' = "dials"
    /\ opened' = FALSE
    /\ UNCHANGED <<session, mark, asleep, text, forged>>

OpenTheSession ==
    /\ start = "dials"
    /\ start' = "none"
    /\ session' = TRUE
    /\ opened' = TRUE
    /\ UNCHANGED <<mark, asleep, text, forged>>

Refuse(isForged) ==
    /\ start = "dials"
    /\ start' = "none"
    /\ forged' = isForged
    /\ text' = IF isForged THEN "network" ELSE "pairAgain"
    /\ UNCHANGED <<session, mark, opened, asleep>>

LeaveTheApp ==
    /\ mark' = (session /\ ~asleep)
    /\ start' = "none"
    /\ UNCHANGED <<session, opened, asleep, text, forged>>

QuickSleep ==
    /\ asleep' = TRUE
    /\ start' = "none"
    /\ session' = FALSE
    /\ mark' = FALSE
    /\ UNCHANGED <<opened, text, forged>>

Next ==
    \/ Launch
    \/ TapTheMac
    \/ FindARoute
    \/ OpenTheSession
    \/ \E isForged \in BOOLEAN : Refuse(isForged)
    \/ LeaveTheApp
    \/ QuickSleep

Spec == Init /\ [][Next]_vars

NoStartAfterASleep == asleep => start = "none"

AMarkNamesAnAwakeMac == mark => ~asleep

AMarkNamesAnOpenMac == mark => opened

AForgedAnswerAsksForNoPairing == forged => text # "pairAgain"

=============================================================================

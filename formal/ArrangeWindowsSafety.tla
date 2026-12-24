---- MODULE ArrangeWindowsSafety ----
EXTENDS Naturals

CONSTANT MaxMoves

VARIABLES place, record, session, control, locked, display, moves, wrote, stolen

vars == <<place, record, session, control, locked, display, moves, wrote, stolen>>

Places == {"home", "phone", "person", "system"}

TypeOK ==
    /\ place \in Places
    /\ record \in {"none", "placed", "claimed"}
    /\ session \in BOOLEAN
    /\ control \in BOOLEAN
    /\ locked \in BOOLEAN
    /\ display \in BOOLEAN
    /\ moves \in 0..MaxMoves
    /\ wrote \in {"none", "allowed", "refused"}
    /\ stolen \in BOOLEAN

Init ==
    /\ place = "home"
    /\ record = "none"
    /\ session = TRUE
    /\ control = TRUE
    /\ locked = FALSE
    /\ display = TRUE
    /\ moves = 0
    /\ wrote = "none"
    /\ stolen = FALSE

Permitted(isPermitted) == IF isPermitted THEN "allowed" ELSE "refused"

Arrange ==
    /\ session
    /\ display
    /\ control
    /\ ~locked
    /\ moves < MaxMoves
    /\ place' = "phone"
    /\ record' = "placed"
    /\ moves' = moves + 1
    /\ wrote' = Permitted(control /\ ~locked)
    /\ UNCHANGED <<session, control, locked, display, stolen>>

PersonMoves ==
    /\ place = "phone"
    /\ ~locked
    /\ place' = "person"
    /\ UNCHANGED <<record, session, control, locked, display, moves, wrote, stolen>>

Stolen == stolen \/ (place = "person" /\ place' # "person")

Claimed ==
    IF record = "none" \/ place = "person" THEN "none" ELSE "claimed"

DisplayGoes(sessionAfter) ==
    /\ display' = FALSE
    /\ session' = sessionAfter
    /\ record' = Claimed
    /\ place' = IF place = "phone" THEN "system" ELSE place
    /\ stolen' = Stolen
    /\ UNCHANGED <<control, locked, moves, wrote>>

DisplayOff == display /\ session /\ DisplayGoes(TRUE)

EndSession == session /\ DisplayGoes(FALSE)

GiveBack ==
    /\ record = "claimed"
    /\ ~locked
    /\ place' = "home"
    /\ record' = "none"
    /\ wrote' = Permitted(~locked)
    /\ stolen' = Stolen
    /\ UNCHANGED <<session, control, locked, display, moves>>

ChangeControl ==
    /\ control' = ~control
    /\ UNCHANGED <<place, record, session, locked, display, moves, wrote, stolen>>

ChangeLock ==
    /\ locked' = ~locked
    /\ UNCHANGED <<place, record, session, control, display, moves, wrote, stolen>>

Next ==
    \/ Arrange
    \/ PersonMoves
    \/ DisplayOff
    \/ EndSession
    \/ GiveBack
    \/ ChangeControl
    \/ ChangeLock

Spec == Init /\ [][Next]_vars /\ WF_vars(GiveBack)

NoWriteWithoutPermission == wrote # "refused"

MovedWindowHasARecord == place \in {"phone", "system"} => record # "none"

GoneDisplayClaimsItsWindow == ~display /\ place = "system" => record = "claimed"

PersonKeepsTheWindow == ~stolen

WindowComesBack == [](record = "claimed" /\ []~locked => <>(place = "home"))
====

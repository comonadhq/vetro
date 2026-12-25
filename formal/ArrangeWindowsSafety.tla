---- MODULE ArrangeWindowsSafety ----
EXTENDS Naturals

CONSTANT MaxMoves

VARIABLES place, record, sight, session, control, locked, display, home, moves, wrote, stolen

vars == <<place, record, sight, session, control, locked, display, home, moves, wrote, stolen>>

Places == {"home", "phone", "inside", "shown", "person", "system", "hidden"}

OnPhone == {"phone", "inside"}

ByTap == OnPhone \cup {"shown"}

LeftByMacOS == {"system", "hidden"}

TypeOK ==
    /\ place \in Places
    /\ record \in {"none", "placed", "claimed", "ended"}
    /\ sight \in {"known", "display", "locked", "moved"}
    /\ session \in BOOLEAN
    /\ control \in BOOLEAN
    /\ locked \in BOOLEAN
    /\ display \in BOOLEAN
    /\ home \in BOOLEAN
    /\ moves \in 0..MaxMoves
    /\ wrote \in {"none", "allowed", "refused"}
    /\ stolen \in BOOLEAN

Init ==
    /\ place = "home"
    /\ record = "none"
    /\ sight = "known"
    /\ session = TRUE
    /\ control = TRUE
    /\ locked = FALSE
    /\ display = TRUE
    /\ home = TRUE
    /\ moves = 0
    /\ wrote = "none"
    /\ stolen = FALSE

Permitted(isPermitted) == IF isPermitted THEN "allowed" ELSE "refused"

Arrange(shown) ==
    /\ session
    /\ shown = "phone" => display
    /\ control
    /\ ~locked
    /\ moves < MaxMoves
    /\ place' = shown
    /\ record' = "placed"
    /\ sight' = "known"
    /\ home' = (home \/ record \in {"none", "ended"})
    /\ moves' = moves + 1
    /\ wrote' = Permitted(control /\ ~locked)
    /\ UNCHANGED <<session, control, locked, display, stolen>>

PersonMoves(next) ==
    /\ record = "placed"
    /\ next = "inside" => display
    /\ ~locked
    /\ place' = next
    /\ UNCHANGED <<record, sight, session, control, locked, display, home, moves, wrote, stolen>>

PersonMovesLater ==
    /\ record \in {"claimed", "ended"}
    /\ sight = "known"
    /\ ~locked
    /\ place' = "person"
    /\ sight' = IF record = "claimed" THEN "moved" ELSE "known"
    /\ UNCHANGED <<record, session, control, locked, display, home, moves, wrote, stolen>>

Stolen == stolen \/ (place = "person" /\ place' # "person")

Claimed(claims) ==
    IF record # "placed" THEN record
    ELSE IF place \in claims THEN "claimed"
    ELSE IF place = "shown" THEN "placed" ELSE "none"

DisplayGoes(claims) ==
    /\ display' = FALSE
    /\ record' = Claimed(claims)
    /\ place' \in IF place \in OnPhone THEN LeftByMacOS ELSE {place}
    /\ sight' = IF place \in OnPhone THEN "display" ELSE sight
    /\ stolen' = Stolen
    /\ UNCHANGED <<control, locked, home, moves, wrote>>

DisplayOff ==
    /\ session
    /\ display
    /\ DisplayGoes(OnPhone)
    /\ UNCHANGED session

EndSession ==
    /\ session
    /\ session' = FALSE
    /\ DisplayGoes(ByTap)

DisplayOn ==
    /\ session
    /\ ~display
    /\ display' = TRUE
    /\ UNCHANGED <<place, record, sight, session, control, locked, home, moves, wrote, stolen>>

HomeChanges ==
    /\ place # "home"
    /\ sight # "moved"
    /\ home' = ~home
    /\ sight' = IF record = "claimed" THEN "display" ELSE sight
    /\ place' \in {place} \cup IF record = "claimed" THEN LeftByMacOS ELSE {}
    /\ UNCHANGED <<record, session, control, locked, display, moves, wrote, stolen>>

SystemMoves ==
    /\ locked
    /\ record = "claimed"
    /\ place' \in LeftByMacOS
    /\ sight' = "locked"
    /\ UNCHANGED <<record, session, control, locked, display, home, moves, wrote, stolen>>

Look ==
    /\ record = "claimed"
    /\ ~locked
    /\ sight \in {"display", "locked"}
    /\ sight' = "known"
    /\ UNCHANGED <<place, record, session, control, locked, display, home, moves, wrote, stolen>>

LeaveToPerson ==
    /\ record = "claimed"
    /\ ~locked
    /\ sight = "moved"
    /\ record' = "none"
    /\ sight' = "known"
    /\ UNCHANGED <<place, session, control, locked, display, home, moves, wrote, stolen>>

GiveBack ==
    /\ record = "claimed"
    /\ ~locked
    /\ home
    /\ sight # "moved"
    /\ place' = "home"
    /\ record' = "none"
    /\ sight' = "known"
    /\ wrote' = Permitted(~locked)
    /\ stolen' = Stolen
    /\ UNCHANGED <<session, control, locked, display, home, moves>>

LastTry ==
    /\ record = "claimed"
    /\ ~locked
    /\ ~home
    /\ sight # "moved"
    /\ place' = IF place = "hidden" THEN "system" ELSE place
    /\ record' = "ended"
    /\ sight' = "known"
    /\ wrote' = Permitted(~locked)
    /\ stolen' = Stolen
    /\ UNCHANGED <<session, control, locked, display, home, moves>>

Return == LeaveToPerson \/ GiveBack \/ LastTry

ChangeControl ==
    /\ control' = ~control
    /\ UNCHANGED <<place, record, sight, session, locked, display, home, moves, wrote, stolen>>

ChangeLock ==
    /\ sight # "moved"
    /\ locked' = ~locked
    /\ UNCHANGED <<place, record, sight, session, control, display, home, moves, wrote, stolen>>

Next ==
    \/ \E shown \in {"phone", "shown"} : Arrange(shown)
    \/ \E next \in {"inside", "person"} : PersonMoves(next)
    \/ PersonMovesLater
    \/ DisplayOff
    \/ EndSession
    \/ DisplayOn
    \/ HomeChanges
    \/ SystemMoves
    \/ Look
    \/ Return
    \/ ChangeControl
    \/ ChangeLock

Spec == Init /\ [][Next]_vars /\ WF_vars(Return)

NoWriteWithoutPermission == wrote # "refused"

MovedWindowHasARecord == place \in ByTap \cup LeftByMacOS => record # "none"

GoneDisplayClaimsItsWindow == place \in LeftByMacOS => record \in {"claimed", "ended"}

EndedSessionClaimsItsWindow == ~session => record # "placed"

ATapEndsTheReturn == session /\ place \in ByTap => record = "placed"

PersonKeepsTheWindow == ~stolen

ReturnedWindowIsOnADisplay ==
    record \in {"none", "ended"} => place # "hidden" /\ (place = "home" => home)

WindowComesBack ==
    /\ [](record = "claimed" /\ [](~locked /\ home) => <>(place \in {"home", "person"} \/ record = "placed"))
    /\ [](record = "claimed" /\ []~locked => <>(record # "claimed"))
====

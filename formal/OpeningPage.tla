---- MODULE OpeningPage ----
VARIABLES
    page,
    wanted,
    locked,
    search

vars == <<page, wanted, locked, search>>

TypeOK ==
    /\ page \in {"none", "opening", "shown"}
    /\ wanted \in BOOLEAN
    /\ locked \in BOOLEAN
    /\ search \in {"still", "opening"}

Init ==
    /\ page = "none"
    /\ wanted = FALSE
    /\ locked = FALSE
    /\ search = "still"

SearchOpens ==
    /\ search = "still"
    /\ search' = "opening"
    /\ UNCHANGED <<page, wanted, locked>>

SearchIsOpen ==
    /\ search = "opening"
    /\ search' = "still"
    /\ UNCHANGED <<page, wanted, locked>>

Open ==
    /\ page = "none"
    /\ ~locked
    /\ page' = "opening"
    /\ wanted' = TRUE
    /\ UNCHANGED <<locked, search>>

SystemCloses(isWanted, isLocked) ==
    IF (isWanted /\ ~isLocked) \/ page = "opening" THEN page ELSE "none"

Close ==
    /\ wanted
    /\ wanted' = FALSE
    /\ page' = SystemCloses(FALSE, locked)
    /\ UNCHANGED <<locked, search>>

Lock ==
    /\ ~locked
    /\ locked' = TRUE
    /\ page' = SystemCloses(wanted, TRUE)
    /\ UNCHANGED <<wanted, search>>

Unlock ==
    /\ locked
    /\ locked' = FALSE
    /\ UNCHANGED <<page, wanted, search>>

EndOfOpening ==
    /\ page = "opening"
    /\ page' = IF wanted /\ ~locked THEN "shown" ELSE "none"
    /\ UNCHANGED <<wanted, locked, search>>

Next == SearchOpens \/ SearchIsOpen \/ Open \/ Close \/ Lock \/ Unlock \/ EndOfOpening

Spec == Init /\ [][Next]_vars

NoPageStaysOverTheLock == page = "shown" => ~locked
NoUnwantedPageStays == page = "shown" => wanted
====

---- MODULE FirstRun ----
EXTENDS Naturals

CONSTANT EventLimit

VARIABLES sheet, pairing, waiting, locked, session, code, asked, events, openedLate, openedLocked, unaskedCode

vars == <<sheet, pairing, waiting, locked, session, code, asked, events, openedLate, openedLocked, unaskedCode>>

Init ==
    /\ sheet = FALSE
    /\ pairing = "idle"
    /\ waiting = FALSE
    /\ locked = FALSE
    /\ session = FALSE
    /\ code = "live"
    /\ asked = TRUE
    /\ events = 0
    /\ openedLate = FALSE
    /\ openedLocked = FALSE
    /\ unaskedCode = FALSE

OpenSheet ==
    /\ events < EventLimit
    /\ ~sheet
    /\ ~locked
    /\ ~session
    /\ pairing = "idle"
    /\ ~waiting
    /\ sheet' = TRUE
    /\ events' = events + 1
    /\ UNCHANGED <<pairing, waiting, locked, session, code, asked, openedLate, openedLocked, unaskedCode>>

Scan ==
    /\ sheet
    /\ pairing = "idle"
    /\ code = "live"
    /\ pairing' = "running"
    /\ UNCHANGED <<sheet, waiting, locked, session, code, asked, events, openedLate, openedLocked, unaskedCode>>

CloseSheet ==
    /\ sheet
    /\ sheet' = FALSE
    /\ pairing' = IF pairing = "running" THEN "cancelled" ELSE pairing
    /\ UNCHANGED <<waiting, locked, session, code, asked, events, openedLate, openedLocked, unaskedCode>>

Lock ==
    /\ events < EventLimit
    /\ ~locked
    /\ locked' = TRUE
    /\ sheet' = FALSE
    /\ pairing' = IF pairing = "running" THEN "cancelled" ELSE pairing
    /\ events' = events + 1
    /\ UNCHANGED <<waiting, session, code, asked, openedLate, openedLocked, unaskedCode>>

Unlock ==
    /\ locked
    /\ locked' = FALSE
    /\ UNCHANGED <<sheet, pairing, waiting, session, code, asked, events, openedLate, openedLocked, unaskedCode>>

PairingEnds ==
    /\ pairing \in {"running", "cancelled"}
    /\ waiting' = (pairing = "running")
    /\ openedLate' = (openedLate \/ (waiting' /\ pairing = "cancelled"))
    /\ sheet' = IF pairing = "running" THEN FALSE ELSE sheet
    /\ pairing' = "idle"
    /\ code' = "none"
    /\ asked' = FALSE
    /\ UNCHANGED <<locked, session, events, openedLocked, unaskedCode>>

OpenSession ==
    /\ waiting
    /\ ~sheet
    /\ waiting' = FALSE
    /\ session' = ~locked
    /\ openedLocked' = (openedLocked \/ (session' /\ locked))
    /\ UNCHANGED <<sheet, pairing, locked, code, asked, events, openedLate, unaskedCode>>

EndSession ==
    /\ session
    /\ session' = FALSE
    /\ UNCHANGED <<sheet, pairing, waiting, locked, code, asked, events, openedLate, openedLocked, unaskedCode>>

AskForCode ==
    /\ events < EventLimit
    /\ code = "none"
    /\ asked' = TRUE
    /\ events' = events + 1
    /\ UNCHANGED <<sheet, pairing, waiting, locked, session, code, openedLate, openedLocked, unaskedCode>>

MakeCode ==
    /\ code = "none"
    /\ asked
    /\ code' = "live"
    /\ unaskedCode' = (unaskedCode \/ ~asked)
    /\ UNCHANGED <<sheet, pairing, waiting, locked, session, asked, events, openedLate, openedLocked>>

Rest ==
    /\ events = EventLimit
    /\ UNCHANGED vars

Next ==
    \/ OpenSheet
    \/ Scan
    \/ CloseSheet
    \/ Lock
    \/ Unlock
    \/ PairingEnds
    \/ OpenSession
    \/ EndSession
    \/ AskForCode
    \/ MakeCode
    \/ Rest

Spec == Init /\ [][Next]_vars /\ WF_vars(PairingEnds) /\ WF_vars(OpenSession) /\ WF_vars(MakeCode)

TypeOK ==
    /\ sheet \in BOOLEAN
    /\ pairing \in {"idle", "running", "cancelled"}
    /\ waiting \in BOOLEAN
    /\ locked \in BOOLEAN
    /\ session \in BOOLEAN
    /\ code \in {"live", "none"}
    /\ asked \in BOOLEAN
    /\ events \in 0..EventLimit
    /\ openedLate \in BOOLEAN
    /\ openedLocked \in BOOLEAN
    /\ unaskedCode \in BOOLEAN

AClosedSheetOpensNothing == ~openedLate
NothingOpensBehindTheLock == ~openedLocked
NobodyGetsACodeByItself == ~unaskedCode
AScanOpensTheSession == (waiting /\ ~locked) ~> (session \/ locked)

====

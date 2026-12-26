---- MODULE FirstRun ----
EXTENDS Naturals

CONSTANT EventLimit

VARIABLES sheet, looking, pairing, waiting, locked, session, code, asked, events, openedLate, openedLocked, unaskedCode,
    scannedAlone, survivedLock, shown

vars == <<sheet, looking, pairing, waiting, locked, session, code, asked, events, openedLate, openedLocked, unaskedCode,
    scannedAlone, survivedLock, shown>>

Init ==
    /\ sheet = FALSE
    /\ looking = FALSE
    /\ scannedAlone = FALSE
    /\ survivedLock = FALSE
    /\ shown = TRUE
    /\ pairing = "idle"
    /\ waiting = FALSE
    /\ locked = FALSE
    /\ session = FALSE
    /\ code = "fresh"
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
    /\ looking' = TRUE
    /\ events' = events + 1
    /\ UNCHANGED <<pairing, waiting, locked, session, code, asked, openedLate, openedLocked, unaskedCode, scannedAlone, survivedLock, shown>>

Scan ==
    /\ sheet
    /\ pairing = "idle"
    /\ shown
    /\ code = "fresh"
    /\ looking
    /\ pairing' = "running"
    /\ looking' = FALSE
    /\ code' = "used"
    /\ shown' = FALSE
    /\ scannedAlone' = (scannedAlone \/ ~looking)
    /\ UNCHANGED <<sheet, waiting, locked, session, asked, events, openedLate, openedLocked, unaskedCode, survivedLock>>

CloseSheet ==
    /\ sheet
    /\ sheet' = FALSE
    /\ pairing' = IF pairing = "running" THEN "cancelled" ELSE pairing
    /\ UNCHANGED <<waiting, locked, session, code, asked, events, openedLate, openedLocked, unaskedCode, looking, scannedAlone, survivedLock, shown>>

Lock ==
    /\ events < EventLimit
    /\ ~locked
    /\ locked' = TRUE
    /\ sheet' = FALSE
    /\ waiting' = FALSE
    /\ survivedLock' = (survivedLock \/ waiting')
    /\ pairing' = IF pairing = "running" THEN "cancelled" ELSE pairing
    /\ events' = events + 1
    /\ UNCHANGED <<session, code, asked, openedLate, openedLocked, unaskedCode, looking, scannedAlone, shown>>

Unlock ==
    /\ locked
    /\ locked' = FALSE
    /\ UNCHANGED <<sheet, pairing, waiting, session, code, asked, events, openedLate, openedLocked, unaskedCode, looking, scannedAlone, survivedLock, shown>>

PairingEnds ==
    /\ pairing \in {"running", "cancelled"}
    /\ waiting' = (pairing = "running")
    /\ openedLate' = (openedLate \/ (waiting' /\ pairing = "cancelled"))
    /\ sheet' = IF pairing = "running" THEN FALSE ELSE sheet
    /\ pairing' = "idle"
    /\ code' = "none"
    /\ asked' = FALSE
    /\ UNCHANGED <<locked, session, events, openedLocked, unaskedCode, looking, scannedAlone, survivedLock, shown>>

PairingFails ==
    /\ pairing \in {"running", "cancelled"}
    /\ pairing' = "idle"
    /\ code' = "none"
    /\ asked' = TRUE
    /\ UNCHANGED <<sheet, waiting, locked, session, events, openedLate, openedLocked, unaskedCode, looking, scannedAlone, survivedLock, shown>>

TapScan ==
    /\ events < EventLimit
    /\ sheet
    /\ ~looking
    /\ pairing = "idle"
    /\ looking' = TRUE
    /\ events' = events + 1
    /\ UNCHANGED <<sheet, pairing, waiting, locked, session, code, asked, openedLate, openedLocked, unaskedCode, scannedAlone, survivedLock, shown>>

OpenSession ==
    /\ waiting
    /\ ~sheet
    /\ waiting' = FALSE
    /\ session' = ~locked
    /\ openedLocked' = (openedLocked \/ (session' /\ (locked \/ survivedLock)))
    /\ code' = IF session' THEN "none" ELSE code
    /\ shown' = (shown /\ ~session')
    /\ UNCHANGED <<sheet, pairing, locked, asked, events, openedLate, unaskedCode, looking, scannedAlone, survivedLock>>

EndSession ==
    /\ session
    /\ session' = FALSE
    /\ UNCHANGED <<sheet, pairing, waiting, locked, code, asked, events, openedLate, openedLocked, unaskedCode, looking, scannedAlone, survivedLock, shown>>

AskForCode ==
    /\ events < EventLimit
    /\ code = "none"
    /\ asked' = TRUE
    /\ events' = events + 1
    /\ UNCHANGED <<sheet, pairing, waiting, locked, session, code, openedLate, openedLocked, unaskedCode, looking, scannedAlone, survivedLock, shown>>

MakeCode ==
    /\ code = "none"
    /\ asked
    /\ ~session
    /\ code' = "fresh"
    /\ shown' = TRUE
    /\ unaskedCode' = (unaskedCode \/ ~asked)
    /\ UNCHANGED <<sheet, pairing, waiting, locked, session, asked, events, openedLate, openedLocked, looking, scannedAlone, survivedLock>>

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
    \/ PairingFails
    \/ TapScan
    \/ OpenSession
    \/ EndSession
    \/ AskForCode
    \/ MakeCode
    \/ Rest

Spec == Init /\ [][Next]_vars /\ WF_vars(PairingEnds) /\ WF_vars(OpenSession) /\ WF_vars(MakeCode)
    /\ WF_vars(EndSession)

TypeOK ==
    /\ sheet \in BOOLEAN
    /\ looking \in BOOLEAN
    /\ scannedAlone \in BOOLEAN
    /\ survivedLock \in BOOLEAN
    /\ shown \in BOOLEAN
    /\ pairing \in {"idle", "running", "cancelled"}
    /\ waiting \in BOOLEAN
    /\ locked \in BOOLEAN
    /\ session \in BOOLEAN
    /\ code \in {"fresh", "none", "used"}
    /\ asked \in BOOLEAN
    /\ events \in 0..EventLimit
    /\ openedLate \in BOOLEAN
    /\ openedLocked \in BOOLEAN
    /\ unaskedCode \in BOOLEAN

AClosedSheetOpensNothing == ~openedLate
NothingOpensBehindTheLock == ~openedLocked
NobodyGetsACodeByItself == ~unaskedCode
ThePhoneScansOnlyAfterATap == ~scannedAlone
NobodySeesAUsedCode == shown => code = "fresh"
NoCodeInASession == session => code # "fresh"
AFailureGetsANewCode == (code = "none" /\ asked) ~> (code = "fresh")
AScanOpensTheSession == (waiting /\ ~locked) ~> (session \/ locked)

====

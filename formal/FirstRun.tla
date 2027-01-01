---- MODULE FirstRun ----
EXTENDS Naturals

CONSTANT EventLimit

VARIABLES sheet, looking, pairing, waiting, locked, session, code, asked, events, openedLate, openedLocked, unaskedCode,
    scannedAlone, survivedLock, shown, typed, returnedAlone

vars == <<sheet, looking, pairing, waiting, locked, session, code, asked, events, openedLate, openedLocked, unaskedCode,
    scannedAlone, survivedLock, shown, typed, returnedAlone>>

Init ==
    /\ sheet = FALSE
    /\ looking = FALSE
    /\ scannedAlone = FALSE
    /\ survivedLock = FALSE
    /\ shown = TRUE
    /\ typed = FALSE
    /\ returnedAlone = FALSE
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
    /\ UNCHANGED <<pairing, waiting, locked, session, code, asked, openedLate, openedLocked, unaskedCode, scannedAlone, survivedLock, shown, typed, returnedAlone>>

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
    /\ UNCHANGED <<sheet, waiting, locked, session, asked, events, openedLate, openedLocked, unaskedCode, survivedLock, typed, returnedAlone>>

CloseSheet ==
    /\ sheet
    /\ sheet' = FALSE
    /\ typed' = FALSE
    /\ pairing' = IF pairing = "running" THEN "cancelled" ELSE pairing
    /\ UNCHANGED <<waiting, locked, session, code, asked, events, openedLate, openedLocked, unaskedCode, looking, scannedAlone, survivedLock, shown, returnedAlone>>

Lock ==
    /\ events < EventLimit
    /\ ~locked
    /\ locked' = TRUE
    /\ sheet' = FALSE
    /\ waiting' = FALSE
    /\ survivedLock' = (survivedLock \/ waiting')
    /\ pairing' = IF pairing = "running" THEN "cancelled" ELSE pairing
    /\ events' = events + 1
    /\ UNCHANGED <<session, code, asked, openedLate, openedLocked, unaskedCode, looking, scannedAlone, shown, typed, returnedAlone>>

Unlock ==
    /\ locked
    /\ locked' = FALSE
    /\ sheet' = typed
    /\ looking' = (looking /\ ~typed)
    /\ pairing' = pairing
    /\ returnedAlone' = (returnedAlone \/ (sheet' /\ (looking' \/ pairing' = "running")))
    /\ UNCHANGED <<waiting, session, code, asked, events, openedLate, openedLocked, unaskedCode, scannedAlone, survivedLock, shown, typed>>

PairingEnds ==
    /\ pairing \in {"running", "cancelled"}
    /\ waiting' = (pairing = "running")
    /\ openedLate' = (openedLate \/ (waiting' /\ pairing = "cancelled"))
    /\ sheet' = IF pairing = "running" THEN FALSE ELSE sheet
    /\ typed' = (typed /\ pairing # "running")
    /\ pairing' = "idle"
    /\ code' = "none"
    /\ asked' = FALSE
    /\ UNCHANGED <<locked, session, events, openedLocked, unaskedCode, looking, scannedAlone, survivedLock, shown, returnedAlone>>

PairingFails ==
    /\ pairing \in {"running", "cancelled"}
    /\ pairing' = "idle"
    /\ code' = "none"
    /\ asked' = TRUE
    /\ UNCHANGED <<sheet, waiting, locked, session, events, openedLate, openedLocked, unaskedCode, looking, scannedAlone, survivedLock, shown, typed, returnedAlone>>

TapScan ==
    /\ events < EventLimit
    /\ sheet
    /\ ~looking
    /\ pairing = "idle"
    /\ looking' = TRUE
    /\ typed' = FALSE
    /\ events' = events + 1
    /\ UNCHANGED <<sheet, pairing, waiting, locked, session, code, asked, openedLate, openedLocked, unaskedCode, scannedAlone, survivedLock, shown, returnedAlone>>

OpenSession ==
    /\ waiting
    /\ ~sheet
    /\ waiting' = FALSE
    /\ session' = ~locked
    /\ openedLocked' = (openedLocked \/ (session' /\ (locked \/ survivedLock)))
    /\ code' = IF session' THEN "none" ELSE code
    /\ shown' = (shown /\ ~session')
    /\ UNCHANGED <<sheet, pairing, locked, asked, events, openedLate, unaskedCode, looking, scannedAlone, survivedLock, typed, returnedAlone>>

EndSession ==
    /\ session
    /\ session' = FALSE
    /\ UNCHANGED <<sheet, pairing, waiting, locked, code, asked, events, openedLate, openedLocked, unaskedCode, looking, scannedAlone, survivedLock, shown, typed, returnedAlone>>

AskForCode ==
    /\ events < EventLimit
    /\ code = "none"
    /\ asked' = TRUE
    /\ events' = events + 1
    /\ UNCHANGED <<sheet, pairing, waiting, locked, session, code, openedLate, openedLocked, unaskedCode, looking, scannedAlone, survivedLock, shown, typed, returnedAlone>>

MakeCode ==
    /\ code = "none"
    /\ asked
    /\ ~session
    /\ code' = "fresh"
    /\ shown' = TRUE
    /\ unaskedCode' = (unaskedCode \/ ~asked)
    /\ UNCHANGED <<sheet, pairing, waiting, locked, session, asked, events, openedLate, openedLocked, looking, scannedAlone, survivedLock, typed, returnedAlone>>

TypeDetails ==
    /\ sheet
    /\ ~typed
    /\ pairing = "idle"
    /\ typed' = TRUE
    /\ looking' = FALSE
    /\ UNCHANGED <<sheet, pairing, waiting, locked, session, code, asked, events, openedLate, openedLocked, unaskedCode, scannedAlone, survivedLock, shown, returnedAlone>>

SubmitDetails ==
    /\ sheet
    /\ typed
    /\ pairing = "idle"
    /\ code = "fresh"
    /\ pairing' = "running"
    /\ code' = "used"
    /\ shown' = FALSE
    /\ UNCHANGED <<sheet, looking, waiting, locked, session, asked, events, openedLate, openedLocked, unaskedCode, scannedAlone, survivedLock, typed, returnedAlone>>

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
    \/ TypeDetails
    \/ SubmitDetails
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
    /\ typed \in BOOLEAN
    /\ returnedAlone \in BOOLEAN
    /\ openedLate \in BOOLEAN
    /\ openedLocked \in BOOLEAN
    /\ unaskedCode \in BOOLEAN

AClosedSheetOpensNothing == ~openedLate
NothingOpensBehindTheLock == ~openedLocked
AReturnedSheetOnlyHoldsText == ~returnedAlone
NobodyGetsACodeByItself == ~unaskedCode
ThePhoneScansOnlyAfterATap == ~scannedAlone
NobodySeesAUsedCode == shown => code = "fresh"
NoCodeInASession == session => code # "fresh"
AFailureGetsANewCode == (code = "none" /\ asked) ~> (code = "fresh")
AScanOpensTheSession == (waiting /\ ~locked) ~> (session \/ locked)

====

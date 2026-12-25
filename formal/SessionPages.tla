---------------------------- MODULE SessionPages ----------------------------
EXTENDS Naturals

Pages == {"settings", "details"}

VARIABLES
    session,
    panel,
    page,
    waiting,
    locked,
    asking,
    ending,
    keysBehindAPage,
    pagesAtOnce

vars == <<session, panel, page, waiting, locked, asking, ending, keysBehindAPage, pagesAtOnce>>

Sheets == (IF panel THEN 1 ELSE 0) + (IF page = "none" THEN 0 ELSE 1)

TheMacGetsKeys == Sheets = 0

TypeOK ==
    /\ session \in {"open", "ended"}
    /\ panel \in BOOLEAN
    /\ page \in Pages \cup {"none"}
    /\ waiting \in Pages \cup {"none"}
    /\ locked \in BOOLEAN
    /\ asking \in BOOLEAN
    /\ ending \in {"none", "person", "answer", "page", "noQuestion"}
    /\ keysBehindAPage \in {0, 1}
    /\ pagesAtOnce \in 0..2

Init ==
    /\ session = "open"
    /\ panel = FALSE
    /\ page = "none"
    /\ waiting = "none"
    /\ locked = FALSE
    /\ asking = FALSE
    /\ ending = "none"
    /\ keysBehindAPage = 0
    /\ pagesAtOnce = 0

OpenPanel ==
    /\ session = "open"
    /\ ~locked
    /\ page = "none"
    /\ waiting = "none"
    /\ ~panel
    /\ panel' = TRUE
    /\ UNCHANGED <<session, page, waiting, locked, asking, ending, keysBehindAPage, pagesAtOnce>>

SelectPage(next) ==
    /\ panel
    /\ waiting = "none"
    /\ waiting' = next
    /\ UNCHANGED <<session, panel, page, locked, asking, ending, keysBehindAPage, pagesAtOnce>>

ClosePanelThenOpenPage ==
    /\ waiting # "none"
    /\ panel' = FALSE
    /\ page' = waiting
    /\ waiting' = "none"
    /\ pagesAtOnce' = Sheets'
    /\ UNCHANGED <<session, locked, asking, ending, keysBehindAPage>>

ClosePage ==
    /\ page # "none"
    /\ page' = "none"
    /\ asking' = FALSE
    /\ UNCHANGED <<session, panel, waiting, locked, ending, keysBehindAPage, pagesAtOnce>>

TypeAKey ==
    /\ session = "open"
    /\ ~locked
    /\ TheMacGetsKeys
    /\ keysBehindAPage' = IF Sheets = 0 THEN 0 ELSE 1
    /\ UNCHANGED <<session, panel, page, waiting, locked, asking, ending, pagesAtOnce>>

TurnOffRemoteAccess ==
    /\ page = "settings"
    /\ session = "open"
    /\ ~asking
    /\ asking' = TRUE
    /\ UNCHANGED <<session, panel, page, waiting, locked, ending, keysBehindAPage, pagesAtOnce>>

ConfirmTurnOff ==
    /\ asking
    /\ session = "open"
    /\ session' = "ended"
    /\ ending' = "answer"
    /\ asking' = FALSE
    /\ UNCHANGED <<panel, page, waiting, locked, keysBehindAPage, pagesAtOnce>>

EndSession ==
    /\ panel
    /\ session' = "ended"
    /\ ending' = "person"
    /\ panel' = FALSE
    /\ waiting' = "none"
    /\ UNCHANGED <<page, locked, asking, keysBehindAPage, pagesAtOnce>>

LockTheApp ==
    /\ ~locked
    /\ locked' = TRUE
    /\ panel' = FALSE
    /\ page' = "none"
    /\ waiting' = "none"
    /\ asking' = FALSE
    /\ UNCHANGED <<session, ending, keysBehindAPage, pagesAtOnce>>

UnlockTheApp ==
    /\ locked
    /\ locked' = FALSE
    /\ UNCHANGED <<session, panel, page, waiting, asking, ending, keysBehindAPage, pagesAtOnce>>

Next ==
    \/ OpenPanel
    \/ \E next \in Pages : SelectPage(next)
    \/ ClosePanelThenOpenPage
    \/ ClosePage
    \/ TypeAKey
    \/ TurnOffRemoteAccess
    \/ ConfirmTurnOff
    \/ EndSession
    \/ LockTheApp
    \/ UnlockTheApp

Spec ==
    /\ Init
    /\ [][Next]_vars
    /\ WF_vars(ClosePanelThenOpenPage)

OnePageAtATime == pagesAtOnce <= 1

NoKeyBehindAPage == keysBehindAPage = 0

APageKeepsTheSession == ending # "page"

RemoteAccessAsksFirst == ending # "noQuestion"

NoPageBehindTheLock == locked => (page = "none" /\ ~panel /\ waiting = "none" /\ ~asking)

ASelectedPageOpens == (waiting # "none") ~> (waiting = "none")

=============================================================================

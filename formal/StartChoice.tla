----------------------------- MODULE StartChoice -----------------------------
EXTENDS Naturals

VARIABLES
    running,
    active,
    appLock,
    locked,
    session,
    endedByPerson,
    mark,
    request,
    startDials,
    dialedLocked,
    lostWidget

vars == <<running, active, appLock, locked, session, endedByPerson, mark, request, startDials, dialedLocked, lostWidget>>

TypeOK ==
    /\ running \in BOOLEAN
    /\ active \in BOOLEAN
    /\ appLock \in BOOLEAN
    /\ locked \in BOOLEAN
    /\ session \in BOOLEAN
    /\ endedByPerson \in BOOLEAN
    /\ mark \in BOOLEAN
    /\ request \in {"none", "start", "widget"}
    /\ startDials \in 0..2
    /\ dialedLocked \in BOOLEAN
    /\ lostWidget \in BOOLEAN

Init ==
    /\ running = FALSE
    /\ active = FALSE
    /\ appLock \in BOOLEAN
    /\ locked = FALSE
    /\ session = FALSE
    /\ endedByPerson = TRUE
    /\ mark = FALSE
    /\ request = "none"
    /\ startDials = 0
    /\ dialedLocked = FALSE
    /\ lostWidget = FALSE

TapAWidget ==
    /\ request # "widget"
    /\ ~session
    /\ request' = "widget"
    /\ UNCHANGED <<running, active, appLock, locked, session, endedByPerson, mark, startDials, dialedLocked, lostWidget>>

Launch ==
    /\ ~running
    /\ running' = TRUE
    /\ active' = TRUE
    /\ locked' = appLock
    /\ mark' = FALSE
    /\ request' = IF mark /\ request = "none" THEN "start" ELSE request
    /\ lostWidget' = (request = "widget" /\ request' # "widget")
    /\ startDials' = 0
    /\ UNCHANGED <<appLock, session, endedByPerson, dialedLocked>>

Dial ==
    /\ running
    /\ active
    /\ ~locked
    /\ ~session
    /\ request # "none"
    /\ session' = TRUE
    /\ endedByPerson' = FALSE
    /\ startDials' = IF request = "start" THEN startDials + 1 ELSE startDials
    /\ dialedLocked' = (dialedLocked \/ locked)
    /\ request' = "none"
    /\ UNCHANGED <<running, active, appLock, locked, mark, lostWidget>>

Unlock ==
    /\ locked
    /\ active
    /\ locked' = FALSE
    /\ UNCHANGED <<running, active, appLock, session, endedByPerson, mark, request, startDials, dialedLocked, lostWidget>>

CancelTheUnlock ==
    /\ locked
    /\ request' = "none"
    /\ UNCHANGED <<running, active, appLock, locked, session, endedByPerson, mark, startDials, dialedLocked, lostWidget>>

EndSession ==
    /\ session
    /\ active
    /\ ~locked
    /\ session' = FALSE
    /\ endedByPerson' = TRUE
    /\ UNCHANGED <<running, active, appLock, locked, mark, request, startDials, dialedLocked, lostWidget>>

LeaveTheApp ==
    /\ active
    /\ active' = FALSE
    /\ mark' = session
    /\ locked' = appLock
    /\ request' = "none"
    /\ UNCHANGED <<running, appLock, session, endedByPerson, startDials, dialedLocked, lostWidget>>

ReturnToTheApp ==
    /\ running
    /\ ~active
    /\ active' = TRUE
    /\ mark' = FALSE
    /\ UNCHANGED <<running, appLock, locked, session, endedByPerson, request, startDials, dialedLocked, lostWidget>>

TheAppStops ==
    /\ running
    /\ running' = FALSE
    /\ active' = FALSE
    /\ locked' = FALSE
    /\ session' = FALSE
    /\ request' = "none"
    /\ UNCHANGED <<appLock, endedByPerson, mark, startDials, dialedLocked, lostWidget>>

Next ==
    \/ TapAWidget
    \/ Launch
    \/ Dial
    \/ Unlock
    \/ CancelTheUnlock
    \/ EndSession
    \/ LeaveTheApp
    \/ ReturnToTheApp
    \/ TheAppStops

Spec == Init /\ [][Next]_vars

OneStartForEachLaunch == startDials <= 1

NoDialBehindTheLock == ~dialedLocked

AWidgetWins == ~lostWidget

AnEndedSessionLeavesNoMark == mark => ~endedByPerson

NoMarkWhileThePersonIsHere == active => ~mark

=============================================================================

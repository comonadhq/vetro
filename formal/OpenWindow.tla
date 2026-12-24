------------------------------ MODULE OpenWindow ------------------------------
EXTENDS Naturals

VARIABLES
    phase,
    wanted,
    ownTap,
    locked,
    asked,
    focused,
    focusedLocked,
    display,
    told

vars == <<phase, wanted, ownTap, locked, asked, focused, focusedLocked, display, told>>

TypeOK ==
    /\ phase \in {"idle", "dialing", "open"}
    /\ wanted \in BOOLEAN
    /\ ownTap \in BOOLEAN
    /\ locked \in BOOLEAN
    /\ asked \in BOOLEAN
    /\ focused \in 0..2
    /\ focusedLocked \in BOOLEAN
    /\ display \in BOOLEAN
    /\ told \in BOOLEAN

Init ==
    /\ phase = "idle"
    /\ wanted = FALSE
    /\ ownTap = FALSE
    /\ locked \in BOOLEAN
    /\ asked = FALSE
    /\ focused = 0
    /\ focusedLocked = FALSE
    /\ display = FALSE
    /\ told = FALSE

TapAWindow ==
    /\ phase # "open"
    /\ phase' = "dialing"
    /\ wanted' = TRUE
    /\ ownTap' = TRUE
    /\ UNCHANGED <<locked, asked, focused, focusedLocked, display, told>>

CancelTheTap ==
    /\ phase = "dialing"
    /\ phase' = "idle"
    /\ ownTap' = FALSE
    /\ UNCHANGED <<wanted, locked, asked, focused, focusedLocked, display, told>>

OpenFromAWidget ==
    /\ phase = "idle"
    /\ phase' = "dialing"
    /\ ownTap' = FALSE
    /\ UNCHANGED <<wanted, locked, asked, focused, focusedLocked, display, told>>

Welcome ==
    /\ phase = "dialing"
    /\ phase' = "open"
    /\ wanted' = (wanted /\ ownTap)
    /\ asked' = (wanted /\ ownTap)
    /\ focused' = 0
    /\ focusedLocked' = FALSE
    /\ display' = FALSE
    /\ told' = FALSE
    /\ UNCHANGED <<ownTap, locked>>

LockTheMac ==
    /\ ~locked
    /\ locked' = TRUE
    /\ UNCHANGED <<phase, wanted, ownTap, asked, focused, focusedLocked, display, told>>

UnlockTheMac ==
    /\ locked
    /\ locked' = FALSE
    /\ asked' = (asked \/ (phase = "open" /\ wanted))
    /\ UNCHANGED <<phase, wanted, ownTap, focused, focusedLocked, display, told>>

ListWithTheWindow ==
    /\ phase = "open"
    /\ asked
    /\ asked' = FALSE
    /\ IF wanted /\ ~locked
        THEN /\ focused' = focused + 1
             /\ focusedLocked' = (focusedLocked \/ locked)
             /\ wanted' = FALSE
        ELSE UNCHANGED <<focused, focusedLocked, wanted>>
    /\ UNCHANGED <<phase, ownTap, locked, display, told>>

ListWithoutTheWindow ==
    /\ phase = "open"
    /\ asked
    /\ asked' = FALSE
    /\ IF wanted /\ ~locked
        THEN /\ wanted' = FALSE
             /\ display' = TRUE
             /\ told' = TRUE
        ELSE UNCHANGED <<wanted, display, told>>
    /\ UNCHANGED <<phase, ownTap, locked, focused, focusedLocked>>

EndTheSession ==
    /\ phase = "open"
    /\ phase' = "idle"
    /\ wanted' = FALSE
    /\ ownTap' = FALSE
    /\ asked' = FALSE
    /\ focused' = 0
    /\ focusedLocked' = FALSE
    /\ display' = FALSE
    /\ told' = FALSE
    /\ UNCHANGED locked

Next ==
    \/ TapAWindow
    \/ CancelTheTap
    \/ OpenFromAWidget
    \/ Welcome
    \/ LockTheMac
    \/ UnlockTheMac
    \/ ListWithTheWindow
    \/ ListWithoutTheWindow
    \/ EndTheSession

Spec == Init /\ [][Next]_vars /\ WF_vars(ListWithTheWindow \/ ListWithoutTheWindow)

AWindowOpensOneTime == focused <= 1

OnlyItsOwnTapOpensAWindow == focused > 0 => ownTap

ALockedMacOpensNoWindow == ~focusedLocked

AMissingWindowGivesTheReason == display = told

EachListHasAnAnswer == (phase = "open" /\ asked) ~> (~asked \/ phase # "open")

=============================================================================

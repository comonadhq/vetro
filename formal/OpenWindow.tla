------------------------------ MODULE OpenWindow ------------------------------
EXTENDS Naturals

VARIABLES
    phase,
    wanted,
    ownTap,
    locked,
    covered,
    pages,
    asked,
    focused,
    focusedBehind,
    display,
    told

vars == <<phase, wanted, ownTap, locked, covered, pages, asked, focused, focusedBehind, display, told>>

TypeOK ==
    /\ phase \in {"idle", "dialing", "open"}
    /\ wanted \in {"none", "window", "function"}
    /\ ownTap \in BOOLEAN
    /\ locked \in BOOLEAN
    /\ covered \in BOOLEAN
    /\ pages \in 0..2
    /\ asked \in BOOLEAN
    /\ focused \in 0..2
    /\ focusedBehind \in BOOLEAN
    /\ display \in BOOLEAN
    /\ told \in BOOLEAN

Init ==
    /\ phase = "idle"
    /\ wanted = "none"
    /\ ownTap = FALSE
    /\ locked \in BOOLEAN
    /\ covered = FALSE
    /\ pages = 0
    /\ asked = FALSE
    /\ focused = 0
    /\ focusedBehind = FALSE
    /\ display = FALSE
    /\ told = FALSE

TapAPlace ==
    /\ phase # "open"
    /\ ~covered
    /\ pages = 0
    /\ phase' = "dialing"
    /\ wanted' \in {"window", "function"}
    /\ ownTap' = TRUE
    /\ UNCHANGED <<locked, covered, pages, asked, focused, focusedBehind, display, told>>

CancelTheTap ==
    /\ phase = "dialing"
    /\ phase' = "idle"
    /\ ownTap' = FALSE
    /\ UNCHANGED <<wanted, locked, covered, pages, asked, focused, focusedBehind, display, told>>

OpenFromAWidget ==
    /\ phase = "idle"
    /\ ~covered
    /\ phase' = "dialing"
    /\ ownTap' = FALSE
    /\ UNCHANGED <<wanted, locked, covered, pages, asked, focused, focusedBehind, display, told>>

OpenAPage ==
    /\ ~covered
    /\ pages = 0
    /\ pages' = 1
    /\ UNCHANGED <<phase, wanted, ownTap, locked, covered, asked, focused, focusedBehind, display, told>>

CloseThePage ==
    /\ pages > 0
    /\ pages' = 0
    /\ UNCHANGED <<phase, wanted, ownTap, locked, covered, asked, focused, focusedBehind, display, told>>

Welcome ==
    /\ phase = "dialing"
    /\ LET place == IF ownTap /\ ~covered THEN wanted ELSE "none"
       IN /\ wanted' = (IF place = "window" THEN "window" ELSE "none")
          /\ asked' = (place = "window")
          /\ display' = (place # "window")
          /\ pages' = (IF place = "function" /\ pages = 0 THEN pages + 1 ELSE pages)
    /\ phase' = "open"
    /\ focused' = 0
    /\ focusedBehind' = FALSE
    /\ told' = FALSE
    /\ UNCHANGED <<ownTap, locked, covered>>

LockTheMac ==
    /\ ~locked
    /\ locked' = TRUE
    /\ UNCHANGED <<phase, wanted, ownTap, covered, pages, asked, focused, focusedBehind, display, told>>

UnlockTheMac ==
    /\ locked
    /\ locked' = FALSE
    /\ asked' = (asked \/ (phase = "open" /\ wanted = "window" /\ ~covered))
    /\ UNCHANGED <<phase, wanted, ownTap, covered, pages, focused, focusedBehind, display, told>>

ApproveTheUnlock ==
    /\ phase = "open"
    /\ locked
    /\ ~covered
    /\ covered' = TRUE
    /\ UNCHANGED <<phase, wanted, ownTap, locked, pages, asked, focused, focusedBehind, display, told>>

CoverTheApp ==
    /\ ~covered
    /\ covered' = TRUE
    /\ wanted' = "none"
    /\ display' = (display \/ (phase = "open" /\ wanted = "window"))
    /\ UNCHANGED <<phase, ownTap, locked, pages, asked, focused, focusedBehind, told>>

ShowTheApp ==
    /\ covered
    /\ covered' = FALSE
    /\ asked' = (asked \/ (phase = "open" /\ wanted = "window" /\ ~locked))
    /\ UNCHANGED <<phase, wanted, ownTap, locked, pages, focused, focusedBehind, display, told>>

ListWithTheWindow ==
    /\ phase = "open"
    /\ asked
    /\ asked' = FALSE
    /\ IF wanted = "window" /\ ~locked /\ ~covered
        THEN /\ focused' = focused + 1
             /\ focusedBehind' = (focusedBehind \/ locked \/ covered)
             /\ wanted' = "none"
        ELSE UNCHANGED <<focused, focusedBehind, wanted>>
    /\ UNCHANGED <<phase, ownTap, locked, covered, pages, display, told>>

ListWithoutTheWindow ==
    /\ phase = "open"
    /\ asked
    /\ asked' = FALSE
    /\ IF wanted = "window" /\ ~locked /\ ~covered
        THEN /\ wanted' = "none"
             /\ display' = TRUE
             /\ told' = TRUE
        ELSE UNCHANGED <<wanted, display, told>>
    /\ UNCHANGED <<phase, ownTap, locked, covered, pages, focused, focusedBehind>>

EndTheSession ==
    /\ phase = "open"
    /\ phase' = "idle"
    /\ wanted' = "none"
    /\ ownTap' = FALSE
    /\ pages' = 0
    /\ asked' = FALSE
    /\ focused' = 0
    /\ focusedBehind' = FALSE
    /\ display' = FALSE
    /\ told' = FALSE
    /\ UNCHANGED <<locked, covered>>

Next ==
    \/ TapAPlace
    \/ CancelTheTap
    \/ OpenFromAWidget
    \/ OpenAPage
    \/ CloseThePage
    \/ Welcome
    \/ LockTheMac
    \/ UnlockTheMac
    \/ ApproveTheUnlock
    \/ CoverTheApp
    \/ ShowTheApp
    \/ ListWithTheWindow
    \/ ListWithoutTheWindow
    \/ EndTheSession

Spec == Init /\ [][Next]_vars /\ WF_vars(ListWithTheWindow \/ ListWithoutTheWindow)

AWindowOpensOneTime == focused <= 1

OnlyItsOwnTapOpensAWindow == focused > 0 => ownTap

NoWindowOpensBehindALock == ~focusedBehind

AMissingWindowGivesTheReason == told => display /\ focused = 0

TheWindowOrTheSavedDisplayShows ==
    phase = "open" /\ wanted = "none" => display \/ focused = 1

AWaitHasItsList ==
    phase = "open" /\ wanted = "window" /\ ~locked /\ ~covered => asked

AnOpenPageStaysAlone == pages <= 1

EachListHasAnAnswer == (phase = "open" /\ asked) ~> (~asked \/ phase # "open")

=============================================================================

--------------------------- MODULE FunctionSearch ---------------------------
EXTENDS Naturals

Functions == {"sound", "lock", "appearance", "pairing"}
NeedsSession == {"sound", "lock"}
NeedsNoSession == {"pairing"}
NeedsControl == {"lock"}
HasAction == {"sound", "lock"}

VARIABLES
    connected,
    viewOnly,
    search,
    page,
    asked,
    marked,
    startedBlocked

vars == <<connected, viewOnly, search, page, asked, marked, startedBlocked>>

IsBlocked(function) ==
    \/ function \in NeedsSession /\ ~connected
    \/ function \in NeedsNoSession /\ connected
    \/ function \in NeedsControl /\ viewOnly

TypeOK ==
    /\ connected \in BOOLEAN
    /\ viewOnly \in BOOLEAN
    /\ search \in BOOLEAN
    /\ page \in Functions \cup {"none", "list"}
    /\ asked \in Functions \cup {"none"}
    /\ marked \in Functions \cup {"none"}
    /\ startedBlocked \in BOOLEAN

Init ==
    /\ connected \in BOOLEAN
    /\ viewOnly \in BOOLEAN
    /\ search = FALSE
    /\ page = "none"
    /\ asked = "none"
    /\ marked = "none"
    /\ startedBlocked = FALSE

ChangeTheMac ==
    /\ page = "none"
    /\ ~search
    /\ connected' \in BOOLEAN
    /\ viewOnly' \in BOOLEAN
    /\ UNCHANGED <<search, page, asked, marked, startedBlocked>>

OpenSearch ==
    /\ page = "none"
    /\ ~search
    /\ search' = TRUE
    /\ UNCHANGED <<connected, viewOnly, page, asked, marked, startedBlocked>>

RunAction(function) ==
    /\ search
    /\ connected
    /\ function \in HasAction
    /\ ~IsBlocked(function)
    /\ search' = FALSE
    /\ startedBlocked' = IsBlocked(function)
    /\ UNCHANGED <<connected, viewOnly, page, asked, marked>>

OpenHome(function) ==
    /\ search
    /\ ~(connected /\ function \in HasAction)
    /\ ~IsBlocked(function)
    /\ search' = FALSE
    /\ page' = function
    /\ asked' = function
    /\ marked' = function
    /\ UNCHANGED <<connected, viewOnly, startedBlocked>>

EndMark ==
    /\ marked # "none"
    /\ marked' = "none"
    /\ UNCHANGED <<connected, viewOnly, search, page, asked, startedBlocked>>

GoBack ==
    /\ page \in Functions
    /\ page' = "list"
    /\ asked' = "none"
    /\ marked' = "none"
    /\ UNCHANGED <<connected, viewOnly, search, startedBlocked>>

OpenByHand(place) ==
    /\ page \in {"none", "list"}
    /\ ~search
    /\ page' = place
    /\ asked' = "none"
    /\ UNCHANGED <<connected, viewOnly, search, marked, startedBlocked>>

ClosePage ==
    /\ page # "none"
    /\ page' = "none"
    /\ asked' = "none"
    /\ marked' = "none"
    /\ UNCHANGED <<connected, viewOnly, search, startedBlocked>>

Next ==
    \/ ChangeTheMac
    \/ OpenSearch
    \/ \E function \in Functions : RunAction(function) \/ OpenHome(function)
    \/ EndMark
    \/ GoBack
    \/ \E place \in Functions \cup {"list"} : OpenByHand(place)
    \/ ClosePage

Spec == Init /\ [][Next]_vars /\ WF_vars(EndMark)

ABlockedFunctionStaysOff == ~startedBlocked

AResultOpensItsOwnPlace == asked # "none" => page = asked

APageOpenedByHandHasNoMark == asked = "none" => marked = "none"

EachMarkGoesAway == (marked # "none") ~> (marked = "none")

=============================================================================

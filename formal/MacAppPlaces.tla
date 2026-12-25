---------------------------- MODULE MacAppPlaces ----------------------------
Panes == {"remoteAccess", "devices", "permissions"}
Functions == {"macName", "pairDevice", "unlock"}

PaneOf(function) ==
    CASE function = "macName" -> "remoteAccess"
      [] function = "pairDevice" -> "devices"
      [] function = "unlock" -> "permissions"

VARIABLES
    pane,
    marked,
    rows,
    signedIn,
    sheet

vars == <<pane, marked, rows, signedIn, sheet>>

TypeOK ==
    /\ pane \in Panes \cup {"none"}
    /\ marked \in Functions \cup {"none"}
    /\ rows \subseteq Functions
    /\ signedIn \in BOOLEAN
    /\ sheet \in BOOLEAN

Init ==
    /\ pane = "none"
    /\ marked = "none"
    /\ rows = Functions
    /\ signedIn = TRUE
    /\ sheet = FALSE

OpenFunction(function) ==
    /\ pane' = PaneOf(function)
    /\ marked' = function
    /\ sheet' = FALSE
    /\ UNCHANGED <<rows, signedIn>>

OpenPane(place) ==
    /\ ~sheet
    /\ pane' = place
    /\ marked' = "none"
    /\ UNCHANGED <<rows, signedIn, sheet>>

OpenPairDevice ==
    /\ pane' = "devices"
    /\ marked' = "none"
    /\ sheet' = TRUE
    /\ UNCHANGED <<rows, signedIn>>

ClosePairDevice ==
    /\ sheet
    /\ sheet' = FALSE
    /\ UNCHANGED <<pane, marked, rows, signedIn>>

EndMark ==
    /\ marked \in rows
    /\ marked' = "none"
    /\ UNCHANGED <<pane, rows, signedIn, sheet>>

ChangeSignIn ==
    /\ signedIn' = ~signedIn
    /\ rows' = Functions
    /\ UNCHANGED <<pane, marked, sheet>>

CloseWindow ==
    /\ pane # "none"
    /\ pane' = "none"
    /\ marked' = "none"
    /\ sheet' = FALSE
    /\ UNCHANGED <<rows, signedIn>>

Next ==
    \/ \E function \in Functions : OpenFunction(function)
    \/ \E place \in Panes : OpenPane(place)
    \/ OpenPairDevice
    \/ ClosePairDevice
    \/ EndMark
    \/ ChangeSignIn
    \/ CloseWindow

Spec == Init /\ [][Next]_vars /\ WF_vars(EndMark)

AResultShowsItsPane == marked # "none" => pane = PaneOf(marked)

EachMarkHasItsRow == marked # "none" => marked \in rows

PairDeviceSitsOnDevices == sheet => pane = "devices"

EachMarkGoesAway == (marked # "none") ~> (marked = "none")

=============================================================================

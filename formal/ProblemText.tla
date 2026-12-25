---------------------------- MODULE ProblemText ----------------------------
VARIABLES
    screen,
    raw,
    connected,
    rawOnScreen

vars == <<screen, raw, connected, rawOnScreen>>

TypeOK ==
    /\ screen \in {"nothing", "twoSentences"}
    /\ raw \in {"none", "beforeSession", "inSession"}
    /\ connected \in BOOLEAN
    /\ rawOnScreen \in BOOLEAN

Init ==
    /\ screen = "nothing"
    /\ raw = "none"
    /\ connected = FALSE
    /\ rawOnScreen = FALSE

ShowProblem ==
    /\ screen' = "twoSentences"
    /\ raw' = IF connected THEN "inSession" ELSE "beforeSession"
    /\ rawOnScreen' = FALSE
    /\ UNCHANGED connected

Refuse ==
    /\ screen' = "twoSentences"
    /\ UNCHANGED <<raw, connected, rawOnScreen>>

Connect ==
    /\ ~connected
    /\ connected' = TRUE
    /\ screen' = "nothing"
    /\ raw' = "none"
    /\ UNCHANGED rawOnScreen

EndSession ==
    /\ connected
    /\ connected' = FALSE
    /\ UNCHANGED <<screen, raw, rawOnScreen>>

CloseTheText ==
    /\ screen = "twoSentences"
    /\ screen' = "nothing"
    /\ UNCHANGED <<raw, connected, rawOnScreen>>

StopTheApp ==
    /\ screen' = "nothing"
    /\ raw' = "none"
    /\ connected' = FALSE
    /\ rawOnScreen' = FALSE

Next ==
    \/ ShowProblem
    \/ Refuse
    \/ Connect
    \/ EndSession
    \/ CloseTheText
    \/ StopTheApp

Spec == Init /\ [][Next]_vars

NoRawErrorOnTheScreen == ~rawOnScreen

AGoodConnectionDeletesTheOldError == connected => raw # "beforeSession"

=============================================================================

-------------------------- MODULE OnlyThisDisplay --------------------------
EXTENDS Integers

VARIABLES host, display, pipe, helper, screens, hasPersonEnded

vars == <<host, display, pipe, helper, screens, hasPersonEnded>>

TypeOK ==
    /\ host \in {"running", "dead"}
    /\ display \in BOOLEAN
    /\ pipe \in {"none", "open", "closed"}
    /\ helper \in {"none", "starting", "holding", "ended"}
    /\ screens \in {"own", "mirror"}
    /\ hasPersonEnded \in BOOLEAN

Init ==
    /\ host = "running"
    /\ display = FALSE
    /\ pipe = "none"
    /\ helper = "none"
    /\ screens = "own"
    /\ hasPersonEnded = FALSE

CreateDisplay ==
    /\ host = "running"
    /\ ~display
    /\ display' = TRUE
    /\ UNCHANGED <<host, pipe, helper, screens, hasPersonEnded>>

TurnOn ==
    /\ host = "running"
    /\ display
    /\ helper \in {"none", "ended"}
    /\ pipe # "open"
    /\ pipe' = "open"
    /\ helper' = "starting"
    /\ hasPersonEnded' = FALSE
    /\ UNCHANGED <<host, display, screens>>

MirrorTheScreens ==
    /\ helper = "starting"
    /\ pipe = "open"
    /\ screens' = "mirror"
    /\ helper' = "holding"
    /\ UNCHANGED <<host, display, pipe, hasPersonEnded>>

PersonEndsTheMirror ==
    /\ screens = "mirror"
    /\ screens' = "own"
    /\ hasPersonEnded' = TRUE
    /\ UNCHANGED <<host, display, pipe, helper>>

HelperSeesThePerson ==
    /\ helper = "holding"
    /\ screens = "own"
    /\ helper' = "ended"
    /\ pipe' = "closed"
    /\ screens' = "own"
    /\ UNCHANGED <<host, display, hasPersonEnded>>

LetGo ==
    /\ host = "running"
    /\ pipe = "open"
    /\ pipe' = "closed"
    /\ UNCHANGED <<host, display, helper, screens, hasPersonEnded>>

ReleaseDisplay ==
    /\ host = "running"
    /\ display
    /\ pipe # "open"
    /\ display' = FALSE
    /\ UNCHANGED <<host, pipe, helper, screens, hasPersonEnded>>

HostDies ==
    /\ host = "running"
    /\ host' = "dead"
    /\ display' = FALSE
    /\ pipe' = IF pipe = "open" THEN "closed" ELSE pipe
    /\ UNCHANGED <<helper, screens, hasPersonEnded>>

HelperReturnsTheLayout ==
    /\ pipe = "closed"
    /\ helper \in {"starting", "holding"}
    /\ screens' = "own"
    /\ helper' = "ended"
    /\ UNCHANGED <<host, display, pipe, hasPersonEnded>>

Rest ==
    /\ host = "dead"
    /\ UNCHANGED vars

Next ==
    \/ CreateDisplay
    \/ TurnOn
    \/ MirrorTheScreens
    \/ PersonEndsTheMirror
    \/ HelperSeesThePerson
    \/ LetGo
    \/ ReleaseDisplay
    \/ HostDies
    \/ HelperReturnsTheLayout
    \/ Rest

Spec ==
    /\ Init
    /\ [][Next]_vars
    /\ WF_vars(MirrorTheScreens)
    /\ WF_vars(HelperSeesThePerson)
    /\ WF_vars(HelperReturnsTheLayout)

AMirrorHasAHelper == screens = "mirror" => helper = "holding"

ThePersonAtTheMacWins == hasPersonEnded => screens = "own"

TheLayoutReturnsFirst == host = "running" /\ pipe = "open" => display

ADeadHostHoldsNoPipe == host = "dead" => pipe # "open"

EachHostEndReturnsTheLayout == host = "dead" ~> screens = "own"

EachLetGoReturnsTheLayout == pipe = "closed" ~> screens = "own"

=============================================================================

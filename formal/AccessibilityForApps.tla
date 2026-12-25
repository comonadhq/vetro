---- MODULE AccessibilityForApps ----
VARIABLES access, isFrontChosen, known, isForcedViewOnly, hasReason, isFresh, wasPressed

vars == <<access, isFrontChosen, known, isForcedViewOnly, hasReason, isFresh, wasPressed>>

Levels == {"none", "some", "all"}

TypeOK ==
    /\ access \in Levels
    /\ known \in Levels
    /\ {isFrontChosen, isForcedViewOnly, hasReason, isFresh, wasPressed} \subseteq BOOLEAN

IsBlocked(level, isChosen) == level = "none" \/ (level = "some" /\ ~isChosen)

Init ==
    /\ access \in Levels
    /\ isFrontChosen \in BOOLEAN
    /\ known = access
    /\ isForcedViewOnly = (access = "none")
    /\ hasReason = IsBlocked(access, isFrontChosen)
    /\ isFresh = TRUE
    /\ wasPressed = FALSE

Look ==
    /\ known' = access'
    /\ isForcedViewOnly' = (access' = "none")
    /\ hasReason' = IsBlocked(access', isFrontChosen')
    /\ isFresh' = TRUE

ChangeAccess ==
    /\ access' \in Levels
    /\ isFrontChosen' \in BOOLEAN
    /\ wasPressed' = FALSE
    /\ \/ Look
       \/ isFresh' = FALSE /\ UNCHANGED <<known, isForcedViewOnly, hasReason>>

SwitchApp ==
    /\ isFrontChosen' \in BOOLEAN
    /\ wasPressed' = FALSE
    /\ UNCHANGED access
    /\ LET looksAgain == known = "some" \/ (known = "none" /\ access # "none")
       IN IF looksAgain
          THEN Look
          ELSE UNCHANGED <<known, isForcedViewOnly, hasReason, isFresh>>

Press ==
    /\ known # "none"
    /\ wasPressed' = TRUE
    /\ UNCHANGED <<access, isFrontChosen>>
    /\ IF access = "none"
       THEN Look
       ELSE /\ hasReason' = (hasReason /\ IsBlocked(access, isFrontChosen))
            /\ UNCHANGED <<known, isForcedViewOnly, isFresh>>

Recheck ==
    /\ wasPressed' = FALSE
    /\ UNCHANGED <<access, isFrontChosen>>
    /\ Look

Next == ChangeAccess \/ SwitchApp \/ Press \/ Recheck

Spec == Init /\ [][Next]_vars

FullAccessShowsNothing == known = "all" => ~hasReason

SomeAppsNeverForceViewOnly == isForcedViewOnly <=> known = "none"

AFreshReasonIsTrue == isFresh => hasReason = IsBlocked(access, isFrontChosen)

APressEndsAnOldReason == wasPressed /\ hasReason => IsBlocked(access, isFrontChosen)
====

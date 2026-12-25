------------------------- MODULE FirstMessageSafety -------------------------
EXTENDS Integers

CONSTANTS Life, MaxStep

Routes == {1, 2}
Answers == {"none", "forged", "refused", "accepted"}
Endings == {"open", "paired", "refused", "noRoute"}

VARIABLES
    route,
    answer,
    ending,
    decision,
    isSigned,
    hasDecided,
    age,
    wall,
    isShown,
    usedOldCode,
    isSpent

vars == <<route, answer, ending, decision, isSigned, hasDecided, age, wall, isShown, usedOldCode, isSpent>>

TypeOK ==
    /\ route \in Routes \cup {3}
    /\ answer \in Answers
    /\ ending \in Endings
    /\ decision \in {"yes", "no"}
    /\ isSigned \in BOOLEAN
    /\ hasDecided \in BOOLEAN
    /\ age \in 0..(Life + 2)
    /\ wall \in -MaxStep..(Life + 2)
    /\ isShown \in BOOLEAN
    /\ usedOldCode \in BOOLEAN
    /\ isSpent \in BOOLEAN

Init ==
    /\ route = 1
    /\ answer = "none"
    /\ ending = "open"
    /\ decision \in {"yes", "no"}
    /\ isSigned = FALSE
    /\ hasDecided = FALSE
    /\ age = 0
    /\ wall = 0
    /\ isShown = TRUE
    /\ usedOldCode = FALSE
    /\ isSpent = FALSE

IsLive == age < Life /\ wall < Life

ForgeAnswer ==
    /\ ending = "open"
    /\ route = 1
    /\ answer = "none"
    /\ answer' = "forged"
    /\ isSigned' = FALSE
    /\ UNCHANGED <<route, ending, decision, hasDecided, age, wall, isShown, usedOldCode, isSpent>>

CopyFirstMessage ==
    /\ ending = "open"
    /\ IsLive
    /\ isSpent' = isSpent
    /\ UNCHANGED <<route, answer, ending, decision, isSigned, hasDecided, age, wall, isShown, usedOldCode>>

AnswerOfTheHost ==
    /\ ending = "open"
    /\ route = 2
    /\ answer = "none"
    /\ IF IsLive /\ ~isSpent
       THEN /\ answer' = IF decision = "yes" THEN "accepted" ELSE "refused"
            /\ isSigned' = TRUE
            /\ hasDecided' = TRUE
            /\ usedOldCode' = (usedOldCode \/ age >= Life)
            /\ isSpent' = TRUE
       ELSE /\ answer' = "forged"
            /\ isSigned' = FALSE
            /\ UNCHANGED <<hasDecided, usedOldCode, isSpent>>
    /\ UNCHANGED <<route, ending, decision, age, wall, isShown>>

ReadAnswer ==
    /\ ending = "open"
    /\ answer # "none"
    /\ IF isSigned
       THEN /\ ending' = IF answer = "accepted" THEN "paired" ELSE "refused"
            /\ UNCHANGED route
       ELSE /\ route' = route + 1
            /\ ending' = IF route = 2 THEN "noRoute" ELSE "open"
    /\ answer' = "none"
    /\ UNCHANGED <<decision, isSigned, hasDecided, age, wall, isShown, usedOldCode, isSpent>>

PassTime ==
    /\ age < Life + 2
    /\ age' = age + 1
    /\ wall' = wall + 1
    /\ isShown' = (isShown /\ age + 1 < Life)
    /\ UNCHANGED <<route, answer, ending, decision, isSigned, hasDecided, usedOldCode, isSpent>>

ClockGoesBack ==
    /\ wall = age
    /\ wall' = wall - MaxStep
    /\ UNCHANGED <<route, answer, ending, decision, isSigned, hasDecided, age, isShown, usedOldCode, isSpent>>

Rest ==
    /\ ending # "open"
    /\ UNCHANGED vars

Next ==
    \/ ForgeAnswer
    \/ CopyFirstMessage
    \/ AnswerOfTheHost
    \/ ReadAnswer
    \/ PassTime
    \/ ClockGoesBack
    \/ Rest

Spec == Init /\ [][Next]_vars

AForgedAnswerEndsNothing == ending = "refused" => (route = 2 /\ decision = "no")

ADecisionReachesThePhone == hasDecided => ending # "noRoute"

AnOldCodeIsDead == ~usedOldCode

ACopySpendsNoCode == isSpent => hasDecided

TheMacShowsNoOldCode == isShown => age < Life

=============================================================================

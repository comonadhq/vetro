----------------------------- MODULE LeaveField -----------------------------
EXTENDS Naturals

CONSTANT Changes

Requests == 1..2

VARIABLES
    isOpenMac,
    isFieldOpen,
    staysOpen,
    changes,
    asked,
    running,
    stage,
    fronts,
    answers,
    changedAClosedMac,
    saidLeftTooEarly

vars == <<isOpenMac, isFieldOpen, staysOpen, changes, asked, running, stage, fronts, answers,
          changedAClosedMac, saidLeftTooEarly>>

TypeOK ==
    /\ isOpenMac \in BOOLEAN
    /\ isFieldOpen \in BOOLEAN
    /\ staysOpen \in BOOLEAN
    /\ changes \in 0..Changes
    /\ asked \in 0..2
    /\ running \in 0..2
    /\ stage \in {"rest", "check", "look"}
    /\ fronts \in [Requests -> 0..2]
    /\ answers \in [Requests -> {"none", "left", "stillOpen", "refused"}]
    /\ changedAClosedMac \in BOOLEAN
    /\ saidLeftTooEarly \in BOOLEAN

Init ==
    /\ isOpenMac = TRUE
    /\ isFieldOpen = TRUE
    /\ staysOpen \in BOOLEAN
    /\ changes = 0
    /\ asked = 0
    /\ running = 0
    /\ stage = "rest"
    /\ fronts = [n \in Requests |-> 0]
    /\ answers = [n \in Requests |-> "none"]
    /\ changedAClosedMac = FALSE
    /\ saidLeftTooEarly = FALSE

ChangeTheMac ==
    /\ changes < Changes
    /\ changes' = changes + 1
    /\ \/ /\ isOpenMac' = ~isOpenMac
          /\ UNCHANGED isFieldOpen
       \/ /\ isFieldOpen' = ~isFieldOpen
          /\ UNCHANGED isOpenMac
    /\ UNCHANGED <<staysOpen, asked, running, stage, fronts, answers, changedAClosedMac, saidLeftTooEarly>>

Ask ==
    /\ asked < 2
    /\ asked' = asked + 1
    /\ IF running = 0
       THEN /\ running' = asked'
            /\ stage' = "check"
            /\ UNCHANGED answers
       ELSE /\ answers' = [answers EXCEPT ![asked'] = "refused"]
            /\ UNCHANGED <<running, stage>>
    /\ UNCHANGED <<isOpenMac, isFieldOpen, staysOpen, changes, fronts, changedAClosedMac, saidLeftTooEarly>>

Refuse ==
    /\ stage = "check"
    /\ ~(isOpenMac /\ isFieldOpen)
    /\ answers' = [answers EXCEPT ![running] = "refused"]
    /\ running' = 0
    /\ stage' = "rest"
    /\ UNCHANGED <<isOpenMac, isFieldOpen, staysOpen, changes, asked, fronts, changedAClosedMac, saidLeftTooEarly>>

BringTheNextApp ==
    /\ stage = "check"
    /\ isOpenMac /\ isFieldOpen
    /\ fronts' = [fronts EXCEPT ![running] = @ + 1]
    /\ changedAClosedMac' = (changedAClosedMac \/ ~(isOpenMac /\ isFieldOpen))
    /\ isFieldOpen' = staysOpen
    /\ stage' = "look"
    /\ UNCHANGED <<isOpenMac, staysOpen, changes, asked, running, answers, saidLeftTooEarly>>

LookAtTheField ==
    /\ stage = "look"
    /\ answers' = [answers EXCEPT ![running] = IF isFieldOpen THEN "stillOpen" ELSE "left"]
    /\ saidLeftTooEarly' = (saidLeftTooEarly \/ (answers'[running] = "left" /\ isFieldOpen))
    /\ running' = 0
    /\ stage' = "rest"
    /\ UNCHANGED <<isOpenMac, isFieldOpen, staysOpen, changes, asked, fronts, changedAClosedMac>>

Rest ==
    /\ asked = 2
    /\ running = 0
    /\ UNCHANGED vars

Next ==
    \/ ChangeTheMac
    \/ Ask
    \/ Refuse
    \/ BringTheNextApp
    \/ LookAtTheField
    \/ Rest

Spec ==
    /\ Init
    /\ [][Next]_vars
    /\ WF_vars(Refuse \/ BringTheNextApp)
    /\ WF_vars(LookAtTheField)

OnlyAnOpenMacChangesItsFront == ~changedAClosedMac

OneChangeForEachRequest == \A n \in Requests : fronts[n] <= 1

LeftMeansThatTheFieldClosed == ~saidLeftTooEarly

EachRequestGetsAnAnswer == \A n \in Requests : (asked >= n) ~> (answers[n] # "none")

=============================================================================

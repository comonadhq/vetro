------------------------------ MODULE ThumbRest ------------------------------
EXTENDS Naturals

CONSTANTS RestTime, CauseLimit

VARIABLES fingers, phase, clock, keys, wanted, before, sent, complete, undone, causes

vars == <<fingers, phase, clock, keys, wanted, before, sent, complete, undone, causes>>

Phases == {"idle", "one", "resting", "rested", "over"}

TypeOK ==
    /\ fingers \in 0..3
    /\ phase \in Phases
    /\ clock \in 0..RestTime
    /\ keys \in BOOLEAN
    /\ wanted \in BOOLEAN
    /\ before \in BOOLEAN
    /\ sent \in BOOLEAN
    /\ complete \in BOOLEAN
    /\ undone \in BOOLEAN
    /\ causes \in 0..CauseLimit

Init ==
    /\ fingers = 0
    /\ phase = "idle"
    /\ clock = 0
    /\ keys \in BOOLEAN
    /\ wanted = FALSE
    /\ before = FALSE
    /\ sent = FALSE
    /\ complete = FALSE
    /\ undone = FALSE
    /\ causes = 0

FirstLands ==
    /\ fingers = 0
    /\ fingers' = 1
    /\ phase' = "one"
    /\ sent' = FALSE
    /\ complete' = FALSE
    /\ UNCHANGED <<clock, keys, wanted, before, undone, causes>>

SecondLands ==
    /\ phase = "one"
    /\ fingers = 1
    /\ fingers' = 2
    /\ phase' \in {"resting", "over"}
    /\ clock' = 0
    /\ wanted' = ~keys
    /\ UNCHANGED <<keys, before, sent, complete, undone, causes>>

ThirdLands ==
    /\ fingers = 2
    /\ fingers' = 3
    /\ phase' = "over"
    /\ UNCHANGED <<clock, keys, wanted, before, sent, complete, undone, causes>>

TimePasses ==
    /\ phase = "resting"
    /\ clock < RestTime
    /\ clock' = clock + 1
    /\ UNCHANGED <<fingers, phase, keys, wanted, before, sent, complete, undone, causes>>

RestCompletes ==
    /\ phase = "resting"
    /\ clock = RestTime
    /\ phase' = "rested"
    /\ before' = keys
    /\ keys' = wanted
    /\ complete' = TRUE
    /\ undone' = FALSE
    /\ UNCHANGED <<fingers, clock, wanted, sent, causes>>

ThumbMoves ==
    /\ phase \in {"one", "resting", "rested"}
    /\ phase' = "over"
    /\ sent' = TRUE
    /\ keys' = IF phase = "rested" THEN before ELSE keys
    /\ undone' = (phase = "rested")
    /\ complete' = FALSE
    /\ UNCHANGED <<fingers, clock, wanted, before, causes>>

ThumbLifts ==
    /\ fingers > 0
    /\ fingers' = fingers - 1
    /\ phase' = IF fingers = 1 THEN "idle" ELSE "over"
    /\ sent' = (sent \/ phase \in {"one", "resting"})
    /\ UNCHANGED <<clock, keys, wanted, before, complete, undone, causes>>

OtherCause ==
    /\ causes < CauseLimit
    /\ phase \in {"idle", "resting"}
    /\ causes' = causes + 1
    /\ keys' \in BOOLEAN
    /\ undone' = FALSE
    /\ UNCHANGED <<fingers, phase, clock, wanted, before, sent, complete>>

Next ==
    \/ FirstLands
    \/ SecondLands
    \/ ThirdLands
    \/ TimePasses
    \/ RestCompletes
    \/ ThumbMoves
    \/ ThumbLifts
    \/ OtherCause

Spec == Init /\ [][Next]_vars /\ WF_vars(TimePasses) /\ WF_vars(RestCompletes)

ARestSendsNothing == complete => ~sent

ARestSetsTheKeys == phase = "rested" => keys = wanted

AMoveBringsTheOldFormBack == undone => keys = before

ARestEnds == (phase = "resting") ~> (phase # "resting")
=============================================================================

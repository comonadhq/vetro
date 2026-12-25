------------------------------ MODULE DragLock ------------------------------
EXTENDS Naturals

CONSTANTS EventLimit, SilenceLimit

VARIABLES hold, finger, macButton, pressed, releases, presses, online, silence, clicks, events

vars == <<hold, finger, macButton, pressed, releases, presses, online, silence, clicks, events>>

Holds == {"none", "ready", "locked", "key"}

TypeOK ==
    /\ hold \in Holds
    /\ finger \in BOOLEAN
    /\ macButton \in BOOLEAN
    /\ pressed \in BOOLEAN
    /\ releases \in 0..EventLimit
    /\ presses \in 0..EventLimit
    /\ online \in BOOLEAN
    /\ silence \in 0..SilenceLimit
    /\ clicks \in 0..EventLimit
    /\ events \in 0..EventLimit

Init ==
    /\ hold = "none"
    /\ finger = FALSE
    /\ macButton = FALSE
    /\ pressed = FALSE
    /\ releases = 0
    /\ presses = 0
    /\ online = TRUE
    /\ silence = 0
    /\ clicks = 0
    /\ events = 0

HoldUntilLocked ==
    /\ online
    /\ events < EventLimit
    /\ hold = "none"
    /\ hold' = "ready"
    /\ finger' = TRUE
    /\ events' = events + 1
    /\ UNCHANGED <<macButton, pressed, releases, presses, online, silence, clicks>>

Slide ==
    /\ online
    /\ events < EventLimit
    /\ hold \in {"ready", "locked"}
    /\ finger' = TRUE
    /\ hold' = "locked"
    /\ macButton' = TRUE
    /\ pressed' = TRUE
    /\ presses' = IF hold = "ready" THEN presses + 1 ELSE presses
    /\ silence' = 0
    /\ events' = events + 1
    /\ UNCHANGED <<releases, online, clicks>>

LiftFinger ==
    /\ finger
    /\ finger' = FALSE
    /\ UNCHANGED <<hold, macButton, pressed, releases, presses, online, silence, clicks, events>>

TapToDrop ==
    /\ online
    /\ events < EventLimit
    /\ ~finger
    /\ hold \in {"ready", "locked"}
    /\ hold' = "none"
    /\ macButton' = FALSE
    /\ pressed' = FALSE
    /\ releases' = IF hold = "locked" THEN releases + 1 ELSE releases
    /\ clicks' = clicks
    /\ events' = events + 1
    /\ UNCHANGED <<finger, presses, online, silence>>

SpaceTakesOver ==
    /\ online
    /\ events < EventLimit
    /\ hold = "locked"
    /\ hold' = "key"
    /\ presses' = presses
    /\ events' = events + 1
    /\ UNCHANGED <<finger, macButton, pressed, releases, online, silence, clicks>>

SpaceUp ==
    /\ online
    /\ hold = "key"
    /\ hold' = "none"
    /\ macButton' = FALSE
    /\ pressed' = FALSE
    /\ releases' = releases + 1
    /\ UNCHANGED <<finger, presses, online, silence, clicks, events>>

EndByTheApp ==
    /\ online
    /\ events < EventLimit
    /\ hold # "none"
    /\ hold' = "none"
    /\ finger' = FALSE
    /\ macButton' = FALSE
    /\ pressed' = FALSE
    /\ releases' = IF pressed THEN releases + 1 ELSE releases
    /\ events' = events + 1
    /\ UNCHANGED <<presses, online, silence, clicks>>

LoseConnection ==
    /\ online
    /\ online' = FALSE
    /\ UNCHANGED <<hold, finger, macButton, pressed, releases, presses, silence, clicks, events>>

ConnectAgain ==
    /\ ~online
    /\ events < EventLimit
    /\ online' = TRUE
    /\ hold' = "none"
    /\ finger' = FALSE
    /\ pressed' = FALSE
    /\ macButton' = FALSE
    /\ releases' = IF macButton THEN releases + 1 ELSE releases
    /\ silence' = 0
    /\ events' = events + 1
    /\ UNCHANGED <<presses, clicks>>

SecondOfSilence ==
    /\ ~online
    /\ macButton
    /\ silence < SilenceLimit
    /\ silence' = silence + 1
    /\ UNCHANGED <<hold, finger, macButton, pressed, releases, presses, online, clicks, events>>

HostReleases ==
    /\ ~online
    /\ macButton
    /\ silence = SilenceLimit
    /\ macButton' = FALSE
    /\ releases' = releases + 1
    /\ UNCHANGED <<hold, finger, pressed, presses, online, silence, clicks, events>>

Rest ==
    /\ events = EventLimit
    /\ UNCHANGED vars

Next ==
    \/ HoldUntilLocked
    \/ Slide
    \/ LiftFinger
    \/ TapToDrop
    \/ SpaceTakesOver
    \/ SpaceUp
    \/ EndByTheApp
    \/ LoseConnection
    \/ ConnectAgain
    \/ SecondOfSilence
    \/ HostReleases
    \/ Rest

Spec == Init /\ [][Next]_vars /\ WF_vars(SecondOfSilence) /\ WF_vars(HostReleases)

EachPressHasOneRelease == presses = releases + (IF macButton THEN 1 ELSE 0)

ALockWithNoSlideSendsNothing == hold = "ready" => ~macButton

TheMacHoldsOnlyAKnownButton == macButton /\ online => hold \in {"locked", "key"}

ADropGivesNoClick == clicks = 0

ASilentPhoneLosesTheButton == (~online /\ macButton) ~> ~macButton
=============================================================================

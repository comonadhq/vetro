---- MODULE FirstPractice ----
EXTENDS Naturals

CONSTANTS EventLimit, Steps

VARIABLES connected, hidden, practice, stepsLeft, saved, waiting, hintShows, events, startedAgain, coveredPractice

vars == <<connected, hidden, practice, stepsLeft, saved, waiting, hintShows, events, startedAgain, coveredPractice>>

Init ==
    /\ connected = FALSE
    /\ hidden = FALSE
    /\ practice = FALSE
    /\ stepsLeft = Steps
    /\ saved = FALSE
    /\ waiting = FALSE
    /\ hintShows = 0
    /\ events = 0
    /\ startedAgain = FALSE
    /\ coveredPractice = FALSE

StartSession ==
    /\ events < EventLimit
    /\ ~connected
    /\ connected' = TRUE
    /\ practice' = ~saved
    /\ waiting' = FALSE
    /\ startedAgain' = (startedAgain \/ (saved /\ practice'))
    /\ events' = events + 1
    /\ UNCHANGED <<hidden, stepsLeft, saved, hintShows, coveredPractice>>

EndSession ==
    /\ connected
    /\ connected' = FALSE
    /\ UNCHANGED <<hidden, practice, stepsLeft, saved, waiting, hintShows, events, startedAgain, coveredPractice>>

RestartApp ==
    /\ events < EventLimit
    /\ ~connected
    /\ practice' = FALSE
    /\ stepsLeft' = Steps
    /\ waiting' = FALSE
    /\ events' = events + 1
    /\ UNCHANGED <<connected, hidden, saved, hintShows, startedAgain, coveredPractice>>

LockOrBlock ==
    /\ events < EventLimit
    /\ ~hidden
    /\ hidden' = TRUE
    /\ events' = events + 1
    /\ UNCHANGED <<connected, practice, stepsLeft, saved, waiting, hintShows, startedAgain, coveredPractice>>

EndOfLockOrBlock ==
    /\ hidden
    /\ hidden' = FALSE
    /\ UNCHANGED <<connected, practice, stepsLeft, saved, waiting, hintShows, events, startedAgain, coveredPractice>>

SendInput ==
    /\ connected
    /\ ~hidden
    /\ practice
    /\ stepsLeft > 0
    /\ stepsLeft' = stepsLeft - 1
    /\ saved' = (saved \/ stepsLeft' = 0)
    /\ UNCHANGED <<connected, hidden, practice, waiting, hintShows, events, startedAgain, coveredPractice>>

CloseCard ==
    /\ connected
    /\ ~hidden
    /\ practice
    /\ practice' = FALSE
    /\ saved' = TRUE
    /\ UNCHANGED <<connected, hidden, stepsLeft, waiting, hintShows, events, startedAgain, coveredPractice>>

UseTool ==
    /\ events < EventLimit
    /\ connected
    /\ ~hidden
    /\ saved
    /\ hintShows = 0
    /\ waiting' = TRUE
    /\ events' = events + 1
    /\ UNCHANGED <<connected, hidden, practice, stepsLeft, saved, hintShows, startedAgain, coveredPractice>>

ShowHint ==
    /\ waiting
    /\ connected
    /\ ~hidden
    /\ ~practice
    /\ waiting' = FALSE
    /\ hintShows' = hintShows + 1
    /\ coveredPractice' = (coveredPractice \/ practice)
    /\ UNCHANGED <<connected, hidden, practice, stepsLeft, saved, events, startedAgain>>

Rest ==
    /\ events = EventLimit
    /\ UNCHANGED vars

Next ==
    \/ StartSession
    \/ EndSession
    \/ RestartApp
    \/ LockOrBlock
    \/ EndOfLockOrBlock
    \/ SendInput
    \/ CloseCard
    \/ UseTool
    \/ ShowHint
    \/ Rest

LastCardCloses == stepsLeft = 0 /\ CloseCard

Spec == Init /\ [][Next]_vars /\ WF_vars(ShowHint) /\ WF_vars(LastCardCloses)

TypeOK ==
    /\ connected \in BOOLEAN
    /\ hidden \in BOOLEAN
    /\ practice \in BOOLEAN
    /\ stepsLeft \in 0..Steps
    /\ saved \in BOOLEAN
    /\ waiting \in BOOLEAN
    /\ hintShows \in 0..EventLimit
    /\ events \in 0..EventLimit
    /\ startedAgain \in BOOLEAN
    /\ coveredPractice \in BOOLEAN

AnEndedPracticeStaysEnded == ~startedAgain
AllStepsEndThePractice == stepsLeft = 0 => saved
AHintWaitsForThePractice == ~coveredPractice
AHintShowsOneTime == hintShows <= 1
AUsedToolGetsItsHint == waiting ~> (~waiting \/ hidden \/ ~connected)

====

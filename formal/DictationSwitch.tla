-------------------------- MODULE DictationSwitch --------------------------
EXTENDS Naturals

CONSTANT EventLimit

VARIABLES state, restart, stopped, spoken, sent, microphones, startAfterStop, agreed, loading, events

vars == <<state, restart, stopped, spoken, sent, microphones, startAfterStop, agreed, loading, events>>

TypeOK ==
    /\ state \in {"idle", "preparing", "listening", "finishing"}
    /\ restart \in BOOLEAN
    /\ stopped \in BOOLEAN
    /\ spoken \in 0..EventLimit
    /\ sent \in 0..(2 * EventLimit)
    /\ microphones \in 0..2
    /\ startAfterStop \in BOOLEAN
    /\ agreed \in BOOLEAN
    /\ loading \in BOOLEAN
    /\ events \in 0..EventLimit

Init ==
    /\ state = "idle"
    /\ restart = FALSE
    /\ stopped = FALSE
    /\ spoken = 0
    /\ sent = 0
    /\ microphones = 0
    /\ startAfterStop = FALSE
    /\ agreed = FALSE
    /\ loading = FALSE
    /\ events = 0

PersonStarts ==
    /\ events < EventLimit
    /\ state = "idle"
    /\ ~restart
    /\ state' = "preparing"
    /\ stopped' = FALSE
    /\ events' = events + 1
    /\ UNCHANGED <<restart, spoken, sent, microphones, startAfterStop, agreed, loading>>

MicrophoneOpens ==
    /\ state = "preparing"
    /\ ~restart
    /\ state' = "listening"
    /\ microphones' = microphones + 1
    /\ UNCHANGED <<restart, stopped, spoken, sent, startAfterStop, agreed, loading, events>>

Speak ==
    /\ events < EventLimit
    /\ state = "listening"
    /\ spoken = sent
    /\ spoken' = spoken + 1
    /\ events' = events + 1
    /\ UNCHANGED <<state, restart, stopped, sent, microphones, startAfterStop, agreed, loading>>

ChangeLanguage ==
    /\ events < EventLimit
    /\ state \in {"preparing", "listening", "finishing"}
    /\ ~stopped
    /\ restart' = TRUE
    /\ state' = IF state = "preparing" THEN "idle" ELSE "finishing"
    /\ microphones' = 0
    /\ events' = events + 1
    /\ UNCHANGED <<stopped, spoken, sent, startAfterStop, agreed, loading>>

Finish ==
    /\ state = "finishing"
    /\ sent' = spoken
    /\ state' = "idle"
    /\ microphones' = 0
    /\ UNCHANGED <<restart, stopped, spoken, startAfterStop, agreed, loading, events>>

StartAgain ==
    /\ state = "idle"
    /\ restart
    /\ restart' = FALSE
    /\ state' = "preparing"
    /\ startAfterStop' = (startAfterStop \/ stopped)
    /\ UNCHANGED <<stopped, spoken, sent, microphones, agreed, loading, events>>

Stop ==
    /\ events < EventLimit
    /\ restart \/ state # "idle"
    /\ stopped' = TRUE
    /\ restart' = FALSE
    /\ state' = IF state \in {"listening", "finishing"} THEN "finishing" ELSE "idle"
    /\ microphones' = 0
    /\ events' = events + 1
    /\ UNCHANGED <<spoken, sent, startAfterStop, agreed, loading>>

Agree ==
    /\ events < EventLimit
    /\ ~agreed
    /\ agreed' = TRUE
    /\ events' = events + 1
    /\ UNCHANGED <<state, restart, stopped, spoken, sent, microphones, startAfterStop, loading>>

Load ==
    /\ agreed
    /\ ~loading
    /\ loading' = TRUE
    /\ UNCHANGED <<state, restart, stopped, spoken, sent, microphones, startAfterStop, agreed, events>>

Rest ==
    /\ events = EventLimit
    /\ UNCHANGED vars

Next ==
    \/ PersonStarts
    \/ MicrophoneOpens
    \/ Speak
    \/ ChangeLanguage
    \/ Finish
    \/ StartAgain
    \/ Stop
    \/ Agree
    \/ Load
    \/ Rest

Spec == Init /\ [][Next]_vars /\ WF_vars(Finish) /\ WF_vars(StartAgain) /\ WF_vars(MicrophoneOpens)

NoTextGoesTwice == sent <= spoken

OneMicrophoneIsOpen == microphones <= 1

AStopGivesNoNewStart == ~startAfterStop

NothingLoadsWithNoYes == loading => agreed

TheMicrophoneIsOffAtTheEnd == state \in {"idle", "preparing", "finishing"} => microphones = 0

EachWordArrives == (state = "finishing") ~> (sent = spoken)
=============================================================================

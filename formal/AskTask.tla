------------------------------ MODULE AskTask ------------------------------
EXTENDS Naturals

CONSTANTS Screens, Silence

VARIABLES
    phase,
    screen,
    seen,
    checked,
    approved,
    allowed,
    quiet,
    acts,
    wrongAct

vars == <<phase, screen, seen, checked, approved, allowed, quiet, acts, wrongAct>>

TypeOK ==
    /\ phase \in {"idle", "looking", "choosing", "proposed", "acting", "over"}
    /\ screen \in 1..Screens
    /\ seen \in 0..Screens
    /\ checked \in BOOLEAN
    /\ approved \in 0..Screens
    /\ allowed \in BOOLEAN
    /\ quiet \in 0..Silence
    /\ acts \in 0..2
    /\ wrongAct \in BOOLEAN

Init ==
    /\ phase = "idle"
    /\ screen = 1
    /\ seen = 0
    /\ checked = FALSE
    /\ approved = 0
    /\ allowed \in BOOLEAN
    /\ quiet = 0
    /\ acts = 0
    /\ wrongAct = FALSE

CheckThePerson ==
    /\ phase = "idle"
    /\ ~checked
    /\ checked' = TRUE
    /\ UNCHANGED <<phase, screen, seen, approved, allowed, quiet, acts, wrongAct>>

Start ==
    /\ phase = "idle"
    /\ checked
    /\ allowed
    /\ phase' = "looking"
    /\ quiet' = 0
    /\ UNCHANGED <<screen, seen, checked, approved, allowed, acts, wrongAct>>

FindTwo ==
    /\ phase = "looking"
    /\ phase' = "choosing"
    /\ UNCHANGED <<screen, seen, checked, approved, allowed, quiet, acts, wrongAct>>

Propose ==
    /\ phase \in {"looking", "choosing"}
    /\ phase' = "proposed"
    /\ seen' = screen
    /\ UNCHANGED <<screen, checked, approved, allowed, quiet, acts, wrongAct>>

Approve ==
    /\ phase = "proposed"
    /\ approved' = seen
    /\ phase' = "acting"
    /\ UNCHANGED <<screen, seen, checked, allowed, quiet, acts, wrongAct>>

Deny ==
    /\ phase = "proposed"
    /\ phase' = "over"
    /\ UNCHANGED <<screen, seen, checked, approved, allowed, quiet, acts, wrongAct>>

Act ==
    /\ phase = "acting"
    /\ IF screen = approved /\ allowed
       THEN /\ acts' = acts + 1
            /\ wrongAct' = (wrongAct \/ screen # approved \/ ~allowed)
       ELSE UNCHANGED <<acts, wrongAct>>
    /\ phase' = "over"
    /\ UNCHANGED <<screen, seen, checked, approved, allowed, quiet>>

ChangeTheScreen ==
    /\ screen < Screens
    /\ screen' = screen + 1
    /\ UNCHANGED <<phase, seen, checked, approved, allowed, quiet, acts, wrongAct>>

Block ==
    /\ allowed
    /\ allowed' = FALSE
    /\ phase' = IF phase = "idle" THEN "idle" ELSE "over"
    /\ UNCHANGED <<screen, seen, checked, approved, quiet, acts, wrongAct>>

Stop ==
    /\ phase \in {"looking", "choosing", "proposed", "acting"}
    /\ phase' = "over"
    /\ UNCHANGED <<screen, seen, checked, approved, allowed, quiet, acts, wrongAct>>

HearNothing ==
    /\ phase \in {"looking", "choosing", "proposed"}
    /\ quiet < Silence
    /\ quiet' = quiet + 1
    /\ UNCHANGED <<phase, screen, seen, checked, approved, allowed, acts, wrongAct>>

HearASign ==
    /\ quiet \in 1..(Silence - 1)
    /\ phase \in {"looking", "choosing", "proposed"}
    /\ quiet' = 0
    /\ UNCHANGED <<phase, screen, seen, checked, approved, allowed, acts, wrongAct>>

EndASilentTask ==
    /\ phase \in {"looking", "choosing", "proposed"}
    /\ quiet = Silence
    /\ phase' = "over"
    /\ UNCHANGED <<screen, seen, checked, approved, allowed, quiet, acts, wrongAct>>

Rest ==
    /\ phase \in {"idle", "over"}
    /\ UNCHANGED vars

Next ==
    \/ CheckThePerson
    \/ Start
    \/ FindTwo
    \/ Propose
    \/ Approve
    \/ Deny
    \/ Act
    \/ ChangeTheScreen
    \/ Block
    \/ Stop
    \/ HearNothing
    \/ HearASign
    \/ EndASilentTask
    \/ Rest

Spec ==
    /\ Init
    /\ [][Next]_vars
    /\ WF_vars(EndASilentTask)
    /\ WF_vars(Act)

NoReadBeforeTheCheck == phase # "idle" => checked

OnlyTheApprovedStep == ~wrongAct /\ (acts > 0 => approved = seen /\ approved # 0)

OneStepForOneTask == acts <= 1

ASilentPhoneEndsTheTask == (quiet = Silence) ~> (phase \in {"over", "acting"})

=============================================================================

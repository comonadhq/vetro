--------------------------- MODULE ApprovalSafety ---------------------------
EXTENDS Naturals

CONSTANT Life

Requests == 1..2

VARIABLES
    phase,
    current,
    age,
    allowed,
    withdrawn,
    logWorks,
    shown,
    thumb,
    answers,
    lines,
    acts,
    wrongAct,
    read,
    ended

vars == <<
    phase, current, age, allowed, withdrawn, logWorks, shown, thumb, answers, lines, acts,
    wrongAct, read, ended
>>

TypeOK ==
    /\ phase \in {"free", "asking", "approved", "logged"}
    /\ current \in 0..2
    /\ age \in 0..(Life + 1)
    /\ allowed \in BOOLEAN
    /\ withdrawn \in BOOLEAN
    /\ logWorks \in BOOLEAN
    /\ shown \in 0..2
    /\ thumb \in 0..2
    /\ answers \in [Requests -> 0..2]
    /\ lines \in [Requests -> 0..1]
    /\ acts \in [Requests -> 0..2]
    /\ wrongAct \in BOOLEAN
    /\ read \in SUBSET Requests
    /\ ended \in SUBSET Requests

Init ==
    /\ phase = "free"
    /\ current = 0
    /\ age = 0
    /\ allowed = TRUE
    /\ withdrawn = FALSE
    /\ logWorks \in BOOLEAN
    /\ shown = 0
    /\ thumb = 0
    /\ answers = [r \in Requests |-> 0]
    /\ lines = [r \in Requests |-> 0]
    /\ acts = [r \in Requests |-> 0]
    /\ wrongAct = FALSE
    /\ read = {}
    /\ ended = {}

End ==
    /\ phase' = "free"
    /\ current' = 0
    /\ ended' = ended \cup {current}

Ask(r) ==
    /\ phase = "free"
    /\ allowed
    /\ r \notin ended
    /\ \A earlier \in 1..(r - 1) : earlier \in ended
    /\ phase' = "asking"
    /\ current' = r
    /\ age' = 0
    /\ withdrawn' = FALSE
    /\ UNCHANGED <<allowed, logWorks, shown, thumb, answers, lines, acts, wrongAct, read, ended>>

ShowOnThePhone ==
    /\ current # 0
    /\ shown # current
    /\ shown' = current
    /\ thumb' = 0
    /\ UNCHANGED <<
        phase, current, age, allowed, withdrawn, logWorks, answers, lines, acts, wrongAct, read,
        ended
        >>

ReadAndAimAtApprove ==
    /\ shown # 0
    /\ thumb = 0
    /\ thumb' = shown
    /\ read' = read \cup {shown}
    /\ UNCHANGED <<
        phase, current, age, allowed, withdrawn, logWorks, shown, answers, lines, acts, wrongAct,
        ended
        >>

Approve ==
    /\ thumb # 0
    /\ answers[thumb] < 2
    /\ answers' = [answers EXCEPT ![thumb] = @ + 1]
    /\ IF phase = "asking" /\ current = thumb /\ age <= Life
       THEN phase' = "approved"
       ELSE UNCHANGED phase
    /\ UNCHANGED <<
        current, age, allowed, withdrawn, logWorks, shown, thumb, lines, acts, wrongAct, read,
        ended
        >>

Deny ==
    /\ phase = "asking"
    /\ End
    /\ UNCHANGED <<
        age, allowed, withdrawn, logWorks, shown, thumb, answers, lines, acts, wrongAct, read
        >>

RunOutOfTime ==
    /\ phase = "asking"
    /\ age > Life
    /\ End
    /\ UNCHANGED <<
        age, allowed, withdrawn, logWorks, shown, thumb, answers, lines, acts, wrongAct, read
        >>

PassTime ==
    /\ phase = "asking"
    /\ age <= Life
    /\ age' = age + 1
    /\ UNCHANGED <<
        phase, current, allowed, withdrawn, logWorks, shown, thumb, answers, lines, acts, wrongAct,
        read, ended
        >>

TakeTheRightAway ==
    /\ allowed
    /\ allowed' = FALSE
    /\ withdrawn' = TRUE
    /\ IF phase = "asking" THEN End ELSE UNCHANGED <<phase, current, ended>>
    /\ UNCHANGED <<age, logWorks, shown, thumb, answers, lines, acts, wrongAct, read>>

GiveTheRightBack ==
    /\ ~allowed
    /\ allowed' = TRUE
    /\ UNCHANGED <<
        phase, current, age, withdrawn, logWorks, shown, thumb, answers, lines, acts, wrongAct,
        read, ended
        >>

WriteTheLine ==
    /\ phase = "approved"
    /\ IF logWorks
       THEN /\ phase' = "logged"
            /\ lines' = [lines EXCEPT ![current] = 1]
            /\ UNCHANGED <<current, ended>>
       ELSE /\ End
            /\ UNCHANGED lines
    /\ UNCHANGED <<
        age, allowed, withdrawn, logWorks, shown, thumb, answers, acts, wrongAct, read
        >>

LookAgainAndAct ==
    /\ phase = "logged"
    /\ IF allowed /\ ~withdrawn
       THEN /\ acts' = [acts EXCEPT ![current] = @ + 1]
            /\ wrongAct' = (wrongAct \/ ~allowed \/ withdrawn)
       ELSE UNCHANGED <<acts, wrongAct>>
    /\ End
    /\ UNCHANGED <<age, allowed, withdrawn, logWorks, shown, thumb, answers, lines, read>>

Next ==
    \/ \E r \in Requests : Ask(r)
    \/ ShowOnThePhone
    \/ ReadAndAimAtApprove
    \/ Approve
    \/ Deny
    \/ RunOutOfTime
    \/ PassTime
    \/ TakeTheRightAway
    \/ GiveTheRightBack
    \/ WriteTheLine
    \/ LookAgainAndAct

Spec ==
    /\ Init
    /\ [][Next]_vars
    /\ WF_vars(PassTime)
    /\ WF_vars(RunOutOfTime)
    /\ WF_vars(WriteTheLine)
    /\ WF_vars(LookAgainAndAct)

EachRequestActsOnce == \A r \in Requests : acts[r] <= 1

EachActHasALineBefore == \A r \in Requests : acts[r] <= lines[r]

NoActAfterTheRightEnds == ~wrongAct

NoActThatThePersonDidNotRead == \A r \in Requests : acts[r] > 0 => r \in read

EachRequestEnds == \A r \in Requests : (current = r) ~> (r \in ended)

=============================================================================

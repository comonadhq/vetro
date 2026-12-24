------------------------- MODULE PairingWaitSafety -------------------------
EXTENDS Integers

CONSTANTS CodeLife, ConnectLimit, WaitLimit, PingEvery, QuietLimit

Phases == {"connecting", "waiting", "opening", "paired", "ended"}
Answers == {"none", "yes", "no"}
Endings == {"none", "connectLimit", "waitLimit", "openLimit", "quiet", "denied"}

VARIABLES
    phase,
    age,
    codeAge,
    connectLeft,
    quiet,
    answer,
    ending,
    keepsCode

vars == <<phase, age, codeAge, connectLeft, quiet, answer, ending, keepsCode>>

TypeOK ==
    /\ phase \in Phases
    /\ age \in 0..(WaitLimit + 1)
    /\ codeAge \in 0..(CodeLife + ConnectLimit)
    /\ connectLeft \in 0..ConnectLimit
    /\ quiet \in 0..QuietLimit
    /\ answer \in Answers
    /\ ending \in Endings
    /\ keepsCode \in BOOLEAN

Init ==
    /\ phase = "connecting"
    /\ age = 0
    /\ codeAge \in 0..(CodeLife - 1)
    /\ connectLeft = ConnectLimit
    /\ quiet = 0
    /\ answer = "none"
    /\ ending = "none"
    /\ keepsCode = TRUE

Finish(reason) ==
    /\ phase' = "ended"
    /\ ending' = reason
    /\ UNCHANGED <<age, codeAge, connectLeft, quiet, answer>>

ShowDigits ==
    /\ phase = "connecting"
    /\ connectLeft > 0
    /\ codeAge < CodeLife
    /\ phase' = "waiting"
    /\ age' = 0
    /\ keepsCode' = FALSE
    /\ UNCHANGED <<codeAge, connectLeft, quiet, answer, ending>>

EndAtTheConnectionLimit ==
    /\ phase = "connecting"
    /\ connectLeft = 0
    /\ Finish("connectLimit")
    /\ UNCHANGED keepsCode

AnswerOfTheOwner ==
    /\ phase = "waiting"
    /\ answer = "none"
    /\ answer' \in {"yes", "no"}
    /\ UNCHANGED <<phase, age, codeAge, connectLeft, quiet, ending, keepsCode>>

ReceiveApproval ==
    /\ phase = "waiting"
    /\ answer = "yes"
    /\ phase' = "opening"
    /\ age' = 0
    /\ connectLeft' = ConnectLimit
    /\ UNCHANGED <<codeAge, quiet, answer, ending, keepsCode>>

ReceiveDenial ==
    /\ phase = "waiting"
    /\ answer = "no"
    /\ Finish("denied")
    /\ UNCHANGED keepsCode

EndAtTheWaitLimit ==
    /\ phase = "waiting"
    /\ answer = "none"
    /\ age >= WaitLimit
    /\ Finish("waitLimit")
    /\ UNCHANGED keepsCode

CloseQuietConnection ==
    /\ phase = "waiting"
    /\ quiet = QuietLimit
    /\ Finish("quiet")
    /\ UNCHANGED keepsCode

OpenSecondConnection ==
    /\ phase = "opening"
    /\ connectLeft > 0
    /\ phase' = "paired"
    /\ UNCHANGED <<age, codeAge, connectLeft, quiet, answer, ending, keepsCode>>

EndAtTheSecondLimit ==
    /\ phase = "opening"
    /\ connectLeft = 0
    /\ Finish("openLimit")
    /\ UNCHANGED keepsCode

PassTimeWhileConnecting ==
    /\ phase \in {"connecting", "opening"}
    /\ connectLeft > 0
    /\ connectLeft' = connectLeft - 1
    /\ age' = age + 1
    /\ codeAge' = IF codeAge < CodeLife THEN codeAge + 1 ELSE codeAge
    /\ UNCHANGED <<phase, quiet, answer, ending, keepsCode>>

PassTimeWhileWaiting ==
    /\ phase = "waiting"
    /\ answer = "none"
    /\ age < WaitLimit
    /\ quiet < QuietLimit
    /\ age' = age + 1
    /\ connectLeft' = IF connectLeft > 0 THEN connectLeft - 1 ELSE 0
    /\ quiet' = IF (age + 1) % PingEvery = 0 THEN 0 ELSE quiet + 1
    /\ IF codeAge < CodeLife
       THEN /\ codeAge' = codeAge + 1
            /\ answer' = answer
       ELSE /\ codeAge' = codeAge
            /\ answer' = "no"
    /\ UNCHANGED <<phase, ending, keepsCode>>

Rest ==
    /\ phase \in {"paired", "ended"}
    /\ UNCHANGED vars

Next ==
    \/ ShowDigits
    \/ EndAtTheConnectionLimit
    \/ AnswerOfTheOwner
    \/ ReceiveApproval
    \/ ReceiveDenial
    \/ EndAtTheWaitLimit
    \/ CloseQuietConnection
    \/ OpenSecondConnection
    \/ EndAtTheSecondLimit
    \/ PassTimeWhileConnecting
    \/ PassTimeWhileWaiting
    \/ Rest

Spec ==
    /\ Init
    /\ [][Next]_vars
    /\ WF_vars(ShowDigits)
    /\ WF_vars(EndAtTheConnectionLimit)
    /\ WF_vars(ReceiveApproval)
    /\ WF_vars(ReceiveDenial)
    /\ WF_vars(EndAtTheSecondLimit)
    /\ WF_vars(PassTimeWhileConnecting)
    /\ WF_vars(PassTimeWhileWaiting)

TheMacAnswersFirst == ending # "waitLimit"

AQuietConnectionStays == ending # "quiet"

ALateApprovalGetsItsFullTime == ending = "openLimit" => age = ConnectLimit

AUsedCodeIsNotKept == (phase = "ended" /\ ending # "connectLimit") => ~keepsCode

EachPairingEnds == <>(phase \in {"paired", "ended"})

=============================================================================

-------------------------- MODULE AgentPermission --------------------------
EXTENDS Naturals

CONSTANTS Rounds, Most

VARIABLES
    round,
    hook,
    question,
    on,
    phone,
    read,
    refusals,
    paused,
    wrongAllow,
    wrongAsk

vars == <<round, hook, question, on, phone, read, refusals, paused, wrongAllow, wrongAsk>>

TypeOK ==
    /\ round \in 0..Rounds
    /\ hook \in {"idle", "waiting", "allow", "deny", "asks at the Mac", "gone"}
    /\ question \in {"none", "open", "approved", "denied", "expired", "ended"}
    /\ on \in BOOLEAN
    /\ phone \in BOOLEAN
    /\ read \in BOOLEAN
    /\ refusals \in 0..(Most - 1)
    /\ paused \in BOOLEAN
    /\ wrongAllow \in BOOLEAN
    /\ wrongAsk \in BOOLEAN

Init ==
    /\ round = 0
    /\ hook = "idle"
    /\ question = "none"
    /\ on \in BOOLEAN
    /\ phone \in BOOLEAN
    /\ read = FALSE
    /\ refusals = 0
    /\ paused = FALSE
    /\ wrongAllow = FALSE
    /\ wrongAsk = FALSE

EndQuestion ==
    question' = IF hook = "waiting" /\ question \in {"open", "approved"} THEN "ended" ELSE question

AgentAsks ==
    /\ hook # "waiting"
    /\ round < Rounds
    /\ round' = round + 1
    /\ hook' = "waiting"
    /\ question' = "none"
    /\ read' = FALSE
    /\ UNCHANGED <<on, phone, refusals, paused, wrongAllow, wrongAsk>>

AskNobody ==
    /\ hook = "waiting"
    /\ question = "none"
    /\ ~on \/ ~phone \/ paused
    /\ hook' = "asks at the Mac"
    /\ UNCHANGED <<round, question, on, phone, read, refusals, paused, wrongAllow, wrongAsk>>

AskThePhone ==
    /\ hook = "waiting"
    /\ question = "none"
    /\ on /\ phone /\ ~paused
    /\ question' = "open"
    /\ wrongAsk' = (wrongAsk \/ paused)
    /\ UNCHANGED <<round, hook, on, phone, read, refusals, paused, wrongAllow>>

ReadToTheEnd ==
    /\ question = "open"
    /\ read' = TRUE
    /\ UNCHANGED <<round, hook, question, on, phone, refusals, paused, wrongAllow, wrongAsk>>

Approve ==
    /\ question = "open"
    /\ read
    /\ question' = "approved"
    /\ UNCHANGED <<round, hook, on, phone, read, refusals, paused, wrongAllow, wrongAsk>>

Deny ==
    /\ question = "open"
    /\ question' = "denied"
    /\ UNCHANGED <<round, hook, on, phone, read, refusals, paused, wrongAllow, wrongAsk>>

RunOutOfTime ==
    /\ question = "open"
    /\ question' = "expired"
    /\ UNCHANGED <<round, hook, on, phone, read, refusals, paused, wrongAllow, wrongAsk>>

LoseThePhone ==
    /\ phone
    /\ phone' = FALSE
    /\ EndQuestion
    /\ UNCHANGED <<round, hook, on, read, refusals, paused, wrongAllow, wrongAsk>>

FindThePhone ==
    /\ ~phone
    /\ phone' = TRUE
    /\ UNCHANGED <<round, hook, question, on, read, refusals, paused, wrongAllow, wrongAsk>>

TurnOff ==
    /\ on
    /\ on' = FALSE
    /\ hook' = IF hook = "waiting" THEN "asks at the Mac" ELSE hook
    /\ EndQuestion
    /\ UNCHANGED <<round, phone, read, refusals, paused, wrongAllow, wrongAsk>>

AgentStops ==
    /\ hook = "waiting"
    /\ hook' = "gone"
    /\ EndQuestion
    /\ UNCHANGED <<round, on, phone, read, refusals, paused, wrongAllow, wrongAsk>>

Allow ==
    /\ hook = "waiting"
    /\ question = "approved"
    /\ hook' = "allow"
    /\ refusals' = 0
    /\ wrongAllow' = (wrongAllow \/ ~on \/ ~read)
    /\ UNCHANGED <<round, question, on, phone, read, paused, wrongAsk>>

Refuse ==
    /\ hook = "waiting"
    /\ question \in {"denied", "expired"}
    /\ hook' = "deny"
    /\ refusals' = (refusals + 1) % Most
    /\ paused' = (paused \/ refusals + 1 = Most)
    /\ UNCHANGED <<round, question, on, phone, read, wrongAllow, wrongAsk>>

RefuseALostQuestion ==
    /\ hook = "waiting"
    /\ question = "ended"
    /\ hook' = "deny"
    /\ UNCHANGED <<round, question, on, phone, read, refusals, paused, wrongAllow, wrongAsk>>

EndThePause ==
    /\ paused
    /\ paused' = FALSE
    /\ UNCHANGED <<round, hook, question, on, phone, read, refusals, wrongAllow, wrongAsk>>

Next ==
    \/ AgentAsks
    \/ AskNobody
    \/ AskThePhone
    \/ ReadToTheEnd
    \/ Approve
    \/ Deny
    \/ RunOutOfTime
    \/ LoseThePhone
    \/ FindThePhone
    \/ TurnOff
    \/ AgentStops
    \/ Allow
    \/ Refuse
    \/ RefuseALostQuestion
    \/ EndThePause

Spec ==
    /\ Init
    /\ [][Next]_vars
    /\ WF_vars(AskNobody \/ AskThePhone)
    /\ WF_vars(RunOutOfTime)
    /\ WF_vars(Allow)
    /\ WF_vars(Refuse)
    /\ WF_vars(RefuseALostQuestion)

OnlyAnApprovalAllows == hook = "allow" => question = "approved"

NoAllowUnreadOrTurnedOff == ~wrongAllow

ARefusalStaysARefusal ==
    question \in {"denied", "expired"} /\ on => hook \in {"waiting", "deny", "gone"}

NoQuestionInAPause == ~wrongAsk

EachHookGetsAnEnd == (hook = "waiting") ~> (hook # "waiting")

=============================================================================

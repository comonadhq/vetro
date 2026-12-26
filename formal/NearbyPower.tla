---- MODULE NearbyPower ----
EXTENDS Integers, FiniteSets

VARIABLES place, seen, state, phase, tried, requested, locks, isReplyLost, sentAfterLoss

vars == <<place, seen, state, phase, tried, requested, locks, isReplyLost, sentAfterLoss>>

Saved == 0
Records == 1..2
Addresses == {Saved} \cup Records

TypeOK ==
    /\ place \in [Addresses -> {"mac", "silent", "stranger"}]
    /\ seen \subseteq Addresses
    /\ state \in [Addresses -> {"new", "asked", "proven", "failed"}]
    /\ phase \in {"searching", "sending", "done", "failed"}
    /\ tried \subseteq Addresses
    /\ requested \subseteq Addresses
    /\ locks \in 0..3
    /\ isReplyLost \in BOOLEAN
    /\ sentAfterLoss \in BOOLEAN

Init ==
    /\ place \in [Addresses -> {"mac", "silent", "stranger"}]
    /\ seen = {Saved}
    /\ state = [a \in Addresses |-> "new"]
    /\ phase = "searching"
    /\ tried = {}
    /\ requested = {}
    /\ locks = 0
    /\ isReplyLost = FALSE
    /\ sentAfterLoss = FALSE

Find(r) ==
    /\ phase = "searching"
    /\ r \in Records \ seen
    /\ seen' = seen \cup {r}
    /\ UNCHANGED <<place, state, phase, tried, requested, locks, isReplyLost, sentAfterLoss>>

Ask(a) ==
    /\ phase = "searching"
    /\ a \in seen
    /\ state[a] = "new"
    /\ state' = [state EXCEPT ![a] = "asked"]
    /\ UNCHANGED <<place, seen, phase, tried, requested, locks, isReplyLost, sentAfterLoss>>

EndQuestion(a) ==
    /\ phase = "searching"
    /\ state[a] = "asked"
    /\ state' = [state EXCEPT ![a] = IF place[a] = "mac" THEN "proven" ELSE "failed"]
    /\ UNCHANGED <<place, seen, phase, tried, requested, locks, isReplyLost, sentAfterLoss>>

Select ==
    /\ phase = "searching"
    /\ \E a \in Addresses : state[a] = "proven"
    /\ phase' = "sending"
    /\ UNCHANGED <<place, seen, state, tried, requested, locks, isReplyLost, sentAfterLoss>>

FailBeforeTheRequest(a) ==
    /\ phase = "sending"
    /\ state[a] = "proven"
    /\ a \notin tried
    /\ tried' = tried \cup {a}
    /\ UNCHANGED <<place, seen, state, phase, requested, locks, isReplyLost, sentAfterLoss>>

Send(a, isLost) ==
    /\ phase = "sending"
    /\ state[a] = "proven"
    /\ a \notin tried
    /\ tried' = tried \cup {a}
    /\ requested' = requested \cup {a}
    /\ locks' = IF place[a] = "mac" THEN locks + 1 ELSE locks
    /\ sentAfterLoss' = (sentAfterLoss \/ isReplyLost)
    /\ isReplyLost' = isLost
    /\ phase' = "done"
    /\ UNCHANGED <<place, seen, state>>

GiveUp ==
    /\ \/ phase = "searching" /\ \A a \in seen : state[a] = "failed"
       \/ phase = "sending" /\ \A a \in Addresses : state[a] = "proven" => a \in tried
    /\ phase' = "failed"
    /\ UNCHANGED <<place, seen, state, tried, requested, locks, isReplyLost, sentAfterLoss>>

Rest ==
    /\ phase \in {"done", "failed"}
    /\ UNCHANGED vars

Next ==
    \/ \E a \in Addresses :
        \/ Find(a)
        \/ Ask(a)
        \/ EndQuestion(a)
        \/ FailBeforeTheRequest(a)
        \/ \E isLost \in BOOLEAN : Send(a, isLost)
    \/ Select
    \/ GiveUp
    \/ Rest

Spec == Init /\ [][Next]_vars

TheMacLocksOneTime == locks <= 1

OnlyAProvenAddressGetsTheRequest == \A a \in requested : state[a] = "proven" /\ place[a] = "mac"

ALostReplyEndsTheSearch == ~sentAfterLoss

NoAddressOfTheMacIsLeftBehind ==
    (phase = "failed" /\ requested = {} /\ tried = {}) => \A a \in seen : place[a] # "mac"
====

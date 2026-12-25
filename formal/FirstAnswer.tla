---- MODULE FirstAnswer ----
EXTENDS Integers, FiniteSets

VARIABLES
    network,
    isRefused,
    state,
    isHeld,
    phase,
    openDials,
    tried,
    sessions,
    isWrongChoice,
    hasDialedAfterRefusal

vars == <<network, isRefused, state, isHeld, phase, openDials, tried, sessions, isWrongChoice, hasDialedAfterRefusal>>

Local == 1
Addresses == 1..3

TypeOK ==
    /\ network \in [Addresses -> {"mac", "silent", "other"}]
    /\ isRefused \in BOOLEAN
    /\ state \in [Addresses -> {"asked", "answered", "failed"}]
    /\ isHeld \in [Addresses -> BOOLEAN]
    /\ phase \in {"asking", "dialing", "session", "refused", "failed"}
    /\ openDials \subseteq Addresses
    /\ tried \subseteq Addresses
    /\ sessions \in 0..3
    /\ isWrongChoice \in BOOLEAN
    /\ hasDialedAfterRefusal \in BOOLEAN

Init ==
    /\ network \in [Addresses -> {"mac", "silent", "other"}]
    /\ isRefused \in BOOLEAN
    /\ state = [a \in Addresses |-> "asked"]
    /\ isHeld = [a \in Addresses |-> TRUE]
    /\ phase = "asking"
    /\ openDials = {}
    /\ tried = {}
    /\ sessions = 0
    /\ isWrongChoice = FALSE
    /\ hasDialedAfterRefusal = FALSE

Answer(a) ==
    /\ phase = "asking"
    /\ state[a] = "asked"
    /\ network[a] = "mac"
    /\ IF isRefused
       THEN phase' = "refused" /\ UNCHANGED state
       ELSE state' = [state EXCEPT ![a] = "answered"] /\ UNCHANGED phase
    /\ UNCHANGED <<network, isRefused, isHeld, openDials, tried, sessions, isWrongChoice, hasDialedAfterRefusal>>

EndQuestion(a) ==
    /\ phase = "asking"
    /\ state[a] = "asked"
    /\ network[a] # "mac"
    /\ state' = [state EXCEPT ![a] = "failed"]
    /\ UNCHANGED <<network, isRefused, isHeld, phase, openDials, tried, sessions, isWrongChoice, hasDialedAfterRefusal>>

EndHold(a) ==
    /\ phase = "asking"
    /\ isHeld[a]
    /\ isHeld' = [isHeld EXCEPT ![a] = FALSE]
    /\ UNCHANGED <<network, isRefused, state, phase, openDials, tried, sessions, isWrongChoice, hasDialedAfterRefusal>>

CanSelect(a) ==
    /\ state[a] = "answered"
    /\ \A better \in 1..(a - 1) : state[better] = "failed" \/ (state[better] = "asked" /\ ~isHeld[better])

Select(a) ==
    /\ phase = "asking"
    /\ CanSelect(a)
    /\ phase' = "dialing"
    /\ openDials' = {a}
    /\ tried' = {a}
    /\ isWrongChoice' = (state[Local] = "answered" /\ a # Local)
    /\ UNCHANGED <<network, isRefused, state, isHeld, sessions, hasDialedAfterRefusal>>

GiveUp ==
    /\ phase = "asking"
    /\ \A a \in Addresses : state[a] = "failed"
    /\ phase' = "failed"
    /\ UNCHANGED <<network, isRefused, state, isHeld, openDials, tried, sessions, isWrongChoice, hasDialedAfterRefusal>>

Connect(a) ==
    /\ phase = "dialing"
    /\ a \in openDials
    /\ network[a] = "mac"
    /\ sessions' = sessions + 1
    /\ phase' = "session"
    /\ openDials' = {}
    /\ UNCHANGED <<network, isRefused, state, isHeld, tried, isWrongChoice, hasDialedAfterRefusal>>

DialNext(a) ==
    /\ phase = "dialing"
    /\ a \in openDials
    /\ LET left == {b \in Addresses : state[b] # "failed"} \ tried
       IN IF left = {}
          THEN phase' = "failed" /\ openDials' = {} /\ UNCHANGED tried
          ELSE \E b \in left :
                /\ openDials' = (openDials \ {a}) \cup {b}
                /\ tried' = tried \cup {b}
                /\ UNCHANGED phase
    /\ UNCHANGED <<network, isRefused, state, isHeld, sessions, isWrongChoice, hasDialedAfterRefusal>>

DialAfterRefusal ==
    /\ phase = "refused"
    /\ openDials # {}
    /\ hasDialedAfterRefusal' = TRUE
    /\ UNCHANGED <<network, isRefused, state, isHeld, phase, openDials, tried, sessions, isWrongChoice>>

Rest ==
    /\ phase \in {"session", "refused", "failed"}
    /\ UNCHANGED vars

Next ==
    \/ \E a \in Addresses :
        \/ Answer(a)
        \/ EndQuestion(a)
        \/ EndHold(a)
        \/ Select(a)
        \/ Connect(a)
        \/ DialNext(a)
    \/ GiveUp
    \/ DialAfterRefusal
    \/ Rest

Spec == Init /\ [][Next]_vars

OneSession == sessions <= 1 /\ (phase # "session" => sessions = 0)

OneConnectionAtATime == Cardinality(openDials) <= 1

LocalWinsWhenItAnswers == ~isWrongChoice

ARefusalEndsTheSearch == isRefused => sessions = 0 /\ openDials = {} /\ ~hasDialedAfterRefusal

SilenceHoldsNothing ==
    (phase = "asking" /\ \A a \in Addresses : ~isHeld[a]) =>
        ((\E a \in Addresses : state[a] = "answered") => \E a \in Addresses : CanSelect(a))
====

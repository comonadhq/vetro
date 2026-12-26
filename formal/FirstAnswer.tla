---- MODULE FirstAnswer ----
EXTENDS Integers, FiniteSets

VARIABLES
    network,
    isRefused,
    foundName,
    search,
    state,
    isHeld,
    phase,
    winner,
    openDials,
    tried,
    sessions,
    hasDialedAfterRefusal

world == <<network, isRefused, foundName>>
vars == <<world, search, state, isHeld, phase, winner, openDials, tried, sessions, hasDialedAfterRefusal>>

Found == 0
Local == 1
Saved == 1..3
Addresses == {Found} \cup Saved
NoAddress == 4

TypeOK ==
    /\ network \in [Addresses -> {"mac", "silent", "other"}]
    /\ isRefused \in BOOLEAN
    /\ foundName \in {"none", "own", "saved"}
    /\ search \subseteq Addresses
    /\ state \in [Addresses -> {"asked", "answered", "failed"}]
    /\ isHeld \in [Addresses -> BOOLEAN]
    /\ phase \in {"collecting", "asking", "dialing", "session", "refused", "failed"}
    /\ winner \in Addresses \cup {NoAddress}
    /\ openDials \subseteq Addresses
    /\ tried \subseteq Addresses
    /\ sessions \in 0..4
    /\ hasDialedAfterRefusal \in BOOLEAN

Init ==
    /\ network \in [Addresses -> {"mac", "silent", "other"}]
    /\ isRefused \in BOOLEAN
    /\ foundName \in {"none", "own", "saved"}
    /\ search = {}
    /\ state = [a \in Addresses |-> "asked"]
    /\ isHeld = [a \in Addresses |-> TRUE]
    /\ phase = "collecting"
    /\ winner = NoAddress
    /\ openDials = {}
    /\ tried = {}
    /\ sessions = 0
    /\ hasDialedAfterRefusal = FALSE

Collect ==
    /\ phase = "collecting"
    /\ search' = IF foundName = "none" THEN Saved ELSE Addresses
    /\ phase' = "asking"
    /\ UNCHANGED <<world, state, isHeld, winner, openDials, tried, sessions, hasDialedAfterRefusal>>

Answer(a) ==
    /\ phase = "asking"
    /\ state[a] = "asked"
    /\ network[a] = "mac"
    /\ IF isRefused
       THEN phase' = "refused" /\ UNCHANGED state
       ELSE state' = [state EXCEPT ![a] = "answered"] /\ UNCHANGED phase
    /\ UNCHANGED <<world, search, isHeld, winner, openDials, tried, sessions, hasDialedAfterRefusal>>

EndQuestion(a) ==
    /\ phase = "asking"
    /\ state[a] = "asked"
    /\ network[a] # "mac"
    /\ state' = [state EXCEPT ![a] = "failed"]
    /\ UNCHANGED <<world, search, isHeld, phase, winner, openDials, tried, sessions, hasDialedAfterRefusal>>

EndHold(a) ==
    /\ phase = "asking"
    /\ isHeld[a]
    /\ isHeld' = [isHeld EXCEPT ![a] = FALSE]
    /\ UNCHANGED <<world, search, state, phase, winner, openDials, tried, sessions, hasDialedAfterRefusal>>

CanSelect(a) ==
    /\ state[a] = "answered"
    /\ \A better \in {b \in search : b < a} :
        state[better] = "failed" \/ (state[better] = "asked" /\ ~isHeld[better])

Select(a) ==
    /\ phase = "asking"
    /\ CanSelect(a)
    /\ phase' = "dialing"
    /\ winner' = a
    /\ openDials' = {a}
    /\ tried' = {a}
    /\ UNCHANGED <<world, search, state, isHeld, sessions, hasDialedAfterRefusal>>

GiveUp ==
    /\ phase = "asking"
    /\ \A a \in search : state[a] = "failed"
    /\ phase' = "failed"
    /\ UNCHANGED <<world, search, state, isHeld, winner, openDials, tried, sessions, hasDialedAfterRefusal>>

Connect(a) ==
    /\ phase = "dialing"
    /\ a \in openDials
    /\ network[a] = "mac"
    /\ sessions' = sessions + 1
    /\ phase' = "session"
    /\ openDials' = {}
    /\ UNCHANGED <<world, search, state, isHeld, winner, tried, hasDialedAfterRefusal>>

DialNext(a) ==
    /\ phase = "dialing"
    /\ a \in openDials
    /\ LET left == {b \in search : state[b] # "failed"} \ tried
       IN IF left = {}
          THEN phase' = "failed" /\ openDials' = {} /\ UNCHANGED tried
          ELSE \E b \in left :
                /\ openDials' = (openDials \ {a}) \cup {b}
                /\ tried' = tried \cup {b}
                /\ UNCHANGED phase
    /\ UNCHANGED <<world, search, state, isHeld, winner, sessions, hasDialedAfterRefusal>>

DialAfterRefusal ==
    /\ phase = "refused"
    /\ openDials # {}
    /\ hasDialedAfterRefusal' = TRUE
    /\ UNCHANGED <<world, search, state, isHeld, phase, winner, openDials, tried, sessions>>

Rest ==
    /\ phase \in {"session", "refused", "failed"}
    /\ UNCHANGED vars

Next ==
    \/ \E a \in search :
        \/ Answer(a)
        \/ EndQuestion(a)
        \/ EndHold(a)
        \/ Select(a)
        \/ Connect(a)
        \/ DialNext(a)
    \/ Collect
    \/ GiveUp
    \/ DialAfterRefusal
    \/ Rest

Spec == Init /\ [][Next]_vars

OneSession == sessions <= 1 /\ (phase # "session" => sessions = 0)

OneConnectionAtATime == Cardinality(openDials) <= 1

AnAddressWinsOnlyWhenItAnswered == winner # NoAddress => state[winner] = "answered"

LocalWinsWhenItAnswers ==
    (winner # NoAddress /\ \E a \in search \cap {Found, Local} : state[a] = "answered") => winner <= Local

ASavedAddressStaysInTheSearch ==
    /\ phase # "collecting" => Saved \subseteq search
    /\ phase = "failed" => \A a \in Saved : state[a] = "failed" \/ a \in tried

AFoundRecordStaysInTheSearch ==
    (phase # "collecting" /\ foundName # "none") => Found \in search

ARefusalEndsTheSearch == isRefused => sessions = 0 /\ openDials = {} /\ ~hasDialedAfterRefusal

SilenceHoldsNothing ==
    (phase = "asking" /\ \A a \in search : ~isHeld[a]) =>
        ((\E a \in search : state[a] = "answered") => \E a \in search : CanSelect(a))
====

------------------------- MODULE PowerRequestSafety -------------------------
EXTENDS Integers, FiniteSets

CONSTANTS Phones, WriteLimit

Nobody == "nobody"

Steps == {"writing", "waiting", "checking", "locking", "done", "refused"}
Actions == {"lock", "sleep"}

VARIABLES
    step,
    action,
    isPaired,
    isControlOn,
    isArmed,
    locker,
    hasHolds,
    slept,
    writeAge,
    calledAfterRevoke,
    calledWhileOff

vars == <<step, action, isPaired, isControlOn, isArmed, locker, hasHolds, slept,
          writeAge, calledAfterRevoke, calledWhileOff>>

TypeOK ==
    /\ step \in [Phones -> Steps]
    /\ action \in [Phones -> Actions]
    /\ isPaired \in [Phones -> BOOLEAN]
    /\ isControlOn \in BOOLEAN
    /\ isArmed \in [Phones -> BOOLEAN]
    /\ locker \in Phones \cup {Nobody}
    /\ hasHolds \in BOOLEAN
    /\ slept \in BOOLEAN
    /\ writeAge \in [Phones -> 0..(WriteLimit + 1)]
    /\ calledAfterRevoke \in BOOLEAN
    /\ calledWhileOff \in BOOLEAN

Init ==
    /\ step = [p \in Phones |-> "writing"]
    /\ action \in [Phones -> Actions]
    /\ isPaired = [p \in Phones |-> TRUE]
    /\ isControlOn = TRUE
    /\ isArmed = [p \in Phones |-> FALSE]
    /\ locker = Nobody
    /\ hasHolds = TRUE
    /\ slept = FALSE
    /\ writeAge = [p \in Phones |-> 0]
    /\ calledAfterRevoke = FALSE
    /\ calledWhileOff = FALSE

StallWrite(p) ==
    /\ step[p] = "writing"
    /\ writeAge[p] < WriteLimit
    /\ writeAge' = [writeAge EXCEPT ![p] = @ + 1]
    /\ UNCHANGED <<step, action, isPaired, isControlOn, isArmed, locker, hasHolds, slept,
                   calledAfterRevoke, calledWhileOff>>

EndStalledWrite(p) ==
    /\ step[p] = "writing"
    /\ writeAge[p] = WriteLimit
    /\ step' = [step EXCEPT ![p] = "refused"]
    /\ UNCHANGED <<action, isPaired, isControlOn, isArmed, locker, hasHolds, slept,
                   writeAge, calledAfterRevoke, calledWhileOff>>

ReceiveRequest(p) ==
    /\ step[p] = "writing"
    /\ writeAge[p] < WriteLimit
    /\ step' = [step EXCEPT ![p] = IF isControlOn THEN "waiting" ELSE "refused"]
    /\ isArmed' = [isArmed EXCEPT ![p] = isControlOn]
    /\ UNCHANGED <<action, isPaired, isControlOn, locker, hasHolds, slept,
                   writeAge, calledAfterRevoke, calledWhileOff>>

StartLock(p) ==
    /\ step[p] = "waiting"
    /\ action[p] = "lock"
    /\ locker = Nobody
    /\ locker' = p
    /\ step' = [step EXCEPT ![p] = "checking"]
    /\ UNCHANGED <<action, isPaired, isControlOn, isArmed, hasHolds, slept,
                   writeAge, calledAfterRevoke, calledWhileOff>>

StartSleep(p) ==
    /\ step[p] = "waiting"
    /\ action[p] = "sleep"
    /\ \A q \in Phones \ {p} : ~(action[q] = "sleep" /\ step[q] = "checking")
    /\ step' = [step EXCEPT ![p] = "checking"]
    /\ UNCHANGED <<action, isPaired, isControlOn, isArmed, locker, hasHolds, slept,
                   writeAge, calledAfterRevoke, calledWhileOff>>

RunCall(p) ==
    /\ step[p] = "checking"
    /\ isPaired[p]
    /\ isArmed[p]
    /\ calledAfterRevoke' = (calledAfterRevoke \/ ~isPaired[p])
    /\ calledWhileOff' = (calledWhileOff \/ ~isControlOn)
    /\ IF action[p] = "sleep"
       THEN /\ slept' = TRUE
            /\ hasHolds' = FALSE
            /\ step' = [step EXCEPT ![p] = "done"]
       ELSE /\ step' = [step EXCEPT ![p] = "locking"]
            /\ UNCHANGED <<slept, hasHolds>>
    /\ UNCHANGED <<action, isPaired, isControlOn, isArmed, locker, writeAge>>

RefuseCall(p) ==
    /\ step[p] = "checking"
    /\ ~isPaired[p] \/ ~isArmed[p]
    /\ step' = [step EXCEPT ![p] = "refused"]
    /\ locker' = IF locker = p THEN Nobody ELSE locker
    /\ UNCHANGED <<action, isPaired, isControlOn, isArmed, hasHolds, slept,
                   writeAge, calledAfterRevoke, calledWhileOff>>

FinishLock(p) ==
    /\ step[p] = "locking"
    /\ step' = [q \in Phones |->
        IF q = p \/ (step[q] = "waiting" /\ action[q] = "lock") THEN "done" ELSE step[q]]
    /\ locker' = Nobody
    /\ UNCHANGED <<action, isPaired, isControlOn, isArmed, hasHolds, slept,
                   writeAge, calledAfterRevoke, calledWhileOff>>

RevokePhone(p) ==
    /\ isPaired[p]
    /\ isPaired' = [isPaired EXCEPT ![p] = FALSE]
    /\ UNCHANGED <<step, action, isControlOn, isArmed, locker, hasHolds, slept,
                   writeAge, calledAfterRevoke, calledWhileOff>>

TurnControlOff ==
    /\ isControlOn
    /\ isControlOn' = FALSE
    /\ isArmed' = [p \in Phones |-> FALSE]
    /\ UNCHANGED <<step, action, isPaired, locker, hasHolds, slept,
                   writeAge, calledAfterRevoke, calledWhileOff>>

Rest ==
    /\ \A p \in Phones : step[p] \in {"done", "refused"}
    /\ UNCHANGED vars

Next ==
    \/ \E p \in Phones :
        \/ StallWrite(p)
        \/ EndStalledWrite(p)
        \/ ReceiveRequest(p)
        \/ StartLock(p)
        \/ StartSleep(p)
        \/ RunCall(p)
        \/ RefuseCall(p)
        \/ FinishLock(p)
        \/ RevokePhone(p)
    \/ TurnControlOff
    \/ Rest

Spec ==
    /\ Init
    /\ [][Next]_vars
    /\ \A p \in Phones :
        /\ WF_vars(EndStalledWrite(p))
        /\ WF_vars(ReceiveRequest(p))
        /\ WF_vars(StallWrite(p))
        /\ WF_vars(StartLock(p))
        /\ WF_vars(StartSleep(p))
        /\ WF_vars(RunCall(p))
        /\ WF_vars(RefuseCall(p))
        /\ WF_vars(FinishLock(p))

NoCallAfterRevoke == ~calledAfterRevoke

NoCallWhileControlIsOff == ~calledWhileOff

ARefusedSleepKeepsTheHolds == ~slept => hasHolds

OneLockAtATime ==
    Cardinality({p \in Phones : action[p] = "lock" /\ step[p] \in {"checking", "locking"}}) <= 1

AStalledWriteEnds == \A p \in Phones : writeAge[p] <= WriteLimit

EachRequestEnds == <>(\A p \in Phones : step[p] \in {"done", "refused"})

=============================================================================

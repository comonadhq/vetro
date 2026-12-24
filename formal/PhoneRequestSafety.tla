------------------------- MODULE PhoneRequestSafety -------------------------
EXTENDS Integers, FiniteSets

CONSTANTS Requests

Steps == {"new", "sending", "sent", "stopped", "shares"}
Kinds == {"sleep", "wake"}
Reconnects == {"running", "paused", "none"}

VARIABLES
    step,
    kind,
    isUnlocked,
    isPaired,
    reconnect,
    macSleeps,
    sleptInHold,
    sentWhileLocked,
    sentToRemovedMac,
    dialedSleepingMac

vars == <<step, kind, isUnlocked, isPaired, reconnect, macSleeps, sleptInHold,
          sentWhileLocked, sentToRemovedMac, dialedSleepingMac>>

TypeOK ==
    /\ step \in [Requests -> Steps]
    /\ kind \in [Requests -> Kinds]
    /\ isUnlocked \in BOOLEAN
    /\ isPaired \in BOOLEAN
    /\ reconnect \in Reconnects
    /\ macSleeps \in BOOLEAN
    /\ sleptInHold \in BOOLEAN
    /\ sentWhileLocked \in BOOLEAN
    /\ sentToRemovedMac \in BOOLEAN
    /\ dialedSleepingMac \in BOOLEAN

Init ==
    /\ step = [r \in Requests |-> "new"]
    /\ kind \in [Requests -> Kinds]
    /\ isUnlocked = TRUE
    /\ isPaired = TRUE
    /\ reconnect = "running"
    /\ macSleeps = FALSE
    /\ sleptInHold = FALSE
    /\ sentWhileLocked = FALSE
    /\ sentToRemovedMac = FALSE
    /\ dialedSleepingMac = FALSE

AnotherSleepRuns(r) == \E q \in Requests \ {r} : kind[q] = "sleep" /\ step[q] = "sending"

AfterTheHold(hasSlept) ==
    IF reconnect # "paused" THEN reconnect ELSE IF hasSlept THEN "none" ELSE "running"

StartSleep(r) ==
    /\ step[r] = "new"
    /\ kind[r] = "sleep"
    /\ isUnlocked
    /\ isPaired
    /\ step' = [step EXCEPT ![r] = "sending"]
    /\ reconnect' = IF reconnect = "running" THEN "paused" ELSE reconnect
    /\ UNCHANGED <<kind, isUnlocked, isPaired, macSleeps, sleptInHold,
                   sentWhileLocked, sentToRemovedMac, dialedSleepingMac>>

StartWake(r) ==
    /\ step[r] = "new"
    /\ kind[r] = "wake"
    /\ isUnlocked
    /\ isPaired
    /\ step' = [q \in Requests |->
        IF q = r THEN "sending"
        ELSE IF kind[q] = "wake" /\ step[q] = "sending" THEN "shares" ELSE step[q]]
    /\ UNCHANGED <<kind, isUnlocked, isPaired, reconnect, macSleeps, sleptInHold,
                   sentWhileLocked, sentToRemovedMac, dialedSleepingMac>>

Send(r) ==
    /\ step[r] = "sending"
    /\ step' = [step EXCEPT ![r] = "sent"]
    /\ sentWhileLocked' = (sentWhileLocked \/ ~isUnlocked)
    /\ sentToRemovedMac' = (sentToRemovedMac \/ ~isPaired)
    /\ macSleeps' = (kind[r] = "sleep")
    /\ reconnect' = IF kind[r] = "sleep" /\ ~AnotherSleepRuns(r) THEN AfterTheHold(TRUE) ELSE reconnect
    /\ sleptInHold' = IF kind[r] = "sleep" THEN AnotherSleepRuns(r) ELSE sleptInHold
    /\ UNCHANGED <<kind, isUnlocked, isPaired, dialedSleepingMac>>

RefuseSleep(r) ==
    /\ step[r] = "sending"
    /\ kind[r] = "sleep"
    /\ step' = [step EXCEPT ![r] = "stopped"]
    /\ reconnect' = IF AnotherSleepRuns(r) THEN reconnect ELSE AfterTheHold(sleptInHold)
    /\ sleptInHold' = (sleptInHold /\ AnotherSleepRuns(r))
    /\ UNCHANGED <<kind, isUnlocked, isPaired, macSleeps,
                   sentWhileLocked, sentToRemovedMac, dialedSleepingMac>>

StopAll == [r \in Requests |-> IF step[r] = "sending" THEN "stopped" ELSE step[r]]

LockPhone ==
    /\ isUnlocked
    /\ isUnlocked' = FALSE
    /\ step' = StopAll
    /\ reconnect' = AfterTheHold(sleptInHold)
    /\ sleptInHold' = FALSE
    /\ UNCHANGED <<kind, isPaired, macSleeps,
                   sentWhileLocked, sentToRemovedMac, dialedSleepingMac>>

RemoveMac ==
    /\ isPaired
    /\ isPaired' = FALSE
    /\ step' = StopAll
    /\ reconnect' = "none"
    /\ sleptInHold' = FALSE
    /\ UNCHANGED <<kind, isUnlocked, macSleeps,
                   sentWhileLocked, sentToRemovedMac, dialedSleepingMac>>

Redial ==
    /\ reconnect = "running"
    /\ dialedSleepingMac' = (dialedSleepingMac \/ macSleeps)
    /\ UNCHANGED <<step, kind, isUnlocked, isPaired, reconnect, macSleeps, sleptInHold,
                   sentWhileLocked, sentToRemovedMac>>

Rest ==
    /\ \A r \in Requests : step[r] # "sending"
    /\ UNCHANGED vars

Next ==
    \/ \E r \in Requests :
        \/ StartSleep(r)
        \/ StartWake(r)
        \/ Send(r)
        \/ RefuseSleep(r)
    \/ LockPhone
    \/ RemoveMac
    \/ Redial
    \/ Rest

Spec == Init /\ [][Next]_vars

NothingAfterTheLock == ~sentWhileLocked

NothingForARemovedMac == ~sentToRemovedMac

NoDialToASleepingMac == ~dialedSleepingMac

OneWakeAtATime == Cardinality({r \in Requests : kind[r] = "wake" /\ step[r] = "sending"}) <= 1

ARefusedSleepReconnects ==
    reconnect = "paused" => \E r \in Requests : kind[r] = "sleep" /\ step[r] = "sending"

=============================================================================

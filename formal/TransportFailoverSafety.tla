------------------------- MODULE TransportFailoverSafety -------------------------
EXTENDS Integers, FiniteSets

Routes == {1, 2, 3, 4}
TunnelRoutes == {3, 4}
Epochs == {1, 2}
SubEpochs == {0, 1}
AvailabilitySets == {{1, 2, 3, 4}, {2, 3, 4}, {3, 4}, {4}}
ProbeStates == {"idle", "running", "succeeded", "failed", "cancelled"}

VARIABLES
    hasPlan,
    available,
    probeState,
    installedRoute,
    installedEpoch,
    captureSubEpoch,
    nextEpoch,
    controlOpen,
    mediaOpen,
    heldInputs,
    pendingRelease,
    inFlightUpdateSession,
    inFlightUpdateSubEpoch,
    appliedRateSession,
    appliedRateSubEpoch,
    priorityViolations,
    duplicateInstallViolations,
    inputBeforeFlushViolations

vars == <<
    hasPlan,
    available,
    probeState,
    installedRoute,
    installedEpoch,
    captureSubEpoch,
    nextEpoch,
    controlOpen,
    mediaOpen,
    heldInputs,
    pendingRelease,
    inFlightUpdateSession,
    inFlightUpdateSubEpoch,
    appliedRateSession,
    appliedRateSubEpoch,
    priorityViolations,
    duplicateInstallViolations,
    inputBeforeFlushViolations
>>

TypeOK ==
    /\ hasPlan \in BOOLEAN
    /\ available \in AvailabilitySets
    /\ probeState \in [Routes -> ProbeStates]
    /\ installedRoute \in ({0} \cup Routes)
    /\ installedEpoch \in 0..2
    /\ captureSubEpoch \in SubEpochs
    /\ nextEpoch \in 1..3
    /\ controlOpen \in BOOLEAN
    /\ mediaOpen \in BOOLEAN
    /\ heldInputs \in 0..1
    /\ pendingRelease \in BOOLEAN
    /\ inFlightUpdateSession \in 0..2
    /\ inFlightUpdateSubEpoch \in SubEpochs
    /\ appliedRateSession \in 0..2
    /\ appliedRateSubEpoch \in SubEpochs
    /\ priorityViolations \in 0..2
    /\ duplicateInstallViolations \in 0..2
    /\ inputBeforeFlushViolations \in 0..2

Init ==
    /\ hasPlan \in BOOLEAN
    /\ available \in AvailabilitySets
    /\ probeState = [r \in Routes |-> "idle"]
    /\ installedRoute = 0
    /\ installedEpoch = 0
    /\ captureSubEpoch = 0
    /\ nextEpoch = 1
    /\ controlOpen = FALSE
    /\ mediaOpen = FALSE
    /\ heldInputs = 0
    /\ pendingRelease = FALSE
    /\ inFlightUpdateSession = 0
    /\ inFlightUpdateSubEpoch = 0
    /\ appliedRateSession = 0
    /\ appliedRateSubEpoch = 0
    /\ priorityViolations = 0
    /\ duplicateInstallViolations = 0
    /\ inputBeforeFlushViolations = 0

StartProbe(r) ==
    /\ r \in Routes
    /\ installedRoute = 0
    /\ probeState[r] = "idle"
    /\ hasPlan
    /\ probeState' = [probeState EXCEPT ![r] = "running"]
    /\ UNCHANGED <<
        hasPlan, available, installedRoute,
        installedEpoch, captureSubEpoch, nextEpoch, controlOpen, mediaOpen,
        heldInputs, pendingRelease, inFlightUpdateSession,
        inFlightUpdateSubEpoch, appliedRateSession, appliedRateSubEpoch,
        priorityViolations, duplicateInstallViolations,
        inputBeforeFlushViolations
       >>

ProbeSucceed(r) ==
    /\ r \in Routes
    /\ installedRoute = 0
    /\ probeState[r] = "running"
    /\ r \in available
    /\ probeState' = [probeState EXCEPT ![r] = "succeeded"]
    /\ UNCHANGED <<
        hasPlan, available, installedRoute,
        installedEpoch, captureSubEpoch, nextEpoch, controlOpen, mediaOpen,
        heldInputs, pendingRelease, inFlightUpdateSession,
        inFlightUpdateSubEpoch, appliedRateSession, appliedRateSubEpoch,
        priorityViolations,
        duplicateInstallViolations, inputBeforeFlushViolations
       >>

ProbeFail(r) ==
    /\ r \in Routes
    /\ installedRoute = 0
    /\ probeState[r] = "running"
    /\ r \notin available
    /\ probeState' = [probeState EXCEPT ![r] = "failed"]
    /\ UNCHANGED <<
        hasPlan, available, installedRoute,
        installedEpoch, captureSubEpoch, nextEpoch, controlOpen, mediaOpen,
        heldInputs, pendingRelease, inFlightUpdateSession,
        inFlightUpdateSubEpoch, appliedRateSession, appliedRateSubEpoch,
        priorityViolations,
        duplicateInstallViolations, inputBeforeFlushViolations
       >>

InstallWinner(r) ==
    /\ r \in Routes
    /\ installedRoute = 0
    /\ nextEpoch \in Epochs
    /\ probeState[r] = "succeeded"
    /\ \A h \in Routes : h < r => probeState[h] = "failed"
    /\ priorityViolations' =
        IF (\E h \in Routes : h < r /\ probeState[h] # "failed")
           /\ priorityViolations < 2
        THEN priorityViolations + 1
        ELSE priorityViolations
    /\ duplicateInstallViolations' =
        IF (installedRoute # 0 /\ duplicateInstallViolations < 2)
        THEN duplicateInstallViolations + 1
        ELSE duplicateInstallViolations
    /\ probeState' = [x \in Routes |-> IF x = r THEN "idle" ELSE "cancelled"]
    /\ installedRoute' = r
    /\ installedEpoch' = nextEpoch
    /\ captureSubEpoch' = 0
    /\ nextEpoch' = nextEpoch + 1
    /\ controlOpen' = TRUE
    /\ mediaOpen' = (r \in TunnelRoutes)
    /\ appliedRateSession' = 0
    /\ appliedRateSubEpoch' = 0
    /\ UNCHANGED <<
        hasPlan, available, heldInputs, pendingRelease,
        inFlightUpdateSession, inFlightUpdateSubEpoch,
        inputBeforeFlushViolations
       >>

HoldInput ==
    /\ installedRoute # 0
    /\ controlOpen
    /\ ~pendingRelease
    /\ heldInputs = 0
    /\ inputBeforeFlushViolations' =
        IF (pendingRelease /\ inputBeforeFlushViolations < 2)
        THEN inputBeforeFlushViolations + 1
        ELSE inputBeforeFlushViolations
    /\ heldInputs' = 1
    /\ UNCHANGED <<
        hasPlan, available, probeState, installedRoute,
        installedEpoch, captureSubEpoch, nextEpoch, controlOpen, mediaOpen,
        pendingRelease, inFlightUpdateSession, inFlightUpdateSubEpoch,
        appliedRateSession, appliedRateSubEpoch,
        priorityViolations, duplicateInstallViolations
       >>

DropControlLane ==
    /\ installedRoute # 0
    /\ controlOpen
    /\ controlOpen' = FALSE
    /\ mediaOpen' = FALSE
    /\ installedRoute' = 0
    /\ pendingRelease' = (heldInputs = 1)
    /\ probeState' = [r \in Routes |-> "idle"]
    /\ appliedRateSession' = 0
    /\ appliedRateSubEpoch' = 0
    /\ UNCHANGED <<
        hasPlan, available, installedEpoch,
        captureSubEpoch, nextEpoch, heldInputs, inFlightUpdateSession,
        inFlightUpdateSubEpoch, priorityViolations,
        duplicateInstallViolations, inputBeforeFlushViolations
       >>

DropMediaLane ==
    /\ installedRoute \in TunnelRoutes
    /\ mediaOpen
    /\ controlOpen' = FALSE
    /\ mediaOpen' = FALSE
    /\ installedRoute' = 0
    /\ pendingRelease' = (heldInputs = 1)
    /\ probeState' = [r \in Routes |-> "idle"]
    /\ appliedRateSession' = 0
    /\ appliedRateSubEpoch' = 0
    /\ UNCHANGED <<
        hasPlan, available, installedEpoch,
        captureSubEpoch, nextEpoch, heldInputs, inFlightUpdateSession,
        inFlightUpdateSubEpoch, priorityViolations,
        duplicateInstallViolations, inputBeforeFlushViolations
       >>

FlushPendingRelease ==
    /\ pendingRelease
    /\ heldInputs' = 0
    /\ pendingRelease' = FALSE
    /\ UNCHANGED <<
        hasPlan, available, probeState, installedRoute,
        installedEpoch, captureSubEpoch, nextEpoch, controlOpen, mediaOpen,
        inFlightUpdateSession, inFlightUpdateSubEpoch, appliedRateSession,
        appliedRateSubEpoch, priorityViolations,
        duplicateInstallViolations, inputBeforeFlushViolations
       >>

StartCongestionUpdate ==
    /\ installedRoute \in TunnelRoutes
    /\ controlOpen
    /\ inFlightUpdateSession = 0
    /\ inFlightUpdateSession' = installedEpoch
    /\ inFlightUpdateSubEpoch' = captureSubEpoch
    /\ UNCHANGED <<
        hasPlan, available, probeState, installedRoute,
        installedEpoch, captureSubEpoch, nextEpoch, controlOpen, mediaOpen,
        heldInputs, pendingRelease, appliedRateSession, appliedRateSubEpoch,
        priorityViolations,
        duplicateInstallViolations, inputBeforeFlushViolations
       >>

ReplaceCaptureEpoch ==
    /\ installedRoute # 0
    /\ controlOpen
    /\ captureSubEpoch = 0
    /\ captureSubEpoch' = 1
    /\ appliedRateSession' = 0
    /\ appliedRateSubEpoch' = 0
    /\ UNCHANGED <<
        hasPlan, available, probeState, installedRoute,
        installedEpoch, nextEpoch, controlOpen, mediaOpen, heldInputs,
        pendingRelease, inFlightUpdateSession, inFlightUpdateSubEpoch,
        priorityViolations,
        duplicateInstallViolations, inputBeforeFlushViolations
       >>

CommitCongestionUpdate ==
    /\ inFlightUpdateSession # 0
    /\ IF installedRoute \in TunnelRoutes
          /\ controlOpen
          /\ inFlightUpdateSession = installedEpoch
          /\ inFlightUpdateSubEpoch = captureSubEpoch
       THEN
          /\ appliedRateSession' = inFlightUpdateSession
          /\ appliedRateSubEpoch' = inFlightUpdateSubEpoch
       ELSE
          /\ appliedRateSession' = appliedRateSession
          /\ appliedRateSubEpoch' = appliedRateSubEpoch
    /\ inFlightUpdateSession' = 0
    /\ inFlightUpdateSubEpoch' = 0
    /\ UNCHANGED <<
        hasPlan, available, probeState, installedRoute,
        installedEpoch, captureSubEpoch, nextEpoch, controlOpen, mediaOpen,
        heldInputs, pendingRelease,
        priorityViolations, duplicateInstallViolations,
        inputBeforeFlushViolations
       >>

ResetCycleOnPathChange ==
    /\ installedRoute = 0
    /\ \A r \in Routes : probeState[r] \in {"failed", "cancelled"}
    /\ probeState' = [r \in Routes |-> "idle"]
    /\ UNCHANGED <<
        hasPlan, available, installedRoute,
        installedEpoch, captureSubEpoch, nextEpoch, controlOpen, mediaOpen,
        heldInputs, pendingRelease, inFlightUpdateSession,
        inFlightUpdateSubEpoch, appliedRateSession, appliedRateSubEpoch,
        priorityViolations,
        duplicateInstallViolations, inputBeforeFlushViolations
       >>

BuyPlan ==
    /\ ~hasPlan
    /\ hasPlan' = TRUE
    /\ UNCHANGED <<
        available, probeState, installedRoute, installedEpoch, captureSubEpoch,
        nextEpoch, controlOpen, mediaOpen, heldInputs, pendingRelease,
        inFlightUpdateSession, inFlightUpdateSubEpoch, appliedRateSession,
        appliedRateSubEpoch, priorityViolations, duplicateInstallViolations,
        inputBeforeFlushViolations
       >>

EndPlan ==
    /\ hasPlan
    /\ hasPlan' = FALSE
    /\ probeState' = [r \in Routes |-> "cancelled"]
    /\ installedRoute' = 0
    /\ controlOpen' = FALSE
    /\ mediaOpen' = FALSE
    /\ pendingRelease' = (heldInputs = 1)
    /\ appliedRateSession' = 0
    /\ appliedRateSubEpoch' = 0
    /\ UNCHANGED <<
        available, installedEpoch, captureSubEpoch, nextEpoch, heldInputs,
        inFlightUpdateSession, inFlightUpdateSubEpoch, priorityViolations,
        duplicateInstallViolations, inputBeforeFlushViolations
       >>

Next ==
    \/ \E r \in Routes : StartProbe(r)
    \/ \E r \in Routes : ProbeSucceed(r)
    \/ \E r \in Routes : ProbeFail(r)
    \/ \E r \in Routes : InstallWinner(r)
    \/ HoldInput
    \/ DropControlLane
    \/ DropMediaLane
    \/ FlushPendingRelease
    \/ StartCongestionUpdate
    \/ ReplaceCaptureEpoch
    \/ CommitCongestionUpdate
    \/ ResetCycleOnPathChange
    \/ BuyPlan
    \/ EndPlan

Spec == Init /\ [][Next]_vars /\ WF_vars(FlushPendingRelease)

SessionNeedsPlan ==
    ~hasPlan =>
        (/\ installedRoute = 0
         /\ \A r \in Routes : probeState[r] \notin {"running", "succeeded"})

OrderedRoutePriority ==
    /\ priorityViolations = 0
    /\ duplicateInstallViolations = 0

SymmetricTeardownAndInputRelease ==
    /\ mediaOpen => (controlOpen /\ installedRoute \in TunnelRoutes)
    /\ (~controlOpen) => (~mediaOpen /\ installedRoute = 0)
    /\ inputBeforeFlushViolations = 0
    /\ (installedRoute = 0 /\ ~pendingRelease) => (heldInputs = 0)

EpochFencedCongestion ==
    (appliedRateSession # 0) =>
        (/\ installedRoute \in TunnelRoutes
         /\ controlOpen
         /\ appliedRateSession = installedEpoch
         /\ appliedRateSubEpoch = captureSubEpoch)

DroppedInputsEventuallyRelease ==
    [](pendingRelease => <>(~pendingRelease /\ heldInputs = 0))

=============================================================================

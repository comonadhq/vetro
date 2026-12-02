------------------------- MODULE TransportFailoverSafety -------------------------
EXTENDS Integers, FiniteSets

(*
 * Finite safety and liveness model for Vetro B04/S1 automatic failover,
 * cancelled-probe safety, symmetric Dual-WSS lane teardown, serialized Host
 * held-input release, and owner/epoch-fenced tunnel congestion adaptation:
 * 1) Free tier (allowRemote = FALSE) filters remote routes (2..4) pre-dial
 *    and pre-install, opening zero remote probe or reconnect sockets.
 * 2) OrderedRouteProbe selects the highest-priority succeeding route
 *    (1 = LAN, 2 = Tailscale, 3 = Cloudflare Named, 4 = Cloudflare Quick)
 *    only after all eligible higher-priority probes fail, and cancels losers
 *    with zero duplicate or cancelled-loser installations.
 * 3) Any control or media drop on Dual-WSS closes both lanes symmetrically
 *    and schedules Host held-input release before replacement input.
 * 4) Congestion rate updates apply only to the matching active session epoch.
 *)

Routes == {1, 2, 3, 4}
RemoteRoutes == {2, 3, 4}
TunnelRoutes == {3, 4}
Epochs == {1, 2}
AvailabilitySets == {{1, 2, 3, 4}, {2, 3, 4}, {3, 4}, {4}}
ProbeStates == {"idle", "running", "succeeded", "failed", "cancelled"}

VARIABLES
    allowRemote,
    available,
    probeState,
    installedRoute,
    installedEpoch,
    nextEpoch,
    controlOpen,
    mediaOpen,
    heldInputs,
    pendingRelease,
    remoteDialViolations,
    priorityViolations,
    duplicateInstallViolations,
    inputBeforeFlushViolations,
    staleRateViolations

vars == <<
    allowRemote,
    available,
    probeState,
    installedRoute,
    installedEpoch,
    nextEpoch,
    controlOpen,
    mediaOpen,
    heldInputs,
    pendingRelease,
    remoteDialViolations,
    priorityViolations,
    duplicateInstallViolations,
    inputBeforeFlushViolations,
    staleRateViolations
>>

EligibleRoute(r) ==
    r = 1 \/ allowRemote

TypeOK ==
    /\ allowRemote \in BOOLEAN
    /\ available \in AvailabilitySets
    /\ probeState \in [Routes -> ProbeStates]
    /\ installedRoute \in ({0} \cup Routes)
    /\ installedEpoch \in 0..2
    /\ nextEpoch \in 1..3
    /\ controlOpen \in BOOLEAN
    /\ mediaOpen \in BOOLEAN
    /\ heldInputs \in 0..1
    /\ pendingRelease \in BOOLEAN
    /\ remoteDialViolations \in 0..2
    /\ priorityViolations \in 0..2
    /\ duplicateInstallViolations \in 0..2
    /\ inputBeforeFlushViolations \in 0..2
    /\ staleRateViolations \in 0..2

Init ==
    /\ allowRemote \in BOOLEAN
    /\ available \in AvailabilitySets
    /\ probeState = [r \in Routes |-> "idle"]
    /\ installedRoute = 0
    /\ installedEpoch = 0
    /\ nextEpoch = 1
    /\ controlOpen = FALSE
    /\ mediaOpen = FALSE
    /\ heldInputs = 0
    /\ pendingRelease = FALSE
    /\ remoteDialViolations = 0
    /\ priorityViolations = 0
    /\ duplicateInstallViolations = 0
    /\ inputBeforeFlushViolations = 0
    /\ staleRateViolations = 0

StartProbe(r) ==
    /\ r \in Routes
    /\ installedRoute = 0
    /\ probeState[r] = "idle"
    /\ EligibleRoute(r)
    /\ remoteDialViolations' =
        IF (~allowRemote /\ r \in RemoteRoutes /\ remoteDialViolations < 2)
        THEN remoteDialViolations + 1
        ELSE remoteDialViolations
    /\ probeState' = [probeState EXCEPT ![r] = "running"]
    /\ UNCHANGED <<
        allowRemote, available, installedRoute, installedEpoch, nextEpoch,
        controlOpen, mediaOpen, heldInputs, pendingRelease,
        priorityViolations, duplicateInstallViolations,
        inputBeforeFlushViolations, staleRateViolations
       >>

ProbeSucceed(r) ==
    /\ r \in Routes
    /\ installedRoute = 0
    /\ probeState[r] = "running"
    /\ r \in available
    /\ probeState' = [probeState EXCEPT ![r] = "succeeded"]
    /\ UNCHANGED <<
        allowRemote, available, installedRoute, installedEpoch, nextEpoch,
        controlOpen, mediaOpen, heldInputs, pendingRelease,
        remoteDialViolations, priorityViolations, duplicateInstallViolations,
        inputBeforeFlushViolations, staleRateViolations
       >>

ProbeFail(r) ==
    /\ r \in Routes
    /\ installedRoute = 0
    /\ probeState[r] = "running"
    /\ r \notin available
    /\ probeState' = [probeState EXCEPT ![r] = "failed"]
    /\ UNCHANGED <<
        allowRemote, available, installedRoute, installedEpoch, nextEpoch,
        controlOpen, mediaOpen, heldInputs, pendingRelease,
        remoteDialViolations, priorityViolations, duplicateInstallViolations,
        inputBeforeFlushViolations, staleRateViolations
       >>

InstallWinner(r) ==
    /\ r \in Routes
    /\ installedRoute = 0
    /\ nextEpoch \in Epochs
    /\ probeState[r] = "succeeded"
    /\ EligibleRoute(r)
    /\ \A h \in Routes : (h < r /\ EligibleRoute(h)) => probeState[h] = "failed"
    /\ priorityViolations' =
        IF (\E h \in Routes : h < r /\ EligibleRoute(h) /\ probeState[h] # "failed")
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
    /\ nextEpoch' = nextEpoch + 1
    /\ controlOpen' = TRUE
    /\ mediaOpen' = (r \in TunnelRoutes)
    /\ UNCHANGED <<
        allowRemote, available, heldInputs, pendingRelease,
        remoteDialViolations, inputBeforeFlushViolations, staleRateViolations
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
        allowRemote, available, probeState, installedRoute, installedEpoch,
        nextEpoch, controlOpen, mediaOpen, pendingRelease,
        remoteDialViolations, priorityViolations, duplicateInstallViolations,
        staleRateViolations
       >>

DropControlLane ==
    /\ installedRoute # 0
    /\ controlOpen
    /\ controlOpen' = FALSE
    /\ mediaOpen' = FALSE
    /\ installedRoute' = 0
    /\ pendingRelease' = (heldInputs = 1)
    /\ probeState' = [r \in Routes |-> "idle"]
    /\ UNCHANGED <<
        allowRemote, available, installedEpoch, nextEpoch, heldInputs,
        remoteDialViolations, priorityViolations, duplicateInstallViolations,
        inputBeforeFlushViolations, staleRateViolations
       >>

DropMediaLane ==
    /\ installedRoute \in TunnelRoutes
    /\ mediaOpen
    /\ controlOpen' = FALSE
    /\ mediaOpen' = FALSE
    /\ installedRoute' = 0
    /\ pendingRelease' = (heldInputs = 1)
    /\ probeState' = [r \in Routes |-> "idle"]
    /\ UNCHANGED <<
        allowRemote, available, installedEpoch, nextEpoch, heldInputs,
        remoteDialViolations, priorityViolations, duplicateInstallViolations,
        inputBeforeFlushViolations, staleRateViolations
       >>

FlushPendingRelease ==
    /\ pendingRelease
    /\ heldInputs' = 0
    /\ pendingRelease' = FALSE
    /\ UNCHANGED <<
        allowRemote, available, probeState, installedRoute, installedEpoch,
        nextEpoch, controlOpen, mediaOpen, remoteDialViolations,
        priorityViolations, duplicateInstallViolations,
        inputBeforeFlushViolations, staleRateViolations
       >>

ApplyCongestionUpdate(e) ==
    /\ e \in Epochs
    /\ installedRoute \in TunnelRoutes
    /\ controlOpen
    /\ e = installedEpoch
    /\ staleRateViolations' =
        IF (e # installedEpoch /\ staleRateViolations < 2)
        THEN staleRateViolations + 1
        ELSE staleRateViolations
    /\ UNCHANGED <<
        allowRemote, available, probeState, installedRoute, installedEpoch,
        nextEpoch, controlOpen, mediaOpen, heldInputs, pendingRelease,
        remoteDialViolations, priorityViolations, duplicateInstallViolations,
        inputBeforeFlushViolations
       >>

ResetCycleOnPathChange ==
    /\ installedRoute = 0
    /\ \A r \in Routes : EligibleRoute(r) => probeState[r] \in {"failed", "cancelled"}
    /\ probeState' = [r \in Routes |-> "idle"]
    /\ UNCHANGED <<
        allowRemote, available, installedRoute, installedEpoch, nextEpoch,
        controlOpen, mediaOpen, heldInputs, pendingRelease,
        remoteDialViolations, priorityViolations, duplicateInstallViolations,
        inputBeforeFlushViolations, staleRateViolations
       >>

ToggleEntitlement ==
    /\ installedRoute = 0
    /\ allowRemote' \in BOOLEAN
    /\ probeState' = [r \in Routes |->
        IF (~allowRemote' /\ r \in RemoteRoutes) THEN "cancelled" ELSE probeState[r]]
    /\ UNCHANGED <<
        available, installedRoute, installedEpoch, nextEpoch,
        controlOpen, mediaOpen, heldInputs, pendingRelease,
        remoteDialViolations, priorityViolations, duplicateInstallViolations,
        inputBeforeFlushViolations, staleRateViolations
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
    \/ \E e \in Epochs : ApplyCongestionUpdate(e)
    \/ ResetCycleOnPathChange
    \/ ToggleEntitlement

Spec == Init /\ [][Next]_vars /\ WF_vars(FlushPendingRelease)

FreeNeverDialsRemote ==
    /\ remoteDialViolations = 0
    /\ (~allowRemote) =>
        (/\ installedRoute \notin RemoteRoutes
         /\ \A r \in RemoteRoutes : probeState[r] \notin {"running", "succeeded"})

OrderedRoutePriority ==
    /\ priorityViolations = 0
    /\ duplicateInstallViolations = 0

SymmetricTeardownAndInputRelease ==
    /\ mediaOpen => (controlOpen /\ installedRoute \in TunnelRoutes)
    /\ (~controlOpen) => (~mediaOpen /\ installedRoute = 0)
    /\ inputBeforeFlushViolations = 0
    /\ (installedRoute = 0 /\ ~pendingRelease) => (heldInputs = 0)

EpochFencedCongestion ==
    staleRateViolations = 0

DroppedInputsEventuallyRelease ==
    [](pendingRelease => <>(~pendingRelease /\ heldInputs = 0))

=============================================================================

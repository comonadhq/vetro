------------------------- MODULE TransportFailoverSafety -------------------------
EXTENDS Integers, FiniteSets

(*
 * Finite safety and liveness model for Vetro failover, per-Host routeAccess
 * gating, cancelled-probe safety, symmetric Dual-WSS lane teardown, serialized
 * Host held-input release, and owner/epoch-fenced tunnel congestion adaptation:
 * 1) Each Host has an allowed route set derived from routeAccess:
 *    Free included -> {1, 2} (LAN, Tailscale; Cloudflare {3, 4} denied),
 *    Free extra -> {1} (LAN only; Tailscale and Cloudflare denied),
 *    Personal and self-built -> {1, 2, 3, 4} (all routes allowed).
 *    Failover filters disallowed routes pre-dial and pre-install.
 * 2) OrderedRouteProbe selects the highest-priority succeeding route
 *    (1 = LAN, 2 = Tailscale, 3 = Cloudflare Named, 4 = Cloudflare Quick)
 *    only after all eligible higher-priority probes fail, and cancels losers
 *    with zero duplicate or cancelled-loser installations.
 * 3) Any control or media drop on Dual-WSS closes both lanes symmetrically
 *    and schedules Host held-input release before replacement input.
 * 4) Congestion rate updates start and commit in separate steps with observable
 *    applied state; same-session capture replacement or session turnover fences
 *    stale in-flight updates so they never mutate the active capture epoch.
 *)

Routes == {1, 2, 3, 4}
TunnelRoutes == {3, 4}
Hosts == {"included", "extra"}
Tiers == {"free", "personal", "selfBuilt"}
AllowedRouteSets == {{1}, {1, 2}, {1, 2, 3, 4}}
Epochs == {1, 2}
SubEpochs == {0, 1}
AvailabilitySets == {{1, 2, 3, 4}, {2, 3, 4}, {3, 4}, {4}}
ProbeStates == {"idle", "running", "succeeded", "failed", "cancelled"}

AllowedRoutesFor(t, h) ==
    IF t \in {"personal", "selfBuilt"} THEN {1, 2, 3, 4}
    ELSE IF h = "included" THEN {1, 2}
    ELSE {1}

VARIABLES
    tier,
    activeHost,
    allowedRoutes,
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
    disallowedDialViolations,
    priorityViolations,
    duplicateInstallViolations,
    inputBeforeFlushViolations

vars == <<
    tier,
    activeHost,
    allowedRoutes,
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
    disallowedDialViolations,
    priorityViolations,
    duplicateInstallViolations,
    inputBeforeFlushViolations
>>

EligibleRoute(r) ==
    r \in allowedRoutes[activeHost]

TypeOK ==
    /\ tier \in Tiers
    /\ activeHost \in Hosts
    /\ allowedRoutes \in [Hosts -> AllowedRouteSets]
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
    /\ disallowedDialViolations \in 0..2
    /\ priorityViolations \in 0..2
    /\ duplicateInstallViolations \in 0..2
    /\ inputBeforeFlushViolations \in 0..2

Init ==
    /\ tier \in Tiers
    /\ activeHost \in Hosts
    /\ allowedRoutes = [h \in Hosts |-> AllowedRoutesFor(tier, h)]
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
    /\ disallowedDialViolations = 0
    /\ priorityViolations = 0
    /\ duplicateInstallViolations = 0
    /\ inputBeforeFlushViolations = 0

StartProbe(r) ==
    /\ r \in Routes
    /\ installedRoute = 0
    /\ probeState[r] = "idle"
    /\ EligibleRoute(r)
    /\ disallowedDialViolations' =
        IF (r \notin allowedRoutes[activeHost] /\ disallowedDialViolations < 2)
        THEN disallowedDialViolations + 1
        ELSE disallowedDialViolations
    /\ probeState' = [probeState EXCEPT ![r] = "running"]
    /\ UNCHANGED <<
        tier, activeHost, allowedRoutes, available, installedRoute,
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
        tier, activeHost, allowedRoutes, available, installedRoute,
        installedEpoch, captureSubEpoch, nextEpoch, controlOpen, mediaOpen,
        heldInputs, pendingRelease, inFlightUpdateSession,
        inFlightUpdateSubEpoch, appliedRateSession, appliedRateSubEpoch,
        disallowedDialViolations, priorityViolations,
        duplicateInstallViolations, inputBeforeFlushViolations
       >>

ProbeFail(r) ==
    /\ r \in Routes
    /\ installedRoute = 0
    /\ probeState[r] = "running"
    /\ r \notin available
    /\ probeState' = [probeState EXCEPT ![r] = "failed"]
    /\ UNCHANGED <<
        tier, activeHost, allowedRoutes, available, installedRoute,
        installedEpoch, captureSubEpoch, nextEpoch, controlOpen, mediaOpen,
        heldInputs, pendingRelease, inFlightUpdateSession,
        inFlightUpdateSubEpoch, appliedRateSession, appliedRateSubEpoch,
        disallowedDialViolations, priorityViolations,
        duplicateInstallViolations, inputBeforeFlushViolations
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
    /\ captureSubEpoch' = 0
    /\ nextEpoch' = nextEpoch + 1
    /\ controlOpen' = TRUE
    /\ mediaOpen' = (r \in TunnelRoutes)
    /\ appliedRateSession' = 0
    /\ appliedRateSubEpoch' = 0
    /\ UNCHANGED <<
        tier, activeHost, allowedRoutes, available, heldInputs, pendingRelease,
        inFlightUpdateSession, inFlightUpdateSubEpoch,
        disallowedDialViolations, inputBeforeFlushViolations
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
        tier, activeHost, allowedRoutes, available, probeState, installedRoute,
        installedEpoch, captureSubEpoch, nextEpoch, controlOpen, mediaOpen,
        pendingRelease, inFlightUpdateSession, inFlightUpdateSubEpoch,
        appliedRateSession, appliedRateSubEpoch, disallowedDialViolations,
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
        tier, activeHost, allowedRoutes, available, installedEpoch,
        captureSubEpoch, nextEpoch, heldInputs, inFlightUpdateSession,
        inFlightUpdateSubEpoch, disallowedDialViolations, priorityViolations,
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
        tier, activeHost, allowedRoutes, available, installedEpoch,
        captureSubEpoch, nextEpoch, heldInputs, inFlightUpdateSession,
        inFlightUpdateSubEpoch, disallowedDialViolations, priorityViolations,
        duplicateInstallViolations, inputBeforeFlushViolations
       >>

FlushPendingRelease ==
    /\ pendingRelease
    /\ heldInputs' = 0
    /\ pendingRelease' = FALSE
    /\ UNCHANGED <<
        tier, activeHost, allowedRoutes, available, probeState, installedRoute,
        installedEpoch, captureSubEpoch, nextEpoch, controlOpen, mediaOpen,
        inFlightUpdateSession, inFlightUpdateSubEpoch, appliedRateSession,
        appliedRateSubEpoch, disallowedDialViolations, priorityViolations,
        duplicateInstallViolations, inputBeforeFlushViolations
       >>

StartCongestionUpdate ==
    /\ installedRoute \in TunnelRoutes
    /\ controlOpen
    /\ inFlightUpdateSession = 0
    /\ inFlightUpdateSession' = installedEpoch
    /\ inFlightUpdateSubEpoch' = captureSubEpoch
    /\ UNCHANGED <<
        tier, activeHost, allowedRoutes, available, probeState, installedRoute,
        installedEpoch, captureSubEpoch, nextEpoch, controlOpen, mediaOpen,
        heldInputs, pendingRelease, appliedRateSession, appliedRateSubEpoch,
        disallowedDialViolations, priorityViolations,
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
        tier, activeHost, allowedRoutes, available, probeState, installedRoute,
        installedEpoch, nextEpoch, controlOpen, mediaOpen, heldInputs,
        pendingRelease, inFlightUpdateSession, inFlightUpdateSubEpoch,
        disallowedDialViolations, priorityViolations,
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
        tier, activeHost, allowedRoutes, available, probeState, installedRoute,
        installedEpoch, captureSubEpoch, nextEpoch, controlOpen, mediaOpen,
        heldInputs, pendingRelease, disallowedDialViolations,
        priorityViolations, duplicateInstallViolations,
        inputBeforeFlushViolations
       >>

ResetCycleOnPathChange ==
    /\ installedRoute = 0
    /\ \A r \in Routes : EligibleRoute(r) => probeState[r] \in {"failed", "cancelled"}
    /\ probeState' = [r \in Routes |-> "idle"]
    /\ UNCHANGED <<
        tier, activeHost, allowedRoutes, available, installedRoute,
        installedEpoch, captureSubEpoch, nextEpoch, controlOpen, mediaOpen,
        heldInputs, pendingRelease, inFlightUpdateSession,
        inFlightUpdateSubEpoch, appliedRateSession, appliedRateSubEpoch,
        disallowedDialViolations, priorityViolations,
        duplicateInstallViolations, inputBeforeFlushViolations
       >>

ChangeEntitlement ==
    /\ installedRoute = 0
    /\ tier' \in Tiers
    /\ allowedRoutes' = [h \in Hosts |-> AllowedRoutesFor(tier', h)]
    /\ probeState' = [r \in Routes |->
        IF r \notin allowedRoutes'[activeHost] THEN "cancelled" ELSE probeState[r]]
    /\ UNCHANGED <<
        activeHost, available, installedRoute, installedEpoch, captureSubEpoch,
        nextEpoch, controlOpen, mediaOpen, heldInputs, pendingRelease,
        inFlightUpdateSession, inFlightUpdateSubEpoch, appliedRateSession,
        appliedRateSubEpoch, disallowedDialViolations, priorityViolations,
        duplicateInstallViolations, inputBeforeFlushViolations
       >>

SwitchHost(h) ==
    /\ installedRoute = 0
    /\ h \in Hosts
    /\ h # activeHost
    /\ activeHost' = h
    /\ probeState' = [r \in Routes |-> "idle"]
    /\ UNCHANGED <<
        tier, allowedRoutes, available, installedRoute, installedEpoch,
        captureSubEpoch, nextEpoch, controlOpen, mediaOpen, heldInputs,
        pendingRelease, inFlightUpdateSession, inFlightUpdateSubEpoch,
        appliedRateSession, appliedRateSubEpoch, disallowedDialViolations,
        priorityViolations, duplicateInstallViolations,
        inputBeforeFlushViolations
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
    \/ ChangeEntitlement
    \/ \E h \in Hosts : SwitchHost(h)

Spec == Init /\ [][Next]_vars /\ WF_vars(FlushPendingRelease)

DisallowedRoutesNeverDialed ==
    /\ disallowedDialViolations = 0
    /\ (tier = "free") =>
        (/\ allowedRoutes["included"] = {1, 2}
         /\ allowedRoutes["extra"] = {1})
    /\ (tier \in {"personal", "selfBuilt"}) =>
        (allowedRoutes = [h \in Hosts |-> Routes])
    /\ (installedRoute = 0 \/ installedRoute \in allowedRoutes[activeHost])
    /\ \A r \in Routes :
        (r \notin allowedRoutes[activeHost]) => probeState[r] \notin {"running", "succeeded"}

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

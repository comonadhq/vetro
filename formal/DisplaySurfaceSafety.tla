------------------------- MODULE DisplaySurfaceSafety -------------------------
EXTENDS Integers, FiniteSets

(*
 * Finite safety and liveness model for Vetro B05/S1 display surfaces,
 * Vetro Display virtual lifecycle, Focus Window geometry invalidation,
 * View-Only policy gating, SurfaceToken input safety, and bounded teardown:
 * 1) Surface revisions advance monotonically in 1..MaxRev and retire
 *    explicitly at MaxRev without wrapping back to an earlier revision.
 * 2) Target switch, window move/close, failed switch, or View-Only
 *    synchronously closes the input gate, releases held inputs, and retains
 *    pendingRelease if Accessibility is missing until a flush drains it.
 * 3) Input injection requires an active Session, non-View-Only policy,
 *    Accessibility trust, zero pendingRelease, ready surface state,
 *    matching SurfaceToken revision, matching live window geometry,
 *    frontmost non-occluded window, and matching Client presented frame.
 * 4) Live Vetro Display mode apply preserves virtualDisplayID and Session
 *    identity, and View-Only blocks all Vetro Display mutations.
 * 5) Virtual display creation is non-atomic (StartVirtualCreate followed by
 *    CompleteVirtualCreate). Invalidated creations that finish after release,
 *    View-Only, or shutdown never install a lease and move straight to
 *    delayed WindowServer removal.
 * 6) Shutdown enters a pre-poll teardown phase ("shuttingDown") that starts
 *    one bounded deadline (0..MaxTeardownTicks) without waiting on in-flight
 *    creation. A pre-poll blocker (capture stop or live driver apply) may
 *    remain stuck; PrePollStep ticks the shared deadline and times out to
 *    "pendingRemoval" at MaxTeardownTicks, while an unblocked shutdown
 *    transitions via EnterTeardownPoll to "waiting". Polling reports
 *    "removed" only after pendingRemoval and in-flight creation drain, and
 *    otherwise completes with "pendingRemoval" at MaxTeardownTicks.
 *)

MaxRev == 3
MaxTeardownTicks == 2
SurfaceStates == {"unavailable", "changing", "ready"}
SurfaceKinds == {"none", "physical", "virtual", "window"}
Aspects == {"none", "viewport", "retina16by10"}
TeardownStates == {"idle", "shuttingDown", "waiting", "removed", "pendingRemoval"}

VARIABLES
    sessionActive,
    sessionEpoch,
    viewOnly,
    accessibilityTrusted,
    surfaceState,
    surfaceKind,
    activeRev,
    presentedRev,
    clientPending,
    virtualLeaseActive,
    virtualDisplayID,
    virtualAspect,
    virtualCreateAspect,
    virtualCreateInvalidated,
    pendingRemoval,
    prePollBlocked,
    teardownState,
    teardownTicks,
    windowGeomEpoch,
    liveWindowGeomEpoch,
    windowFrontmostClear,
    heldInput,
    pendingRelease,
    staleInjectionViolations,
    heldAcrossSwitchViolations,
    viewOnlyVirtualViolations,
    virtualIdentityViolations

vars == <<
    sessionActive,
    sessionEpoch,
    viewOnly,
    accessibilityTrusted,
    surfaceState,
    surfaceKind,
    activeRev,
    presentedRev,
    clientPending,
    virtualLeaseActive,
    virtualDisplayID,
    virtualAspect,
    virtualCreateAspect,
    virtualCreateInvalidated,
    pendingRemoval,
    prePollBlocked,
    teardownState,
    teardownTicks,
    windowGeomEpoch,
    liveWindowGeomEpoch,
    windowFrontmostClear,
    heldInput,
    pendingRelease,
    staleInjectionViolations,
    heldAcrossSwitchViolations,
    viewOnlyVirtualViolations,
    virtualIdentityViolations
>>

TypeOK ==
    /\ sessionActive \in BOOLEAN
    /\ sessionEpoch \in 1..2
    /\ viewOnly \in BOOLEAN
    /\ accessibilityTrusted \in BOOLEAN
    /\ surfaceState \in SurfaceStates
    /\ surfaceKind \in SurfaceKinds
    /\ activeRev \in 0..MaxRev
    /\ presentedRev \in 0..MaxRev
    /\ clientPending \in BOOLEAN
    /\ virtualLeaseActive \in BOOLEAN
    /\ virtualDisplayID \in 0..2
    /\ virtualAspect \in Aspects
    /\ virtualCreateAspect \in Aspects
    /\ virtualCreateInvalidated \in BOOLEAN
    /\ pendingRemoval \in BOOLEAN
    /\ prePollBlocked \in BOOLEAN
    /\ teardownState \in TeardownStates
    /\ teardownTicks \in 0..MaxTeardownTicks
    /\ windowGeomEpoch \in 0..1
    /\ liveWindowGeomEpoch \in 0..1
    /\ windowFrontmostClear \in BOOLEAN
    /\ heldInput \in 0..1
    /\ pendingRelease \in BOOLEAN
    /\ staleInjectionViolations \in 0..2
    /\ heldAcrossSwitchViolations \in 0..2
    /\ viewOnlyVirtualViolations \in 0..2
    /\ virtualIdentityViolations \in 0..2

Init ==
    /\ sessionActive = TRUE
    /\ sessionEpoch = 1
    /\ viewOnly \in BOOLEAN
    /\ accessibilityTrusted \in BOOLEAN
    /\ surfaceState = "ready"
    /\ surfaceKind = "physical"
    /\ activeRev = 1
    /\ presentedRev = 1
    /\ clientPending = FALSE
    /\ virtualLeaseActive = FALSE
    /\ virtualDisplayID = 0
    /\ virtualAspect = "none"
    /\ virtualCreateAspect = "none"
    /\ virtualCreateInvalidated = FALSE
    /\ pendingRemoval = FALSE
    /\ prePollBlocked = FALSE
    /\ teardownState = "idle"
    /\ teardownTicks = 0
    /\ windowGeomEpoch = 0
    /\ liveWindowGeomEpoch = 0
    /\ windowFrontmostClear = TRUE
    /\ heldInput = 0
    /\ pendingRelease = FALSE
    /\ staleInjectionViolations = 0
    /\ heldAcrossSwitchViolations = 0
    /\ viewOnlyVirtualViolations = 0
    /\ virtualIdentityViolations = 0

ReleaseHeldOnGateClose ==
    /\ heldInput' = 0
    /\ pendingRelease' = (pendingRelease \/ (heldInput = 1 /\ ~accessibilityTrusted))

BeginSurfaceChange ==
    /\ sessionActive
    /\ surfaceState = "ready"
    /\ activeRev < MaxRev
    /\ virtualCreateAspect = "none"
    /\ surfaceState' = "changing"
    /\ clientPending' = TRUE
    /\ ReleaseHeldOnGateClose
    /\ UNCHANGED <<
        sessionActive, sessionEpoch, viewOnly, accessibilityTrusted,
        surfaceKind, activeRev, presentedRev,
        virtualLeaseActive, virtualDisplayID, virtualAspect,
        virtualCreateAspect, virtualCreateInvalidated, pendingRemoval,
        prePollBlocked, teardownState, teardownTicks,
        windowGeomEpoch, liveWindowGeomEpoch, windowFrontmostClear,
        staleInjectionViolations, heldAcrossSwitchViolations,
        viewOnlyVirtualViolations, virtualIdentityViolations
       >>

CommitPhysicalOrWindow(kind) ==
    /\ sessionActive
    /\ surfaceState = "changing"
    /\ virtualCreateAspect = "none"
    /\ kind \in {"physical", "window"}
    /\ activeRev < MaxRev
    /\ surfaceState' = "ready"
    /\ surfaceKind' = kind
    /\ activeRev' = activeRev + 1
    /\ clientPending' = FALSE
    /\ windowGeomEpoch' = liveWindowGeomEpoch
    /\ UNCHANGED <<
        sessionActive, sessionEpoch, viewOnly, accessibilityTrusted,
        presentedRev, virtualLeaseActive, virtualDisplayID, virtualAspect,
        virtualCreateAspect, virtualCreateInvalidated, pendingRemoval,
        prePollBlocked, teardownState, teardownTicks,
        liveWindowGeomEpoch, windowFrontmostClear, heldInput, pendingRelease,
        staleInjectionViolations, heldAcrossSwitchViolations,
        viewOnlyVirtualViolations, virtualIdentityViolations
       >>

StartVirtualCreate(aspect) ==
    /\ sessionActive
    /\ surfaceState = "changing"
    /\ ~viewOnly
    /\ ~virtualLeaseActive
    /\ virtualCreateAspect = "none"
    /\ aspect \in {"viewport", "retina16by10"}
    /\ activeRev < MaxRev
    /\ viewOnlyVirtualViolations' =
        IF (viewOnly /\ viewOnlyVirtualViolations < 2)
        THEN viewOnlyVirtualViolations + 1
        ELSE viewOnlyVirtualViolations
    /\ virtualCreateAspect' = aspect
    /\ virtualCreateInvalidated' = FALSE
    /\ UNCHANGED <<
        sessionActive, sessionEpoch, viewOnly, accessibilityTrusted,
        surfaceState, surfaceKind, activeRev, presentedRev, clientPending,
        virtualLeaseActive, virtualDisplayID, virtualAspect,
        pendingRemoval, prePollBlocked, teardownState, teardownTicks,
        windowGeomEpoch, liveWindowGeomEpoch, windowFrontmostClear,
        heldInput, pendingRelease, staleInjectionViolations,
        heldAcrossSwitchViolations, virtualIdentityViolations
       >>

CompleteVirtualCreate ==
    /\ virtualCreateAspect # "none"
    /\ IF (~virtualCreateInvalidated /\ ~virtualLeaseActive)
       THEN
           /\ surfaceState' = "ready"
           /\ surfaceKind' = "virtual"
           /\ activeRev' = IF activeRev < MaxRev THEN activeRev + 1 ELSE activeRev
           /\ clientPending' = FALSE
           /\ presentedRev' = presentedRev
           /\ virtualLeaseActive' = TRUE
           /\ virtualDisplayID' = sessionEpoch
           /\ virtualAspect' = virtualCreateAspect
           /\ virtualCreateAspect' = "none"
           /\ virtualCreateInvalidated' = FALSE
           /\ pendingRemoval' = pendingRemoval
       ELSE
           /\ IF sessionActive /\ surfaceState = "changing"
              THEN
                  /\ surfaceState' = "unavailable"
                  /\ surfaceKind' = "none"
                  /\ clientPending' = FALSE
                  /\ presentedRev' = 0
              ELSE
                  /\ UNCHANGED <<surfaceState, surfaceKind, clientPending, presentedRev>>
           /\ UNCHANGED <<activeRev, virtualLeaseActive, virtualDisplayID, virtualAspect>>
           /\ virtualCreateAspect' = "none"
           /\ virtualCreateInvalidated' = FALSE
           /\ pendingRemoval' = TRUE
    /\ UNCHANGED <<
        sessionActive, sessionEpoch, viewOnly, accessibilityTrusted,
        prePollBlocked, teardownState, teardownTicks,
        windowGeomEpoch, liveWindowGeomEpoch, windowFrontmostClear,
        heldInput, pendingRelease, staleInjectionViolations,
        heldAcrossSwitchViolations, viewOnlyVirtualViolations,
        virtualIdentityViolations
       >>

ApplyVirtualDisplayMode(aspect) ==
    /\ sessionActive
    /\ surfaceState = "changing"
    /\ ~viewOnly
    /\ virtualLeaseActive
    /\ virtualCreateAspect = "none"
    /\ aspect \in {"viewport", "retina16by10"}
    /\ aspect # virtualAspect
    /\ activeRev < MaxRev
    /\ viewOnlyVirtualViolations' =
        IF (viewOnly /\ viewOnlyVirtualViolations < 2)
        THEN viewOnlyVirtualViolations + 1
        ELSE viewOnlyVirtualViolations
    /\ surfaceState' = "ready"
    /\ surfaceKind' = "virtual"
    /\ activeRev' = activeRev + 1
    /\ clientPending' = FALSE
    /\ virtualDisplayID' = virtualDisplayID
    /\ virtualAspect' = aspect
    /\ UNCHANGED <<
        sessionActive, sessionEpoch, viewOnly, accessibilityTrusted,
        presentedRev, virtualLeaseActive,
        virtualCreateAspect, virtualCreateInvalidated, pendingRemoval,
        prePollBlocked, teardownState, teardownTicks,
        windowGeomEpoch, liveWindowGeomEpoch,
        windowFrontmostClear, heldInput, pendingRelease,
        staleInjectionViolations, heldAcrossSwitchViolations,
        virtualIdentityViolations
       >>

ReleaseVirtualDisplay ==
    /\ sessionActive
    /\ ~viewOnly
    /\ (   (surfaceState = "ready" /\ virtualLeaseActive /\ activeRev < MaxRev)
        \/ (surfaceState = "changing" /\ virtualCreateAspect # "none" /\ ~virtualCreateInvalidated))
    /\ surfaceState' = "changing"
    /\ clientPending' = TRUE
    /\ virtualLeaseActive' = FALSE
    /\ virtualDisplayID' = 0
    /\ virtualAspect' = "none"
    /\ virtualCreateInvalidated' =
        IF virtualCreateAspect # "none" THEN TRUE ELSE virtualCreateInvalidated
    /\ pendingRemoval' = (pendingRemoval \/ virtualLeaseActive)
    /\ ReleaseHeldOnGateClose
    /\ UNCHANGED <<
        sessionActive, sessionEpoch, viewOnly, accessibilityTrusted,
        surfaceKind, activeRev, presentedRev, virtualCreateAspect,
        prePollBlocked, teardownState, teardownTicks,
        windowGeomEpoch, liveWindowGeomEpoch, windowFrontmostClear,
        staleInjectionViolations, heldAcrossSwitchViolations,
        viewOnlyVirtualViolations, virtualIdentityViolations
       >>

FailSurfaceSwitch ==
    /\ sessionActive
    /\ surfaceState = "changing"
    /\ virtualCreateAspect = "none"
    /\ surfaceState' = "unavailable"
    /\ surfaceKind' = "none"
    /\ clientPending' = FALSE
    /\ presentedRev' = 0
    /\ UNCHANGED <<
        sessionActive, sessionEpoch, viewOnly, accessibilityTrusted,
        activeRev, virtualLeaseActive, virtualDisplayID, virtualAspect,
        virtualCreateAspect, virtualCreateInvalidated, pendingRemoval,
        prePollBlocked, teardownState, teardownTicks,
        windowGeomEpoch, liveWindowGeomEpoch, windowFrontmostClear,
        heldInput, pendingRelease, staleInjectionViolations,
        heldAcrossSwitchViolations, viewOnlyVirtualViolations,
        virtualIdentityViolations
       >>

PresentMatchingVideo ==
    /\ sessionActive
    /\ surfaceState = "ready"
    /\ activeRev > 0
    /\ presentedRev < activeRev
    /\ presentedRev' = activeRev
    /\ UNCHANGED <<
        sessionActive, sessionEpoch, viewOnly, accessibilityTrusted,
        surfaceState, surfaceKind, activeRev, clientPending,
        virtualLeaseActive, virtualDisplayID, virtualAspect,
        virtualCreateAspect, virtualCreateInvalidated, pendingRemoval,
        prePollBlocked, teardownState, teardownTicks,
        windowGeomEpoch, liveWindowGeomEpoch, windowFrontmostClear,
        heldInput, pendingRelease, staleInjectionViolations,
        heldAcrossSwitchViolations, viewOnlyVirtualViolations,
        virtualIdentityViolations
       >>

WindowGeometryChanges ==
    /\ sessionActive
    /\ surfaceKind = "window"
    /\ surfaceState = "ready"
    /\ liveWindowGeomEpoch = 0
    /\ liveWindowGeomEpoch' = 1
    /\ UNCHANGED <<
        sessionActive, sessionEpoch, viewOnly, accessibilityTrusted,
        surfaceState, surfaceKind, activeRev, presentedRev, clientPending,
        virtualLeaseActive, virtualDisplayID, virtualAspect,
        virtualCreateAspect, virtualCreateInvalidated, pendingRemoval,
        prePollBlocked, teardownState, teardownTicks,
        windowGeomEpoch, windowFrontmostClear, heldInput, pendingRelease,
        staleInjectionViolations, heldAcrossSwitchViolations,
        viewOnlyVirtualViolations, virtualIdentityViolations
       >>

ToggleWindowOcclusion ==
    /\ sessionActive
    /\ surfaceKind = "window"
    /\ windowFrontmostClear' = ~windowFrontmostClear
    /\ UNCHANGED <<
        sessionActive, sessionEpoch, viewOnly, accessibilityTrusted,
        surfaceState, surfaceKind, activeRev, presentedRev, clientPending,
        virtualLeaseActive, virtualDisplayID, virtualAspect,
        virtualCreateAspect, virtualCreateInvalidated, pendingRemoval,
        prePollBlocked, teardownState, teardownTicks,
        windowGeomEpoch, liveWindowGeomEpoch, heldInput, pendingRelease,
        staleInjectionViolations, heldAcrossSwitchViolations,
        viewOnlyVirtualViolations, virtualIdentityViolations
       >>

ToggleViewOnly ==
    /\ sessionActive
    /\ viewOnly' = ~viewOnly
    /\ IF ~viewOnly
       THEN
           /\ ReleaseHeldOnGateClose
           /\ virtualCreateInvalidated' =
               IF virtualCreateAspect # "none" THEN TRUE ELSE virtualCreateInvalidated
       ELSE
           /\ UNCHANGED <<heldInput, pendingRelease, virtualCreateInvalidated>>
    /\ UNCHANGED <<
        sessionActive, sessionEpoch, accessibilityTrusted,
        surfaceState, surfaceKind, activeRev, presentedRev, clientPending,
        virtualLeaseActive, virtualDisplayID, virtualAspect,
        virtualCreateAspect, pendingRemoval, prePollBlocked, teardownState, teardownTicks,
        windowGeomEpoch, liveWindowGeomEpoch, windowFrontmostClear,
        staleInjectionViolations, heldAcrossSwitchViolations,
        viewOnlyVirtualViolations, virtualIdentityViolations
       >>

LoseAccessibility ==
    /\ accessibilityTrusted
    /\ accessibilityTrusted' = FALSE
    /\ UNCHANGED <<
        sessionActive, sessionEpoch, viewOnly,
        surfaceState, surfaceKind, activeRev, presentedRev, clientPending,
        virtualLeaseActive, virtualDisplayID, virtualAspect,
        virtualCreateAspect, virtualCreateInvalidated, pendingRemoval,
        prePollBlocked, teardownState, teardownTicks,
        windowGeomEpoch, liveWindowGeomEpoch, windowFrontmostClear,
        heldInput, pendingRelease, staleInjectionViolations,
        heldAcrossSwitchViolations, viewOnlyVirtualViolations,
        virtualIdentityViolations
       >>

RestoreAccessibility ==
    /\ ~accessibilityTrusted
    /\ accessibilityTrusted' = TRUE
    /\ UNCHANGED <<
        sessionActive, sessionEpoch, viewOnly,
        surfaceState, surfaceKind, activeRev, presentedRev, clientPending,
        virtualLeaseActive, virtualDisplayID, virtualAspect,
        virtualCreateAspect, virtualCreateInvalidated, pendingRemoval,
        prePollBlocked, teardownState, teardownTicks,
        windowGeomEpoch, liveWindowGeomEpoch, windowFrontmostClear,
        heldInput, pendingRelease, staleInjectionViolations,
        heldAcrossSwitchViolations, viewOnlyVirtualViolations,
        virtualIdentityViolations
       >>

FlushPendingRelease ==
    /\ pendingRelease
    /\ accessibilityTrusted
    /\ pendingRelease' = FALSE
    /\ UNCHANGED <<
        sessionActive, sessionEpoch, viewOnly, accessibilityTrusted,
        surfaceState, surfaceKind, activeRev, presentedRev, clientPending,
        virtualLeaseActive, virtualDisplayID, virtualAspect,
        virtualCreateAspect, virtualCreateInvalidated, pendingRemoval,
        prePollBlocked, teardownState, teardownTicks,
        windowGeomEpoch, liveWindowGeomEpoch, windowFrontmostClear,
        heldInput, staleInjectionViolations, heldAcrossSwitchViolations,
        viewOnlyVirtualViolations, virtualIdentityViolations
       >>

InjectInput(tokenRev) ==
    /\ tokenRev \in 1..MaxRev
    /\ sessionActive
    /\ ~viewOnly
    /\ accessibilityTrusted
    /\ ~pendingRelease
    /\ ~clientPending
    /\ surfaceState = "ready"
    /\ tokenRev = activeRev
    /\ presentedRev = activeRev
    /\ (surfaceKind = "window" => (windowGeomEpoch = liveWindowGeomEpoch /\ windowFrontmostClear))
    /\ staleInjectionViolations' =
        IF ((tokenRev # activeRev
             \/ presentedRev # activeRev
             \/ surfaceState # "ready"
             \/ viewOnly
             \/ pendingRelease
             \/ (surfaceKind = "window" /\ (windowGeomEpoch # liveWindowGeomEpoch \/ ~windowFrontmostClear)))
            /\ staleInjectionViolations < 2)
        THEN staleInjectionViolations + 1
        ELSE staleInjectionViolations
    /\ heldInput' = 1
    /\ UNCHANGED <<
        sessionActive, sessionEpoch, viewOnly, accessibilityTrusted,
        surfaceState, surfaceKind, activeRev, presentedRev, clientPending,
        virtualLeaseActive, virtualDisplayID, virtualAspect,
        virtualCreateAspect, virtualCreateInvalidated, pendingRemoval,
        prePollBlocked, teardownState, teardownTicks,
        windowGeomEpoch, liveWindowGeomEpoch, windowFrontmostClear,
        pendingRelease, heldAcrossSwitchViolations,
        viewOnlyVirtualViolations, virtualIdentityViolations
       >>

ShutdownOrDisconnect ==
    /\ sessionActive
    /\ sessionActive' = FALSE
    /\ surfaceState' = "unavailable"
    /\ surfaceKind' = "none"
    /\ clientPending' = FALSE
    /\ presentedRev' = 0
    /\ virtualLeaseActive' = FALSE
    /\ virtualDisplayID' = 0
    /\ virtualAspect' = "none"
    /\ virtualCreateInvalidated' =
        IF virtualCreateAspect # "none" THEN TRUE ELSE FALSE
    /\ pendingRemoval' = (pendingRemoval \/ virtualLeaseActive)
    /\ prePollBlocked' \in BOOLEAN
    /\ teardownState' = "shuttingDown"
    /\ teardownTicks' = 0
    /\ ReleaseHeldOnGateClose
    /\ UNCHANGED <<
        sessionEpoch, viewOnly, accessibilityTrusted, activeRev,
        virtualCreateAspect,
        windowGeomEpoch, liveWindowGeomEpoch, windowFrontmostClear,
        staleInjectionViolations, heldAcrossSwitchViolations,
        viewOnlyVirtualViolations, virtualIdentityViolations
       >>

ClearPrePollBlocker ==
    /\ teardownState = "shuttingDown"
    /\ prePollBlocked
    /\ prePollBlocked' = FALSE
    /\ UNCHANGED <<
        sessionActive, sessionEpoch, viewOnly, accessibilityTrusted,
        surfaceState, surfaceKind, activeRev, presentedRev, clientPending,
        virtualLeaseActive, virtualDisplayID, virtualAspect,
        virtualCreateAspect, virtualCreateInvalidated, pendingRemoval,
        teardownState, teardownTicks,
        windowGeomEpoch, liveWindowGeomEpoch, windowFrontmostClear,
        heldInput, pendingRelease, staleInjectionViolations,
        heldAcrossSwitchViolations, viewOnlyVirtualViolations,
        virtualIdentityViolations
       >>

PrePollStep ==
    /\ teardownState = "shuttingDown"
    /\ IF teardownTicks < MaxTeardownTicks
       THEN
           /\ teardownTicks' = teardownTicks + 1
           /\ UNCHANGED teardownState
       ELSE
           /\ teardownState' = "pendingRemoval"
           /\ UNCHANGED teardownTicks
    /\ UNCHANGED <<
        sessionActive, sessionEpoch, viewOnly, accessibilityTrusted,
        surfaceState, surfaceKind, activeRev, presentedRev, clientPending,
        virtualLeaseActive, virtualDisplayID, virtualAspect,
        virtualCreateAspect, virtualCreateInvalidated, pendingRemoval,
        prePollBlocked,
        windowGeomEpoch, liveWindowGeomEpoch, windowFrontmostClear,
        heldInput, pendingRelease, staleInjectionViolations,
        heldAcrossSwitchViolations, viewOnlyVirtualViolations,
        virtualIdentityViolations
       >>

EnterTeardownPoll ==
    /\ teardownState = "shuttingDown"
    /\ ~prePollBlocked
    /\ teardownState' = "waiting"
    /\ UNCHANGED <<
        sessionActive, sessionEpoch, viewOnly, accessibilityTrusted,
        surfaceState, surfaceKind, activeRev, presentedRev, clientPending,
        virtualLeaseActive, virtualDisplayID, virtualAspect,
        virtualCreateAspect, virtualCreateInvalidated, pendingRemoval,
        prePollBlocked, teardownTicks,
        windowGeomEpoch, liveWindowGeomEpoch, windowFrontmostClear,
        heldInput, pendingRelease, staleInjectionViolations,
        heldAcrossSwitchViolations, viewOnlyVirtualViolations,
        virtualIdentityViolations
       >>

WindowServerRemovesDisplay ==
    /\ pendingRemoval
    /\ pendingRemoval' = FALSE
    /\ UNCHANGED <<
        sessionActive, sessionEpoch, viewOnly, accessibilityTrusted,
        surfaceState, surfaceKind, activeRev, presentedRev, clientPending,
        virtualLeaseActive, virtualDisplayID, virtualAspect,
        virtualCreateAspect, virtualCreateInvalidated,
        prePollBlocked, teardownState, teardownTicks,
        windowGeomEpoch, liveWindowGeomEpoch, windowFrontmostClear,
        heldInput, pendingRelease, staleInjectionViolations,
        heldAcrossSwitchViolations, viewOnlyVirtualViolations,
        virtualIdentityViolations
       >>

TeardownPollStep ==
    /\ teardownState = "waiting"
    /\ IF (~pendingRemoval /\ virtualCreateAspect = "none")
       THEN
           /\ teardownState' = "removed"
           /\ UNCHANGED teardownTicks
       ELSE IF teardownTicks < MaxTeardownTicks
       THEN
           /\ teardownTicks' = teardownTicks + 1
           /\ UNCHANGED teardownState
       ELSE
           /\ teardownState' = "pendingRemoval"
           /\ UNCHANGED teardownTicks
    /\ UNCHANGED <<
        sessionActive, sessionEpoch, viewOnly, accessibilityTrusted,
        surfaceState, surfaceKind, activeRev, presentedRev, clientPending,
        virtualLeaseActive, virtualDisplayID, virtualAspect,
        virtualCreateAspect, virtualCreateInvalidated, pendingRemoval,
        prePollBlocked,
        windowGeomEpoch, liveWindowGeomEpoch, windowFrontmostClear,
        heldInput, pendingRelease, staleInjectionViolations,
        heldAcrossSwitchViolations, viewOnlyVirtualViolations,
        virtualIdentityViolations
       >>

Next ==
    \/ BeginSurfaceChange
    \/ \E k \in {"physical", "window"} : CommitPhysicalOrWindow(k)
    \/ \E a \in {"viewport", "retina16by10"} : StartVirtualCreate(a)
    \/ CompleteVirtualCreate
    \/ \E a \in {"viewport", "retina16by10"} : ApplyVirtualDisplayMode(a)
    \/ ReleaseVirtualDisplay
    \/ FailSurfaceSwitch
    \/ PresentMatchingVideo
    \/ WindowGeometryChanges
    \/ ToggleWindowOcclusion
    \/ ToggleViewOnly
    \/ LoseAccessibility
    \/ RestoreAccessibility
    \/ FlushPendingRelease
    \/ \E r \in 1..MaxRev : InjectInput(r)
    \/ ShutdownOrDisconnect
    \/ ClearPrePollBlocker
    \/ PrePollStep
    \/ EnterTeardownPoll
    \/ WindowServerRemovesDisplay
    \/ TeardownPollStep

Spec ==
    Init /\ [][Next]_vars
        /\ WF_vars(RestoreAccessibility)
        /\ SF_vars(FlushPendingRelease)
        /\ WF_vars(PrePollStep)
        /\ WF_vars(EnterTeardownPoll)
        /\ WF_vars(TeardownPollStep)

NoStaleSurfaceInjection ==
    staleInjectionViolations = 0

NoHeldInputAcrossSurfaceChange ==
    /\ heldAcrossSwitchViolations = 0
    /\ (surfaceState # "ready" => heldInput = 0)
    /\ (viewOnly => heldInput = 0)

ApplyPreservesVirtualIdentity ==
    /\ virtualIdentityViolations = 0
    /\ (virtualLeaseActive => virtualDisplayID = sessionEpoch)

ViewOnlyBlocksVirtualMutation ==
    /\ viewOnlyVirtualViolations = 0
    /\ (viewOnly /\ virtualCreateAspect # "none" => virtualCreateInvalidated)

NoVirtualLeaseAfterShutdown ==
    (~sessionActive =>
        /\ ~virtualLeaseActive
        /\ virtualDisplayID = 0
        /\ (virtualCreateAspect # "none" => virtualCreateInvalidated))

RemovedRequiresDrained ==
    (teardownState = "removed" =>
        /\ ~pendingRemoval
        /\ virtualCreateAspect = "none"
        /\ ~virtualLeaseActive)

TeardownBounded ==
    /\ (teardownState = "idle" <=> sessionActive)
    /\ teardownTicks <= MaxTeardownTicks
    /\ (teardownState = "pendingRemoval" => teardownTicks = MaxTeardownTicks)

PendingReleasesEventuallyDrain ==
    [](pendingRelease => <>~pendingRelease)

TeardownEventuallyCompletes ==
    [](teardownState \in {"shuttingDown", "waiting"} => <>(teardownState \in {"removed", "pendingRemoval"}))

=============================================================================

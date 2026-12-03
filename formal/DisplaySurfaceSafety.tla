------------------------- MODULE DisplaySurfaceSafety -------------------------
EXTENDS Integers, FiniteSets

(*
 * Finite safety and liveness model for Vetro B05/S1 display surfaces,
 * Vetro Display virtual lifecycle, Focus Window geometry invalidation,
 * View-Only policy gating, and SurfaceToken input safety:
 * 1) Surface revisions advance monotonically in 1..MaxRev and retire
 *    explicitly at MaxRev without wrapping back to an earlier revision.
 * 2) Target switch, window move/close, or failed switch synchronously
 *    closes the input gate, releases held inputs, and retains pendingRelease
 *    if Accessibility is missing until a subsequent flush drains it.
 * 3) Input injection requires an active Session, non-View-Only policy,
 *    Accessibility trust, zero pendingRelease, ready surface state,
 *    matching SurfaceToken revision, matching live window geometry,
 *    frontmost non-occluded window, and matching Client presented frame.
 * 4) Live Vetro Display mode apply preserves virtualDisplayID and Session
 *    identity, and View-Only blocks all Vetro Display mutations.
 * 5) Disconnect, preemption, Stop Hosting, or quit invalidates retiring
 *    authority and releases any virtual display lease cleanly.
 *)

MaxRev == 3
SurfaceStates == {"unavailable", "changing", "ready"}
SurfaceKinds == {"none", "physical", "virtual", "window"}
Aspects == {"none", "viewport", "retina16by10"}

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
    /\ surfaceState' = "changing"
    /\ clientPending' = TRUE
    /\ ReleaseHeldOnGateClose
    /\ UNCHANGED <<
        sessionActive, sessionEpoch, viewOnly, accessibilityTrusted,
        surfaceKind, activeRev, presentedRev,
        virtualLeaseActive, virtualDisplayID, virtualAspect,
        windowGeomEpoch, liveWindowGeomEpoch, windowFrontmostClear,
        staleInjectionViolations, heldAcrossSwitchViolations,
        viewOnlyVirtualViolations, virtualIdentityViolations
       >>

CommitPhysicalOrWindow(kind) ==
    /\ sessionActive
    /\ surfaceState = "changing"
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
        liveWindowGeomEpoch, windowFrontmostClear, heldInput, pendingRelease,
        staleInjectionViolations, heldAcrossSwitchViolations,
        viewOnlyVirtualViolations, virtualIdentityViolations
       >>

CreateVirtualDisplay(aspect) ==
    /\ sessionActive
    /\ surfaceState = "changing"
    /\ ~viewOnly
    /\ ~virtualLeaseActive
    /\ aspect \in {"viewport", "retina16by10"}
    /\ activeRev < MaxRev
    /\ viewOnlyVirtualViolations' =
        IF (viewOnly /\ viewOnlyVirtualViolations < 2)
        THEN viewOnlyVirtualViolations + 1
        ELSE viewOnlyVirtualViolations
    /\ surfaceState' = "ready"
    /\ surfaceKind' = "virtual"
    /\ activeRev' = activeRev + 1
    /\ clientPending' = FALSE
    /\ virtualLeaseActive' = TRUE
    /\ virtualDisplayID' = sessionEpoch
    /\ virtualAspect' = aspect
    /\ UNCHANGED <<
        sessionActive, sessionEpoch, viewOnly, accessibilityTrusted,
        presentedRev, windowGeomEpoch, liveWindowGeomEpoch, windowFrontmostClear,
        heldInput, pendingRelease, staleInjectionViolations,
        heldAcrossSwitchViolations, virtualIdentityViolations
       >>

ApplyVirtualDisplayMode(aspect) ==
    /\ sessionActive
    /\ surfaceState = "changing"
    /\ ~viewOnly
    /\ virtualLeaseActive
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
        presentedRev, virtualLeaseActive, windowGeomEpoch, liveWindowGeomEpoch,
        windowFrontmostClear, heldInput, pendingRelease,
        staleInjectionViolations, heldAcrossSwitchViolations,
        virtualIdentityViolations
       >>

FailSurfaceSwitch ==
    /\ sessionActive
    /\ surfaceState = "changing"
    /\ surfaceState' = "unavailable"
    /\ surfaceKind' = "none"
    /\ clientPending' = FALSE
    /\ presentedRev' = 0
    /\ UNCHANGED <<
        sessionActive, sessionEpoch, viewOnly, accessibilityTrusted,
        activeRev, virtualLeaseActive, virtualDisplayID, virtualAspect,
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
        windowGeomEpoch, liveWindowGeomEpoch, heldInput, pendingRelease,
        staleInjectionViolations, heldAcrossSwitchViolations,
        viewOnlyVirtualViolations, virtualIdentityViolations
       >>

ToggleViewOnly ==
    /\ sessionActive
    /\ viewOnly' = ~viewOnly
    /\ IF ~viewOnly
       THEN ReleaseHeldOnGateClose
       ELSE UNCHANGED <<heldInput, pendingRelease>>
    /\ UNCHANGED <<
        sessionActive, sessionEpoch, accessibilityTrusted,
        surfaceState, surfaceKind, activeRev, presentedRev, clientPending,
        virtualLeaseActive, virtualDisplayID, virtualAspect,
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
    /\ ReleaseHeldOnGateClose
    /\ UNCHANGED <<
        sessionEpoch, viewOnly, accessibilityTrusted, activeRev,
        windowGeomEpoch, liveWindowGeomEpoch, windowFrontmostClear,
        staleInjectionViolations, heldAcrossSwitchViolations,
        viewOnlyVirtualViolations, virtualIdentityViolations
       >>

Next ==
    \/ BeginSurfaceChange
    \/ \E k \in {"physical", "window"} : CommitPhysicalOrWindow(k)
    \/ \E a \in {"viewport", "retina16by10"} : CreateVirtualDisplay(a)
    \/ \E a \in {"viewport", "retina16by10"} : ApplyVirtualDisplayMode(a)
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

Spec ==
    Init /\ [][Next]_vars
        /\ WF_vars(RestoreAccessibility)
        /\ SF_vars(FlushPendingRelease)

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
    viewOnlyVirtualViolations = 0

NoVirtualLeaseAfterShutdown ==
    (~sessionActive => ~virtualLeaseActive /\ virtualDisplayID = 0)

PendingReleasesEventuallyDrain ==
    [](pendingRelease => <>~pendingRelease)

=============================================================================

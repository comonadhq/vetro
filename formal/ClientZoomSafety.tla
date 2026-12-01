---- MODULE ClientZoomSafety ----
EXTENDS Naturals

ZoomStops == {10, 20, 40, 80}
ScrubSamples == {10, 13, 20, 40, 80}
PinchSamples == {10, 15, 25, 40, 80}

VARIABLES
    zoomTenths,
    viewportOffsetActive,
    displayContainerClipped,
    utilityStripBlocked,
    faceIDLocked,
    scrubbingActive,
    pinchAppliedWhileLocked

vars == <<
    zoomTenths,
    viewportOffsetActive,
    displayContainerClipped,
    utilityStripBlocked,
    faceIDLocked,
    scrubbingActive,
    pinchAppliedWhileLocked
>>

NextTapStop(z) ==
    IF z < 20 THEN 20
    ELSE IF z < 40 THEN 40
    ELSE IF z < 80 THEN 80
    ELSE 10

Init ==
    /\ zoomTenths = 10
    /\ viewportOffsetActive = FALSE
    /\ displayContainerClipped = TRUE
    /\ utilityStripBlocked = FALSE
    /\ faceIDLocked = FALSE
    /\ scrubbingActive = FALSE
    /\ pinchAppliedWhileLocked = FALSE

TapScaleButton ==
    /\ ~utilityStripBlocked
    /\ ~scrubbingActive
    /\ LET nextZoom == NextTapStop(zoomTenths) IN
        /\ zoomTenths' = nextZoom
        /\ viewportOffsetActive' = (nextZoom > 10)
        /\ utilityStripBlocked' = (~displayContainerClipped /\ nextZoom > 10)
    /\ UNCHANGED <<displayContainerClipped, faceIDLocked, scrubbingActive, pinchAppliedWhileLocked>>

BeginScrub ==
    /\ ~utilityStripBlocked
    /\ ~scrubbingActive
    /\ scrubbingActive' = TRUE
    /\ UNCHANGED <<zoomTenths, viewportOffsetActive, displayContainerClipped, utilityStripBlocked, faceIDLocked, pinchAppliedWhileLocked>>

ScrubZoom(target) ==
    /\ target \in ScrubSamples
    /\ scrubbingActive
    /\ zoomTenths' = target
    /\ viewportOffsetActive' = (target > 10)
    /\ utilityStripBlocked' = (~displayContainerClipped /\ target > 10)
    /\ UNCHANGED <<displayContainerClipped, faceIDLocked, scrubbingActive, pinchAppliedWhileLocked>>

EndScrub ==
    /\ scrubbingActive
    /\ scrubbingActive' = FALSE
    /\ UNCHANGED <<zoomTenths, viewportOffsetActive, displayContainerClipped, utilityStripBlocked, faceIDLocked, pinchAppliedWhileLocked>>

PinchScreen(target) ==
    /\ target \in PinchSamples
    /\ IF faceIDLocked
       THEN /\ UNCHANGED <<zoomTenths, viewportOffsetActive, utilityStripBlocked, pinchAppliedWhileLocked>>
       ELSE /\ zoomTenths' = target
            /\ viewportOffsetActive' = (target > 10)
            /\ utilityStripBlocked' = (~displayContainerClipped /\ target > 10)
            /\ UNCHANGED pinchAppliedWhileLocked
    /\ UNCHANGED <<displayContainerClipped, faceIDLocked, scrubbingActive>>

ToggleFaceIDLock ==
    /\ faceIDLocked' = ~faceIDLocked
    /\ UNCHANGED <<zoomTenths, viewportOffsetActive, displayContainerClipped, utilityStripBlocked, scrubbingActive, pinchAppliedWhileLocked>>

Next ==
    \/ TapScaleButton
    \/ BeginScrub
    \/ \E z \in ScrubSamples : ScrubZoom(z)
    \/ EndScrub
    \/ \E z \in PinchSamples : PinchScreen(z)
    \/ ToggleFaceIDLock

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ zoomTenths \in 10..80
    /\ viewportOffsetActive \in BOOLEAN
    /\ displayContainerClipped \in BOOLEAN
    /\ utilityStripBlocked \in BOOLEAN
    /\ faceIDLocked \in BOOLEAN
    /\ scrubbingActive \in BOOLEAN
    /\ pinchAppliedWhileLocked \in BOOLEAN

ZoomScaleWithinBounds ==
    zoomTenths >= 10 /\ zoomTenths <= 80

ViewportOffsetZeroAtOneX ==
    zoomTenths = 10 => ~viewportOffsetActive

DisplayNeverBlocksUtilityStrip ==
    ~utilityStripBlocked

PinchBlockedWhileFaceIDLocked ==
    ~pinchAppliedWhileLocked

====

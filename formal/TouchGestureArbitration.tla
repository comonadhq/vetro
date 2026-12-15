---- MODULE TouchGestureArbitration ----
EXTENDS Naturals

CONSTANTS MaxContacts

VARIABLES
    surface,
    physicalContacts,
    trackedContacts,
    mode,
    dragAge,
    pinchActive,
    pinchHijackedBlocked,
    hostScrollOpen,
    hostDragHeld,
    swipeCount,
    lastShortcutHasIntrinsicFn,
    lastShortcutKind

vars == <<
    surface,
    physicalContacts,
    trackedContacts,
    mode,
    dragAge,
    pinchActive,
    pinchHijackedBlocked,
    hostScrollOpen,
    hostDragHeld,
    swipeCount,
    lastShortcutHasIntrinsicFn,
    lastShortcutKind
>>

Surfaces == {"trackpad", "directPicture"}
Modes == {
    "idle",
    "singleCandidate",
    "singleMove",
    "dragging",
    "twoCandidate",
    "twoScroll",
    "swipePending",
    "swipeCommitted",
    "suppressed"
}
DragAges == {"none", "early", "long"}
ShortcutKinds == {"none", "arrowOrFunction", "plain"}

TypeOK ==
    /\ surface \in Surfaces
    /\ physicalContacts \in 0..MaxContacts
    /\ trackedContacts \in 0..MaxContacts
    /\ mode \in Modes
    /\ dragAge \in DragAges
    /\ pinchActive \in BOOLEAN
    /\ pinchHijackedBlocked \in BOOLEAN
    /\ hostScrollOpen \in BOOLEAN
    /\ hostDragHeld \in BOOLEAN
    /\ swipeCount \in 0..2
    /\ lastShortcutHasIntrinsicFn \in BOOLEAN
    /\ lastShortcutKind \in ShortcutKinds

Init ==
    /\ surface \in Surfaces
    /\ physicalContacts = 0
    /\ trackedContacts = 0
    /\ mode = "idle"
    /\ dragAge = "none"
    /\ pinchActive = FALSE
    /\ pinchHijackedBlocked = FALSE
    /\ hostScrollOpen = FALSE
    /\ hostDragHeld = FALSE
    /\ swipeCount = 0
    /\ lastShortcutHasIntrinsicFn = TRUE
    /\ lastShortcutKind = "none"

PinchBlocked ==
    \/ physicalContacts >= 3
    \/ trackedContacts >= 3
    \/ mode \in {"dragging", "swipePending", "swipeCommitted"}

AddFirstFinger ==
    /\ physicalContacts = 0
    /\ ~pinchActive
    /\ physicalContacts' = 1
    /\ trackedContacts' = 1
    /\ mode' = "singleCandidate"
    /\ dragAge' = "none"
    /\ swipeCount' = 0
    /\ UNCHANGED <<surface, pinchActive, pinchHijackedBlocked, hostScrollOpen, hostDragHeld, lastShortcutHasIntrinsicFn, lastShortcutKind>>

MoveSingleFinger ==
    /\ physicalContacts = 1
    /\ trackedContacts = 1
    /\ ~pinchActive
    /\ mode = "singleCandidate"
    /\ IF surface = "trackpad"
       THEN /\ mode' = "singleMove"
            /\ dragAge' = "none"
            /\ hostDragHeld' = hostDragHeld
       ELSE /\ mode' = "dragging"
            /\ dragAge' = "early"
            /\ hostDragHeld' = TRUE
    /\ UNCHANGED <<surface, physicalContacts, trackedContacts, pinchActive, pinchHijackedBlocked, hostScrollOpen, swipeCount, lastShortcutHasIntrinsicFn, lastShortcutKind>>

AgeDragToLong ==
    /\ mode = "dragging"
    /\ dragAge = "early"
    /\ dragAge' = "long"
    /\ UNCHANGED <<surface, physicalContacts, trackedContacts, mode, pinchActive, pinchHijackedBlocked, hostScrollOpen, hostDragHeld, swipeCount, lastShortcutHasIntrinsicFn, lastShortcutKind>>

AddSecondFinger ==
    /\ physicalContacts = 1
    /\ trackedContacts = 1
    /\ ~pinchActive
    /\ mode \in {"singleCandidate", "singleMove"}
    /\ physicalContacts' = 2
    /\ trackedContacts' = 2
    /\ mode' = "twoCandidate"
    /\ dragAge' = "none"
    /\ UNCHANGED <<surface, pinchActive, pinchHijackedBlocked, hostScrollOpen, hostDragHeld, swipeCount, lastShortcutHasIntrinsicFn, lastShortcutKind>>

BeginTrackpadHoldDrag ==
    /\ surface = "trackpad"
    /\ physicalContacts = 2
    /\ trackedContacts = 2
    /\ ~pinchActive
    /\ mode = "twoCandidate"
    /\ mode' = "dragging"
    /\ dragAge' = "early"
    /\ hostDragHeld' = TRUE
    /\ UNCHANGED <<surface, physicalContacts, trackedContacts, pinchActive, pinchHijackedBlocked, hostScrollOpen, swipeCount, lastShortcutHasIntrinsicFn, lastShortcutKind>>

BeginTwoFingerScroll ==
    /\ physicalContacts = 2
    /\ trackedContacts = 2
    /\ ~pinchActive
    /\ mode = "twoCandidate"
    /\ mode' = "twoScroll"
    /\ hostScrollOpen' = TRUE
    /\ UNCHANGED <<surface, physicalContacts, trackedContacts, dragAge, pinchActive, pinchHijackedBlocked, hostDragHeld, swipeCount, lastShortcutHasIntrinsicFn, lastShortcutKind>>

BeginPinch ==
    /\ physicalContacts = 2
    /\ trackedContacts = 2
    /\ ~pinchActive
    /\ ~PinchBlocked
    /\ mode \in {"twoCandidate", "twoScroll"}
    /\ pinchActive' = TRUE
    /\ pinchHijackedBlocked' = (pinchHijackedBlocked \/ PinchBlocked)
    /\ hostScrollOpen' = FALSE
    /\ mode' = "idle"
    /\ trackedContacts' = 0
    /\ dragAge' = "none"
    /\ UNCHANGED <<surface, physicalContacts, hostDragHeld, swipeCount, lastShortcutHasIntrinsicFn, lastShortcutKind>>

EndPinch ==
    /\ pinchActive
    /\ pinchActive' = FALSE
    /\ mode' = "suppressed"
    /\ UNCHANGED <<surface, physicalContacts, trackedContacts, dragAge, pinchHijackedBlocked, hostScrollOpen, hostDragHeld, swipeCount, lastShortcutHasIntrinsicFn, lastShortcutKind>>

PromoteToSwipeFromPinch ==
    /\ pinchActive
    /\ physicalContacts = 2
    /\ \E nextC \in 3..MaxContacts:
        /\ physicalContacts' = nextC
        /\ trackedContacts' = nextC
        /\ pinchActive' = FALSE
        /\ mode' = "swipePending"
        /\ dragAge' = "none"
        /\ swipeCount' = 0
    /\ UNCHANGED <<surface, pinchHijackedBlocked, hostScrollOpen, hostDragHeld, lastShortcutHasIntrinsicFn, lastShortcutKind>>

PromoteToSwipeFromScroll ==
    /\ physicalContacts = 2
    /\ trackedContacts = 2
    /\ ~pinchActive
    /\ mode = "twoScroll"
    /\ physicalContacts' = 3
    /\ trackedContacts' = 3
    /\ mode' = "swipePending"
    /\ hostScrollOpen' = FALSE
    /\ UNCHANGED <<surface, dragAge, pinchActive, pinchHijackedBlocked, hostDragHeld, swipeCount, lastShortcutHasIntrinsicFn, lastShortcutKind>>

PromoteToSwipeFromEarlyDrag ==
    /\ (surface = "directPicture" /\ physicalContacts = 1 /\ trackedContacts = 1)
       \/ (surface = "trackpad" /\ physicalContacts = 2 /\ trackedContacts = 2)
    /\ ~pinchActive
    /\ mode = "dragging"
    /\ dragAge = "early"
    /\ physicalContacts' = 3
    /\ trackedContacts' = 3
    /\ mode' = "swipePending"
    /\ dragAge' = "none"
    /\ hostDragHeld' = FALSE
    /\ UNCHANGED <<surface, pinchActive, pinchHijackedBlocked, hostScrollOpen, swipeCount, lastShortcutHasIntrinsicFn, lastShortcutKind>>

IgnoreExtraTouchesDuringLongDrag ==
    /\ (surface = "directPicture" /\ physicalContacts = 1 /\ trackedContacts = 1)
       \/ (surface = "trackpad" /\ physicalContacts = 2 /\ trackedContacts = 2)
    /\ ~pinchActive
    /\ mode = "dragging"
    /\ dragAge = "long"
    /\ physicalContacts' = 3
    /\ UNCHANGED <<surface, trackedContacts, mode, dragAge, pinchActive, pinchHijackedBlocked, hostScrollOpen, hostDragHeld, swipeCount, lastShortcutHasIntrinsicFn, lastShortcutKind>>

LandThreeOrFourFingers ==
    /\ ~pinchActive
    /\ mode \in {"idle", "singleCandidate", "singleMove", "twoCandidate", "swipePending"}
    /\ \E nextC \in 3..MaxContacts:
        /\ nextC > physicalContacts
        /\ physicalContacts' = nextC
        /\ trackedContacts' = nextC
        /\ mode' = "swipePending"
    /\ dragAge' = "none"
    /\ swipeCount' = IF mode = "idle" THEN 0 ELSE swipeCount
    /\ UNCHANGED <<surface, pinchActive, pinchHijackedBlocked, hostScrollOpen, hostDragHeld, lastShortcutHasIntrinsicFn, lastShortcutKind>>

CommitSwipeAndInjectShortcut ==
    /\ mode = "swipePending"
    /\ trackedContacts \in 3..4
    /\ physicalContacts = trackedContacts
    /\ ~pinchActive
    /\ mode' = "swipeCommitted"
    /\ swipeCount' = swipeCount + 1
    /\ lastShortcutKind' = "arrowOrFunction"
    /\ lastShortcutHasIntrinsicFn' = TRUE
    /\ UNCHANGED <<surface, physicalContacts, trackedContacts, dragAge, pinchActive, pinchHijackedBlocked, hostScrollOpen, hostDragHeld>>

LiftAllFingers ==
    /\ physicalContacts > 0
    /\ physicalContacts' = 0
    /\ trackedContacts' = 0
    /\ mode' = "idle"
    /\ dragAge' = "none"
    /\ pinchActive' = FALSE
    /\ hostScrollOpen' = FALSE
    /\ hostDragHeld' = FALSE
    /\ swipeCount' = 0
    /\ UNCHANGED <<surface, pinchHijackedBlocked, lastShortcutHasIntrinsicFn, lastShortcutKind>>

Next ==
    \/ AddFirstFinger
    \/ MoveSingleFinger
    \/ AgeDragToLong
    \/ AddSecondFinger
    \/ BeginTrackpadHoldDrag
    \/ BeginTwoFingerScroll
    \/ BeginPinch
    \/ EndPinch
    \/ PromoteToSwipeFromPinch
    \/ PromoteToSwipeFromScroll
    \/ PromoteToSwipeFromEarlyDrag
    \/ IgnoreExtraTouchesDuringLongDrag
    \/ LandThreeOrFourFingers
    \/ CommitSwipeAndInjectShortcut
    \/ LiftAllFingers

Spec == Init /\ [][Next]_vars

NoScrollLeakDuringSwipeOrPinch ==
    (mode \in {"swipePending", "swipeCommitted"} \/ pinchActive) => ~hostScrollOpen

NoStuckDragOutsideDragging ==
    hostDragHeld => mode = "dragging"

NoPinchDuringSwipeOrDrag ==
    /\ ~pinchHijackedBlocked
    /\ pinchActive => (physicalContacts < 3 /\ mode \notin {"dragging", "swipePending", "swipeCommitted"})

ThirdContactDuringPinchPromotesToSwipe ==
    (physicalContacts >= 3 /\ ~hostDragHeld /\ mode # "swipeCommitted") =>
        (~pinchActive /\ trackedContacts = physicalContacts /\ mode = "swipePending")

SwipeEmitsAtMostOncePerSequence ==
    swipeCount <= 1

ShortcutPreservesIntrinsicFn ==
    lastShortcutKind = "arrowOrFunction" => lastShortcutHasIntrinsicFn

====

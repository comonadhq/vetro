---- MODULE TouchGestureArbitration ----
EXTENDS Naturals

CONSTANTS MaxContacts

VARIABLES
    surface,
    contacts,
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
    contacts,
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
    /\ contacts \in 0..MaxContacts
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
    /\ contacts = 0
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
    \/ contacts >= 3
    \/ mode \in {"dragging", "swipePending", "swipeCommitted"}

AddFirstFinger ==
    /\ contacts = 0
    /\ ~pinchActive
    /\ contacts' = 1
    /\ mode' = "singleCandidate"
    /\ dragAge' = "none"
    /\ swipeCount' = 0
    /\ UNCHANGED <<surface, pinchActive, pinchHijackedBlocked, hostScrollOpen, hostDragHeld, lastShortcutHasIntrinsicFn, lastShortcutKind>>

MoveSingleFinger ==
    /\ contacts = 1
    /\ ~pinchActive
    /\ mode = "singleCandidate"
    /\ IF surface = "trackpad"
       THEN /\ mode' = "singleMove"
            /\ dragAge' = "none"
            /\ hostDragHeld' = hostDragHeld
       ELSE /\ mode' = "dragging"
            /\ dragAge' = "early"
            /\ hostDragHeld' = TRUE
    /\ UNCHANGED <<surface, contacts, pinchActive, pinchHijackedBlocked, hostScrollOpen, swipeCount, lastShortcutHasIntrinsicFn, lastShortcutKind>>

AgeDragToLong ==
    /\ mode = "dragging"
    /\ dragAge = "early"
    /\ dragAge' = "long"
    /\ UNCHANGED <<surface, contacts, mode, pinchActive, pinchHijackedBlocked, hostScrollOpen, hostDragHeld, swipeCount, lastShortcutHasIntrinsicFn, lastShortcutKind>>

AddSecondFinger ==
    /\ contacts = 1
    /\ ~pinchActive
    /\ mode \in {"singleCandidate", "singleMove"}
    /\ contacts' = 2
    /\ mode' = "twoCandidate"
    /\ dragAge' = "none"
    /\ UNCHANGED <<surface, pinchActive, pinchHijackedBlocked, hostScrollOpen, hostDragHeld, swipeCount, lastShortcutHasIntrinsicFn, lastShortcutKind>>

BeginTrackpadHoldDrag ==
    /\ surface = "trackpad"
    /\ contacts = 2
    /\ ~pinchActive
    /\ mode = "twoCandidate"
    /\ mode' = "dragging"
    /\ dragAge' = "early"
    /\ hostDragHeld' = TRUE
    /\ UNCHANGED <<surface, contacts, pinchActive, pinchHijackedBlocked, hostScrollOpen, swipeCount, lastShortcutHasIntrinsicFn, lastShortcutKind>>

BeginTwoFingerScroll ==
    /\ contacts = 2
    /\ ~pinchActive
    /\ mode = "twoCandidate"
    /\ mode' = "twoScroll"
    /\ hostScrollOpen' = TRUE
    /\ UNCHANGED <<surface, contacts, dragAge, pinchActive, pinchHijackedBlocked, hostDragHeld, swipeCount, lastShortcutHasIntrinsicFn, lastShortcutKind>>

BeginPinch ==
    /\ contacts = 2
    /\ ~pinchActive
    /\ ~PinchBlocked
    /\ mode \in {"twoCandidate", "twoScroll"}
    /\ pinchActive' = TRUE
    /\ pinchHijackedBlocked' = (pinchHijackedBlocked \/ PinchBlocked)
    /\ hostScrollOpen' = FALSE
    /\ mode' = "idle"
    /\ dragAge' = "none"
    /\ UNCHANGED <<surface, contacts, hostDragHeld, swipeCount, lastShortcutHasIntrinsicFn, lastShortcutKind>>

EndPinch ==
    /\ pinchActive
    /\ pinchActive' = FALSE
    /\ mode' = "suppressed"
    /\ UNCHANGED <<surface, contacts, dragAge, pinchHijackedBlocked, hostScrollOpen, hostDragHeld, swipeCount, lastShortcutHasIntrinsicFn, lastShortcutKind>>

PromoteToSwipeFromPinch ==
    /\ pinchActive
    /\ contacts = 2
    /\ \E nextC \in 3..MaxContacts:
        /\ contacts' = nextC
        /\ pinchActive' = FALSE
        /\ mode' = "swipePending"
        /\ dragAge' = "none"
        /\ swipeCount' = 0
    /\ UNCHANGED <<surface, pinchHijackedBlocked, hostScrollOpen, hostDragHeld, lastShortcutHasIntrinsicFn, lastShortcutKind>>

PromoteToSwipeFromScroll ==
    /\ contacts = 2
    /\ ~pinchActive
    /\ mode = "twoScroll"
    /\ contacts' = 3
    /\ mode' = "swipePending"
    /\ hostScrollOpen' = FALSE
    /\ UNCHANGED <<surface, dragAge, pinchActive, pinchHijackedBlocked, hostDragHeld, swipeCount, lastShortcutHasIntrinsicFn, lastShortcutKind>>

PromoteToSwipeFromEarlyDrag ==
    /\ (surface = "directPicture" /\ contacts = 1) \/ (surface = "trackpad" /\ contacts = 2)
    /\ ~pinchActive
    /\ mode = "dragging"
    /\ dragAge = "early"
    /\ contacts' = 3
    /\ mode' = "swipePending"
    /\ dragAge' = "none"
    /\ hostDragHeld' = FALSE
    /\ UNCHANGED <<surface, pinchActive, pinchHijackedBlocked, hostScrollOpen, swipeCount, lastShortcutHasIntrinsicFn, lastShortcutKind>>

IgnoreExtraTouchesDuringLongDrag ==
    /\ (surface = "directPicture" /\ contacts = 1) \/ (surface = "trackpad" /\ contacts = 2)
    /\ ~pinchActive
    /\ mode = "dragging"
    /\ dragAge = "long"
    /\ contacts' = 3
    /\ UNCHANGED <<surface, mode, dragAge, pinchActive, pinchHijackedBlocked, hostScrollOpen, hostDragHeld, swipeCount, lastShortcutHasIntrinsicFn, lastShortcutKind>>

LandThreeOrFourFingers ==
    /\ ~pinchActive
    /\ mode \in {"idle", "singleCandidate", "singleMove", "twoCandidate", "swipePending"}
    /\ \E nextC \in 3..MaxContacts:
        /\ nextC > contacts
        /\ contacts' = nextC
        /\ mode' = "swipePending"
    /\ dragAge' = "none"
    /\ swipeCount' = IF mode = "idle" THEN 0 ELSE swipeCount
    /\ UNCHANGED <<surface, pinchActive, pinchHijackedBlocked, hostScrollOpen, hostDragHeld, lastShortcutHasIntrinsicFn, lastShortcutKind>>

CommitSwipeAndInjectShortcut ==
    /\ mode = "swipePending"
    /\ contacts \in 3..4
    /\ ~pinchActive
    /\ mode' = "swipeCommitted"
    /\ swipeCount' = swipeCount + 1
    /\ lastShortcutKind' = "arrowOrFunction"
    /\ lastShortcutHasIntrinsicFn' = TRUE
    /\ UNCHANGED <<surface, contacts, dragAge, pinchActive, pinchHijackedBlocked, hostScrollOpen, hostDragHeld>>

LiftAllFingers ==
    /\ contacts > 0
    /\ contacts' = 0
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
    /\ pinchActive => (contacts < 3 /\ mode \notin {"dragging", "swipePending", "swipeCommitted"})

ThirdContactDuringPinchPromotesToSwipe ==
    (contacts >= 3 /\ ~hostDragHeld /\ mode # "swipeCommitted") => (~pinchActive /\ mode = "swipePending")

SwipeEmitsAtMostOncePerSequence ==
    swipeCount <= 1

ShortcutPreservesIntrinsicFn ==
    lastShortcutKind = "arrowOrFunction" => lastShortcutHasIntrinsicFn

====

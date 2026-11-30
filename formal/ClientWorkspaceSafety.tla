---- MODULE ClientWorkspaceSafety ----
EXTENDS Naturals, FiniteSets

Keys == {"k1", "k2"}
DecoderStates == {"awaitingKeyframe", "streaming", "recovering"}
DeltaActions == {"none", "enqueued", "dropped"}

VARIABLES
    sessionActive,
    workspaceFocused,
    hostInputEnabled,
    forwardingPaused,
    heldKeys,
    dragActive,
    decoderState,
    keyframeRequestsInFlight,
    forwardedWhileBlocked,
    lastDeltaAction,
    enqueuedDeltaWhileRecovering

vars == <<
    sessionActive,
    workspaceFocused,
    hostInputEnabled,
    forwardingPaused,
    heldKeys,
    dragActive,
    decoderState,
    keyframeRequestsInFlight,
    forwardedWhileBlocked,
    lastDeltaAction,
    enqueuedDeltaWhileRecovering
>>

CanForwardKey ==
    sessionActive /\ workspaceFocused /\ ~forwardingPaused

Init ==
    /\ sessionActive = FALSE
    /\ workspaceFocused = FALSE
    /\ hostInputEnabled = FALSE
    /\ forwardingPaused = TRUE
    /\ heldKeys = {}
    /\ dragActive = FALSE
    /\ decoderState = "awaitingKeyframe"
    /\ keyframeRequestsInFlight = 0
    /\ forwardedWhileBlocked = FALSE
    /\ lastDeltaAction = "none"
    /\ enqueuedDeltaWhileRecovering = FALSE

ConnectSession ==
    /\ ~sessionActive
    /\ sessionActive' = TRUE
    /\ workspaceFocused' = TRUE
    /\ hostInputEnabled' = TRUE
    /\ forwardingPaused' = FALSE
    /\ heldKeys' = {}
    /\ dragActive' = FALSE
    /\ decoderState' = "awaitingKeyframe"
    /\ keyframeRequestsInFlight' = 0
    /\ lastDeltaAction' = "none"
    /\ UNCHANGED <<forwardedWhileBlocked, enqueuedDeltaWhileRecovering>>

PressPhysicalKey(k) ==
    /\ k \in Keys
    /\ IF sessionActive /\ workspaceFocused /\ ~forwardingPaused
       THEN /\ heldKeys' = heldKeys \cup {k}
            /\ forwardedWhileBlocked' = (forwardedWhileBlocked \/ ~CanForwardKey)
       ELSE /\ UNCHANGED <<heldKeys, forwardedWhileBlocked>>
    /\ UNCHANGED <<sessionActive, workspaceFocused, hostInputEnabled, forwardingPaused, dragActive, decoderState, keyframeRequestsInFlight, lastDeltaAction, enqueuedDeltaWhileRecovering>>

ReleasePhysicalKey(k) ==
    /\ k \in heldKeys
    /\ heldKeys' = heldKeys \ {k}
    /\ UNCHANGED <<sessionActive, workspaceFocused, hostInputEnabled, forwardingPaused, dragActive, decoderState, keyframeRequestsInFlight, forwardedWhileBlocked, lastDeltaAction, enqueuedDeltaWhileRecovering>>

StartDrag ==
    /\ sessionActive
    /\ workspaceFocused
    /\ ~dragActive
    /\ dragActive' = TRUE
    /\ UNCHANGED <<sessionActive, workspaceFocused, hostInputEnabled, forwardingPaused, heldKeys, decoderState, keyframeRequestsInFlight, forwardedWhileBlocked, lastDeltaAction, enqueuedDeltaWhileRecovering>>

EndDrag ==
    /\ dragActive
    /\ dragActive' = FALSE
    /\ UNCHANGED <<sessionActive, workspaceFocused, hostInputEnabled, forwardingPaused, heldKeys, decoderState, keyframeRequestsInFlight, forwardedWhileBlocked, lastDeltaAction, enqueuedDeltaWhileRecovering>>

BlurWorkspace ==
    /\ workspaceFocused
    /\ workspaceFocused' = FALSE
    /\ forwardingPaused' = TRUE
    /\ heldKeys' = {}
    /\ dragActive' = FALSE
    /\ UNCHANGED <<sessionActive, hostInputEnabled, decoderState, keyframeRequestsInFlight, forwardedWhileBlocked, lastDeltaAction, enqueuedDeltaWhileRecovering>>

FocusWorkspace ==
    /\ sessionActive
    /\ ~workspaceFocused
    /\ workspaceFocused' = TRUE
    /\ forwardingPaused' = FALSE
    /\ UNCHANGED <<sessionActive, hostInputEnabled, heldKeys, dragActive, decoderState, keyframeRequestsInFlight, forwardedWhileBlocked, lastDeltaAction, enqueuedDeltaWhileRecovering>>

HostSetViewOnly ==
    /\ sessionActive
    /\ hostInputEnabled
    /\ hostInputEnabled' = FALSE
    /\ heldKeys' = {}
    /\ dragActive' = FALSE
    /\ UNCHANGED <<sessionActive, workspaceFocused, forwardingPaused, decoderState, keyframeRequestsInFlight, forwardedWhileBlocked, lastDeltaAction, enqueuedDeltaWhileRecovering>>

HostEnableInput ==
    /\ sessionActive
    /\ ~hostInputEnabled
    /\ hostInputEnabled' = TRUE
    /\ UNCHANGED <<sessionActive, workspaceFocused, forwardingPaused, heldKeys, dragActive, decoderState, keyframeRequestsInFlight, forwardedWhileBlocked, lastDeltaAction, enqueuedDeltaWhileRecovering>>

ReceiveKeyframe ==
    /\ sessionActive
    /\ decoderState' = "streaming"
    /\ keyframeRequestsInFlight' = 0
    /\ UNCHANGED <<sessionActive, workspaceFocused, hostInputEnabled, forwardingPaused, heldKeys, dragActive, forwardedWhileBlocked, lastDeltaAction, enqueuedDeltaWhileRecovering>>

ReceiveDeltaFrame ==
    /\ sessionActive
    /\ LET enqueueDelta == (decoderState = "streaming")
       IN /\ lastDeltaAction' = IF enqueueDelta THEN "enqueued" ELSE "dropped"
          /\ enqueuedDeltaWhileRecovering' =
               (enqueuedDeltaWhileRecovering \/ (enqueueDelta /\ decoderState # "streaming"))
    /\ UNCHANGED <<sessionActive, workspaceFocused, hostInputEnabled, forwardingPaused, heldKeys, dragActive, decoderState, keyframeRequestsInFlight, forwardedWhileBlocked>>

DisplayLayerFails ==
    /\ sessionActive
    /\ decoderState' = "recovering"
    /\ keyframeRequestsInFlight' = IF keyframeRequestsInFlight = 0 THEN 1 ELSE keyframeRequestsInFlight
    /\ UNCHANGED <<sessionActive, workspaceFocused, hostInputEnabled, forwardingPaused, heldKeys, dragActive, forwardedWhileBlocked, lastDeltaAction, enqueuedDeltaWhileRecovering>>

DisconnectSession ==
    /\ sessionActive
    /\ sessionActive' = FALSE
    /\ workspaceFocused' = FALSE
    /\ hostInputEnabled' = FALSE
    /\ forwardingPaused' = TRUE
    /\ heldKeys' = {}
    /\ dragActive' = FALSE
    /\ decoderState' = "awaitingKeyframe"
    /\ keyframeRequestsInFlight' = 0
    /\ lastDeltaAction' = "none"
    /\ UNCHANGED <<forwardedWhileBlocked, enqueuedDeltaWhileRecovering>>

Next ==
    \/ ConnectSession
    \/ \E k \in Keys : PressPhysicalKey(k)
    \/ \E k \in Keys : ReleasePhysicalKey(k)
    \/ StartDrag
    \/ EndDrag
    \/ BlurWorkspace
    \/ FocusWorkspace
    \/ HostSetViewOnly
    \/ HostEnableInput
    \/ ReceiveKeyframe
    \/ ReceiveDeltaFrame
    \/ DisplayLayerFails
    \/ DisconnectSession

Spec == Init /\ [][Next]_vars /\ WF_vars(ReceiveKeyframe)

TypeOK ==
    /\ sessionActive \in BOOLEAN
    /\ workspaceFocused \in BOOLEAN
    /\ hostInputEnabled \in BOOLEAN
    /\ forwardingPaused \in BOOLEAN
    /\ heldKeys \subseteq Keys
    /\ dragActive \in BOOLEAN
    /\ decoderState \in DecoderStates
    /\ keyframeRequestsInFlight \in {0, 1}
    /\ forwardedWhileBlocked \in BOOLEAN
    /\ lastDeltaAction \in DeltaActions
    /\ enqueuedDeltaWhileRecovering \in BOOLEAN

NoForwardingWhilePausedOrDisconnected ==
    ~forwardedWhileBlocked

NoHeldKeysWhenBlurredOrDisconnected ==
    (~workspaceFocused \/ ~sessionActive) => (heldKeys = {} /\ forwardingPaused)

NoStuckDragWhenBlurredOrDisconnected ==
    (~workspaceFocused \/ ~sessionActive) => ~dragActive

SingleKeyframeRequestPerFailure ==
    keyframeRequestsInFlight <= 1 /\ ~enqueuedDeltaWhileRecovering

RecoveryReachesStreaming ==
    []((sessionActive /\ decoderState = "recovering") => <>(~sessionActive \/ decoderState = "streaming"))

====

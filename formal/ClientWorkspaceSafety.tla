---- MODULE ClientWorkspaceSafety ----
EXTENDS Naturals, FiniteSets

Keys == {"k1", "k2"}
DecoderStates == {"awaitingKeyframe", "streaming", "recovering"}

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
    /\ UNCHANGED <<forwardedWhileBlocked, enqueuedDeltaWhileRecovering>>

PressPhysicalKey(k) ==
    /\ k \in Keys
    /\ IF sessionActive /\ workspaceFocused /\ ~forwardingPaused
       THEN /\ heldKeys' = heldKeys \cup {k}
            /\ forwardedWhileBlocked' = (forwardedWhileBlocked \/ ~CanForwardKey)
       ELSE /\ UNCHANGED <<heldKeys, forwardedWhileBlocked>>
    /\ UNCHANGED <<sessionActive, workspaceFocused, hostInputEnabled, forwardingPaused, dragActive, decoderState, keyframeRequestsInFlight, enqueuedDeltaWhileRecovering>>

ReleasePhysicalKey(k) ==
    /\ k \in heldKeys
    /\ heldKeys' = heldKeys \ {k}
    /\ UNCHANGED <<sessionActive, workspaceFocused, hostInputEnabled, forwardingPaused, dragActive, decoderState, keyframeRequestsInFlight, forwardedWhileBlocked, enqueuedDeltaWhileRecovering>>

StartDrag ==
    /\ sessionActive
    /\ workspaceFocused
    /\ ~dragActive
    /\ dragActive' = TRUE
    /\ UNCHANGED <<sessionActive, workspaceFocused, hostInputEnabled, forwardingPaused, heldKeys, decoderState, keyframeRequestsInFlight, forwardedWhileBlocked, enqueuedDeltaWhileRecovering>>

EndDrag ==
    /\ dragActive
    /\ dragActive' = FALSE
    /\ UNCHANGED <<sessionActive, workspaceFocused, hostInputEnabled, forwardingPaused, heldKeys, decoderState, keyframeRequestsInFlight, forwardedWhileBlocked, enqueuedDeltaWhileRecovering>>

BlurWorkspace ==
    /\ workspaceFocused
    /\ workspaceFocused' = FALSE
    /\ forwardingPaused' = TRUE
    /\ heldKeys' = {}
    /\ dragActive' = FALSE
    /\ UNCHANGED <<sessionActive, hostInputEnabled, decoderState, keyframeRequestsInFlight, forwardedWhileBlocked, enqueuedDeltaWhileRecovering>>

FocusWorkspace ==
    /\ sessionActive
    /\ ~workspaceFocused
    /\ workspaceFocused' = TRUE
    /\ forwardingPaused' = FALSE
    /\ UNCHANGED <<sessionActive, hostInputEnabled, heldKeys, dragActive, decoderState, keyframeRequestsInFlight, forwardedWhileBlocked, enqueuedDeltaWhileRecovering>>

HostSetViewOnly ==
    /\ sessionActive
    /\ hostInputEnabled
    /\ hostInputEnabled' = FALSE
    /\ heldKeys' = {}
    /\ dragActive' = FALSE
    /\ UNCHANGED <<sessionActive, workspaceFocused, forwardingPaused, decoderState, keyframeRequestsInFlight, forwardedWhileBlocked, enqueuedDeltaWhileRecovering>>

HostEnableInput ==
    /\ sessionActive
    /\ ~hostInputEnabled
    /\ hostInputEnabled' = TRUE
    /\ UNCHANGED <<sessionActive, workspaceFocused, forwardingPaused, heldKeys, dragActive, decoderState, keyframeRequestsInFlight, forwardedWhileBlocked, enqueuedDeltaWhileRecovering>>

ReceiveKeyframe ==
    /\ sessionActive
    /\ decoderState' = "streaming"
    /\ keyframeRequestsInFlight' = 0
    /\ UNCHANGED <<sessionActive, workspaceFocused, hostInputEnabled, forwardingPaused, heldKeys, dragActive, forwardedWhileBlocked, enqueuedDeltaWhileRecovering>>

ReceiveDeltaFrame ==
    /\ sessionActive
    /\ IF decoderState = "streaming"
       THEN UNCHANGED <<decoderState, keyframeRequestsInFlight, enqueuedDeltaWhileRecovering>>
       ELSE UNCHANGED <<decoderState, keyframeRequestsInFlight, enqueuedDeltaWhileRecovering>>
    /\ UNCHANGED <<sessionActive, workspaceFocused, hostInputEnabled, forwardingPaused, heldKeys, dragActive, forwardedWhileBlocked>>

DisplayLayerFails ==
    /\ sessionActive
    /\ decoderState' = "recovering"
    /\ keyframeRequestsInFlight' = IF keyframeRequestsInFlight = 0 THEN 1 ELSE keyframeRequestsInFlight
    /\ UNCHANGED <<sessionActive, workspaceFocused, hostInputEnabled, forwardingPaused, heldKeys, dragActive, forwardedWhileBlocked, enqueuedDeltaWhileRecovering>>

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

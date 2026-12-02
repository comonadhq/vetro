------------------------- MODULE CloudflareDualWSSSafety -------------------------
EXTENDS Integers, FiniteSets

(*
 * Finite safety and liveness model for Vetro B03/S2 Cloudflare Tunnel Dual-WSS:
 * 1) Cloudflare Access JWKS validation runs before any Noise handshake.
 * 2) Shared HostSessionArbiter enforces single-active-session, hostBusy,
 *    same-key preemption, and revocation across QUIC and Dual-WSS.
 * 3) Quick Tunnel requires explicit opt-in, one-shot per-attempt Host approval
 *    on new Pairing, an active idle window, and allows pinned reconnect.
 * 4) /v1/ws/media uses a one-time bind token and a 1-slot pre-encryption
 *    drop queue so media stalls never desync ChaCha20-Poly1305 nonces and
 *    /v1/ws/control remains available and deliverable during a media stall.
 *)

Peers == {"peerA", "peerB"}
Transports == {"none", "quic", "cfNamed", "cfQuick"}
BindStates == {"none", "pending", "bound", "consumed"}

VARIABLES
    policyActive,
    jwtValid,
    unauthNoiseAttempts,
    quickEnabled,
    quickExpired,
    quickApprovalPeer,
    unapprovedQuickPairs,
    pairedPeers,
    activeOwner,
    activeTransport,
    mediaBindState,
    mediaStalled,
    mediaPendingSlot,
    mediaInFlight,
    mediaTxNonce,
    mediaRxNonce,
    controlPending

vars == <<
    policyActive,
    jwtValid,
    unauthNoiseAttempts,
    quickEnabled,
    quickExpired,
    quickApprovalPeer,
    unapprovedQuickPairs,
    pairedPeers,
    activeOwner,
    activeTransport,
    mediaBindState,
    mediaStalled,
    mediaPendingSlot,
    mediaInFlight,
    mediaTxNonce,
    mediaRxNonce,
    controlPending
>>

TypeOK ==
    /\ policyActive \in BOOLEAN
    /\ jwtValid \in BOOLEAN
    /\ unauthNoiseAttempts \in 0..2
    /\ quickEnabled \in BOOLEAN
    /\ quickExpired \in BOOLEAN
    /\ quickApprovalPeer \in ({"none"} \cup Peers)
    /\ unapprovedQuickPairs \in 0..2
    /\ pairedPeers \subseteq Peers
    /\ activeOwner \in ({"none"} \cup Peers)
    /\ activeTransport \in Transports
    /\ mediaBindState \in BindStates
    /\ mediaStalled \in BOOLEAN
    /\ mediaPendingSlot \in 0..1
    /\ mediaInFlight \in 0..1
    /\ mediaTxNonce \in 0..3
    /\ mediaRxNonce \in 0..3
    /\ controlPending \in BOOLEAN

Init ==
    /\ policyActive \in BOOLEAN
    /\ jwtValid \in BOOLEAN
    /\ unauthNoiseAttempts = 0
    /\ quickEnabled = FALSE
    /\ quickExpired = FALSE
    /\ quickApprovalPeer = "none"
    /\ unapprovedQuickPairs = 0
    /\ pairedPeers = {}
    /\ activeOwner = "none"
    /\ activeTransport = "none"
    /\ mediaBindState = "none"
    /\ mediaStalled = FALSE
    /\ mediaPendingSlot = 0
    /\ mediaInFlight = 0
    /\ mediaTxNonce = 0
    /\ mediaRxNonce = 0
    /\ controlPending = FALSE

ToggleAccessJWT ==
    /\ jwtValid' \in BOOLEAN
    /\ UNCHANGED <<
        policyActive, unauthNoiseAttempts, quickEnabled, quickExpired,
        quickApprovalPeer, unapprovedQuickPairs, pairedPeers, activeOwner,
        activeTransport, mediaBindState, mediaStalled, mediaPendingSlot,
        mediaInFlight, mediaTxNonce, mediaRxNonce, controlPending
       >>

EnableQuickTunnel ==
    /\ ~quickEnabled
    /\ quickEnabled' = TRUE
    /\ quickExpired' = FALSE
    /\ quickApprovalPeer' = "none"
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, unapprovedQuickPairs,
        pairedPeers, activeOwner, activeTransport, mediaBindState,
        mediaStalled, mediaPendingSlot, mediaInFlight, mediaTxNonce,
        mediaRxNonce, controlPending
       >>

ApproveQuickTunnelAttempt(p) ==
    /\ p \in Peers
    /\ p \notin pairedPeers
    /\ quickEnabled
    /\ ~quickExpired
    /\ quickApprovalPeer = "none"
    /\ quickApprovalPeer' = p
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, quickEnabled,
        quickExpired, unapprovedQuickPairs, pairedPeers, activeOwner,
        activeTransport, mediaBindState, mediaStalled, mediaPendingSlot,
        mediaInFlight, mediaTxNonce, mediaRxNonce, controlPending
       >>

DenyQuickTunnelAttempt ==
    /\ quickApprovalPeer # "none"
    /\ quickApprovalPeer' = "none"
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, quickEnabled,
        quickExpired, unapprovedQuickPairs, pairedPeers, activeOwner,
        activeTransport, mediaBindState, mediaStalled, mediaPendingSlot,
        mediaInFlight, mediaTxNonce, mediaRxNonce, controlPending
       >>

ExpireQuickTunnel ==
    /\ quickEnabled
    /\ ~quickExpired
    /\ activeTransport # "cfQuick"
    /\ quickExpired' = TRUE
    /\ quickApprovalPeer' = "none"
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, quickEnabled,
        unapprovedQuickPairs, pairedPeers, activeOwner, activeTransport,
        mediaBindState, mediaStalled, mediaPendingSlot, mediaInFlight,
        mediaTxNonce, mediaRxNonce, controlPending
       >>

AcceptQUICSession(p) ==
    /\ p \in Peers
    /\ activeOwner \in {"none", p}
    /\ pairedPeers' = pairedPeers \cup {p}
    /\ quickApprovalPeer' = IF quickApprovalPeer = p THEN "none" ELSE quickApprovalPeer
    /\ activeOwner' = p
    /\ activeTransport' = "quic"
    /\ mediaBindState' = "none"
    /\ mediaStalled' = FALSE
    /\ mediaPendingSlot' = 0
    /\ mediaInFlight' = 0
    /\ mediaTxNonce' = 0
    /\ mediaRxNonce' = 0
    /\ controlPending' = FALSE
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, quickEnabled,
        quickExpired, unapprovedQuickPairs
       >>

AcceptNamedTunnelNoise(p) ==
    /\ p \in Peers
    /\ (~policyActive \/ jwtValid)
    /\ activeOwner \in {"none", p}
    /\ unauthNoiseAttempts' = IF (policyActive /\ ~jwtValid /\ unauthNoiseAttempts < 2)
                              THEN unauthNoiseAttempts + 1
                              ELSE unauthNoiseAttempts
    /\ pairedPeers' = pairedPeers \cup {p}
    /\ quickApprovalPeer' = IF quickApprovalPeer = p THEN "none" ELSE quickApprovalPeer
    /\ activeOwner' = p
    /\ activeTransport' = "cfNamed"
    /\ mediaBindState' = "pending"
    /\ mediaStalled' = FALSE
    /\ mediaPendingSlot' = 0
    /\ mediaInFlight' = 0
    /\ mediaTxNonce' = 0
    /\ mediaRxNonce' = 0
    /\ controlPending' = FALSE
    /\ UNCHANGED <<
        policyActive, jwtValid, quickEnabled, quickExpired,
        unapprovedQuickPairs
       >>

AcceptQuickTunnelPair(p) ==
    /\ p \in Peers
    /\ p \notin pairedPeers
    /\ quickEnabled
    /\ ~quickExpired
    /\ quickApprovalPeer = p
    /\ activeOwner \in {"none", p}
    /\ unapprovedQuickPairs' = IF (quickApprovalPeer # p /\ unapprovedQuickPairs < 2)
                               THEN unapprovedQuickPairs + 1
                               ELSE unapprovedQuickPairs
    /\ quickApprovalPeer' = "none"
    /\ pairedPeers' = pairedPeers \cup {p}
    /\ activeOwner' = p
    /\ activeTransport' = "cfQuick"
    /\ mediaBindState' = "pending"
    /\ mediaStalled' = FALSE
    /\ mediaPendingSlot' = 0
    /\ mediaInFlight' = 0
    /\ mediaTxNonce' = 0
    /\ mediaRxNonce' = 0
    /\ controlPending' = FALSE
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, quickEnabled,
        quickExpired
       >>

AcceptQuickTunnelReconnect(p) ==
    /\ p \in pairedPeers
    /\ quickEnabled
    /\ ~quickExpired
    /\ activeOwner \in {"none", p}
    /\ activeOwner' = p
    /\ activeTransport' = "cfQuick"
    /\ mediaBindState' = "pending"
    /\ mediaStalled' = FALSE
    /\ mediaPendingSlot' = 0
    /\ mediaInFlight' = 0
    /\ mediaTxNonce' = 0
    /\ mediaRxNonce' = 0
    /\ controlPending' = FALSE
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, quickEnabled,
        quickExpired, quickApprovalPeer, unapprovedQuickPairs, pairedPeers
       >>

DisconnectActiveSession ==
    /\ activeOwner # "none"
    /\ activeOwner' = "none"
    /\ activeTransport' = "none"
    /\ mediaBindState' = "none"
    /\ mediaStalled' = FALSE
    /\ mediaPendingSlot' = 0
    /\ mediaInFlight' = 0
    /\ mediaTxNonce' = 0
    /\ mediaRxNonce' = 0
    /\ controlPending' = FALSE
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, quickEnabled,
        quickExpired, quickApprovalPeer, unapprovedQuickPairs, pairedPeers
       >>

CompleteMediaBind ==
    /\ activeTransport \in {"cfNamed", "cfQuick"}
    /\ mediaBindState = "pending"
    /\ mediaBindState' = "bound"
    /\ mediaTxNonce' = 1
    /\ mediaRxNonce' = 1
    /\ mediaInFlight' = 0
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, quickEnabled,
        quickExpired, quickApprovalPeer, unapprovedQuickPairs, pairedPeers,
        activeOwner, activeTransport, mediaStalled, mediaPendingSlot,
        controlPending
       >>

EnqueueMediaFrame ==
    /\ activeTransport \in {"cfNamed", "cfQuick"}
    /\ mediaBindState \in {"pending", "bound"}
    /\ mediaPendingSlot' = 1
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, quickEnabled,
        quickExpired, quickApprovalPeer, unapprovedQuickPairs, pairedPeers,
        activeOwner, activeTransport, mediaBindState, mediaStalled,
        mediaInFlight, mediaTxNonce, mediaRxNonce, controlPending
       >>

ToggleMediaStall ==
    /\ activeTransport \in {"cfNamed", "cfQuick"}
    /\ mediaBindState = "bound"
    /\ mediaStalled' = ~mediaStalled
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, quickEnabled,
        quickExpired, quickApprovalPeer, unapprovedQuickPairs, pairedPeers,
        activeOwner, activeTransport, mediaBindState, mediaPendingSlot,
        mediaInFlight, mediaTxNonce, mediaRxNonce, controlPending
       >>

EncryptAndSendMediaFrame ==
    /\ activeTransport \in {"cfNamed", "cfQuick"}
    /\ mediaBindState = "bound"
    /\ ~mediaStalled
    /\ mediaPendingSlot = 1
    /\ mediaInFlight = 0
    /\ mediaTxNonce < 3
    /\ mediaPendingSlot' = 0
    /\ mediaInFlight' = 1
    /\ mediaTxNonce' = mediaTxNonce + 1
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, quickEnabled,
        quickExpired, quickApprovalPeer, unapprovedQuickPairs, pairedPeers,
        activeOwner, activeTransport, mediaBindState, mediaStalled,
        mediaRxNonce, controlPending
       >>

ReceiveMediaFrame ==
    /\ activeTransport \in {"cfNamed", "cfQuick"}
    /\ mediaBindState = "bound"
    /\ mediaInFlight = 1
    /\ mediaRxNonce < mediaTxNonce
    /\ mediaInFlight' = 0
    /\ mediaRxNonce' = mediaRxNonce + 1
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, quickEnabled,
        quickExpired, quickApprovalPeer, unapprovedQuickPairs, pairedPeers,
        activeOwner, activeTransport, mediaBindState, mediaStalled,
        mediaPendingSlot, mediaTxNonce, controlPending
       >>

EnqueueControlFrame ==
    /\ activeTransport \in {"cfNamed", "cfQuick"}
    /\ ~controlPending
    /\ controlPending' = TRUE
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, quickEnabled,
        quickExpired, quickApprovalPeer, unapprovedQuickPairs, pairedPeers,
        activeOwner, activeTransport, mediaBindState, mediaStalled,
        mediaPendingSlot, mediaInFlight, mediaTxNonce, mediaRxNonce
       >>

DeliverControlFrame ==
    /\ activeTransport \in {"cfNamed", "cfQuick"}
    /\ controlPending
    /\ controlPending' = FALSE
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, quickEnabled,
        quickExpired, quickApprovalPeer, unapprovedQuickPairs, pairedPeers,
        activeOwner, activeTransport, mediaBindState, mediaStalled,
        mediaPendingSlot, mediaInFlight, mediaTxNonce, mediaRxNonce
       >>

RevokePeer(p) ==
    /\ p \in pairedPeers
    /\ pairedPeers' = pairedPeers \ {p}
    /\ IF activeOwner = p
       THEN /\ activeOwner' = "none"
            /\ activeTransport' = "none"
            /\ mediaBindState' = "consumed"
            /\ mediaStalled' = FALSE
            /\ mediaPendingSlot' = 0
            /\ mediaInFlight' = 0
            /\ mediaTxNonce' = 0
            /\ mediaRxNonce' = 0
            /\ controlPending' = FALSE
       ELSE UNCHANGED <<
            activeOwner, activeTransport, mediaBindState, mediaStalled,
            mediaPendingSlot, mediaInFlight, mediaTxNonce, mediaRxNonce,
            controlPending
            >>
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, quickEnabled,
        quickExpired, quickApprovalPeer, unapprovedQuickPairs
       >>

Next ==
    \/ ToggleAccessJWT
    \/ EnableQuickTunnel
    \/ \E p \in Peers : ApproveQuickTunnelAttempt(p)
    \/ DenyQuickTunnelAttempt
    \/ ExpireQuickTunnel
    \/ \E p \in Peers : AcceptQUICSession(p)
    \/ \E p \in Peers : AcceptNamedTunnelNoise(p)
    \/ \E p \in Peers : AcceptQuickTunnelPair(p)
    \/ \E p \in Peers : AcceptQuickTunnelReconnect(p)
    \/ DisconnectActiveSession
    \/ CompleteMediaBind
    \/ EnqueueMediaFrame
    \/ ToggleMediaStall
    \/ EncryptAndSendMediaFrame
    \/ ReceiveMediaFrame
    \/ EnqueueControlFrame
    \/ DeliverControlFrame
    \/ \E p \in Peers : RevokePeer(p)

Spec == Init /\ [][Next]_vars /\ WF_vars(DeliverControlFrame)

AccessGateBeforeNoise ==
    unauthNoiseAttempts = 0

QuickTunnelGuardEnforced ==
    /\ unapprovedQuickPairs = 0
    /\ (quickApprovalPeer # "none") =>
        (quickEnabled /\ ~quickExpired /\ quickApprovalPeer \notin pairedPeers)
    /\ (activeTransport = "cfQuick") =>
        (quickEnabled /\ ~quickExpired /\ activeOwner \in pairedPeers)

SingleActiveSessionAcrossTransports ==
    /\ (activeTransport = "none") <=> (activeOwner = "none")
    /\ (activeOwner # "none") => (activeOwner \in pairedPeers)

MediaBindAndNonceMonotonic ==
    /\ mediaPendingSlot <= 1
    /\ mediaRxNonce <= mediaTxNonce
    /\ (mediaTxNonce - mediaRxNonce) = mediaInFlight
    /\ (mediaBindState = "bound") => (activeTransport \in {"cfNamed", "cfQuick"})

ControlAvailableDuringMediaStall ==
    []((mediaStalled /\ controlPending) => <>(~controlPending \/ ~mediaStalled))

=============================================================================

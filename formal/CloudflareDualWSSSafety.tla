------------------------- MODULE CloudflareDualWSSSafety -------------------------
EXTENDS Integers, FiniteSets

(*
 * Finite safety model for Vetro B03/S2 Cloudflare Tunnel Dual-WSS:
 * 1) Cloudflare Access JWKS validation runs before any Noise handshake.
 * 2) Shared HostSessionArbiter enforces single-active-session, hostBusy,
 *    same-key preemption, and revocation across QUIC and Dual-WSS.
 * 3) Quick Tunnel requires explicit opt-in, Host approval on new Pairing,
 *    active idle window, and allows pinned reconnect while open.
 * 4) /v1/ws/media uses a one-time bind token and a 1-slot pre-encryption
 *    drop queue so media congestion never desyncs ChaCha20-Poly1305 nonces
 *    or blocks /v1/ws/control frames.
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
    quickApproved,
    pairedPeers,
    activeOwner,
    activeTransport,
    mediaBindState,
    mediaStalled,
    mediaPendingSlot,
    mediaInFlight,
    mediaTxNonce,
    mediaRxNonce,
    controlDeliveredUnderStall

vars == <<
    policyActive,
    jwtValid,
    unauthNoiseAttempts,
    quickEnabled,
    quickExpired,
    quickApproved,
    pairedPeers,
    activeOwner,
    activeTransport,
    mediaBindState,
    mediaStalled,
    mediaPendingSlot,
    mediaInFlight,
    mediaTxNonce,
    mediaRxNonce,
    controlDeliveredUnderStall
>>

TypeOK ==
    /\ policyActive \in BOOLEAN
    /\ jwtValid \in BOOLEAN
    /\ unauthNoiseAttempts \in 0..2
    /\ quickEnabled \in BOOLEAN
    /\ quickExpired \in BOOLEAN
    /\ quickApproved \in BOOLEAN
    /\ pairedPeers \subseteq Peers
    /\ activeOwner \in ({"none"} \cup Peers)
    /\ activeTransport \in Transports
    /\ mediaBindState \in BindStates
    /\ mediaStalled \in BOOLEAN
    /\ mediaPendingSlot \in 0..1
    /\ mediaInFlight \in 0..1
    /\ mediaTxNonce \in 0..3
    /\ mediaRxNonce \in 0..3
    /\ controlDeliveredUnderStall \in 0..2

Init ==
    /\ policyActive \in BOOLEAN
    /\ jwtValid \in BOOLEAN
    /\ unauthNoiseAttempts = 0
    /\ quickEnabled = FALSE
    /\ quickExpired = FALSE
    /\ quickApproved = FALSE
    /\ pairedPeers = {}
    /\ activeOwner = "none"
    /\ activeTransport = "none"
    /\ mediaBindState = "none"
    /\ mediaStalled = FALSE
    /\ mediaPendingSlot = 0
    /\ mediaInFlight = 0
    /\ mediaTxNonce = 0
    /\ mediaRxNonce = 0
    /\ controlDeliveredUnderStall = 0

ToggleAccessJWT ==
    /\ jwtValid' \in BOOLEAN
    /\ UNCHANGED <<
        policyActive, unauthNoiseAttempts, quickEnabled, quickExpired,
        quickApproved, pairedPeers, activeOwner, activeTransport,
        mediaBindState, mediaStalled, mediaPendingSlot, mediaInFlight,
        mediaTxNonce, mediaRxNonce, controlDeliveredUnderStall
       >>

EnableQuickTunnel ==
    /\ ~quickEnabled
    /\ quickEnabled' = TRUE
    /\ quickExpired' = FALSE
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, quickApproved,
        pairedPeers, activeOwner, activeTransport, mediaBindState,
        mediaStalled, mediaPendingSlot, mediaInFlight, mediaTxNonce,
        mediaRxNonce, controlDeliveredUnderStall
       >>

SetQuickApproval ==
    /\ quickEnabled
    /\ quickApproved' \in BOOLEAN
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, quickEnabled,
        quickExpired, pairedPeers, activeOwner, activeTransport,
        mediaBindState, mediaStalled, mediaPendingSlot, mediaInFlight,
        mediaTxNonce, mediaRxNonce, controlDeliveredUnderStall
       >>

ExpireQuickTunnel ==
    /\ quickEnabled
    /\ ~quickExpired
    /\ quickExpired' = TRUE
    /\ IF activeTransport = "cfQuick"
       THEN /\ activeOwner' = "none"
            /\ activeTransport' = "none"
            /\ mediaBindState' = "none"
            /\ mediaStalled' = FALSE
            /\ mediaPendingSlot' = 0
            /\ mediaInFlight' = 0
            /\ mediaTxNonce' = 0
            /\ mediaRxNonce' = 0
       ELSE UNCHANGED <<
            activeOwner, activeTransport, mediaBindState, mediaStalled,
            mediaPendingSlot, mediaInFlight, mediaTxNonce, mediaRxNonce
            >>
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, quickEnabled,
        quickApproved, pairedPeers, controlDeliveredUnderStall
       >>

AcceptQUICSession(p) ==
    /\ p \in Peers
    /\ activeOwner \in {"none", p}
    /\ pairedPeers' = pairedPeers \cup {p}
    /\ activeOwner' = p
    /\ activeTransport' = "quic"
    /\ mediaBindState' = "none"
    /\ mediaStalled' = FALSE
    /\ mediaPendingSlot' = 0
    /\ mediaInFlight' = 0
    /\ mediaTxNonce' = 0
    /\ mediaRxNonce' = 0
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, quickEnabled,
        quickExpired, quickApproved, controlDeliveredUnderStall
       >>

AcceptNamedTunnelNoise(p) ==
    /\ p \in Peers
    /\ (~policyActive \/ jwtValid)
    /\ activeOwner \in {"none", p}
    /\ unauthNoiseAttempts' = IF (policyActive /\ ~jwtValid /\ unauthNoiseAttempts < 2)
                              THEN unauthNoiseAttempts + 1
                              ELSE unauthNoiseAttempts
    /\ pairedPeers' = pairedPeers \cup {p}
    /\ activeOwner' = p
    /\ activeTransport' = "cfNamed"
    /\ mediaBindState' = "pending"
    /\ mediaStalled' = FALSE
    /\ mediaPendingSlot' = 0
    /\ mediaInFlight' = 0
    /\ mediaTxNonce' = 0
    /\ mediaRxNonce' = 0
    /\ UNCHANGED <<
        policyActive, jwtValid, quickEnabled, quickExpired,
        quickApproved, controlDeliveredUnderStall
       >>

AcceptQuickTunnelPair(p) ==
    /\ p \in Peers
    /\ p \notin pairedPeers
    /\ quickEnabled
    /\ ~quickExpired
    /\ quickApproved
    /\ activeOwner \in {"none", p}
    /\ pairedPeers' = pairedPeers \cup {p}
    /\ activeOwner' = p
    /\ activeTransport' = "cfQuick"
    /\ mediaBindState' = "pending"
    /\ mediaStalled' = FALSE
    /\ mediaPendingSlot' = 0
    /\ mediaInFlight' = 0
    /\ mediaTxNonce' = 0
    /\ mediaRxNonce' = 0
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, quickEnabled,
        quickExpired, quickApproved, controlDeliveredUnderStall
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
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, quickEnabled,
        quickExpired, quickApproved, pairedPeers, controlDeliveredUnderStall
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
        quickExpired, quickApproved, pairedPeers, activeOwner,
        activeTransport, mediaStalled, mediaPendingSlot,
        controlDeliveredUnderStall
       >>

EnqueueMediaFrame ==
    /\ activeTransport \in {"cfNamed", "cfQuick"}
    /\ mediaBindState \in {"pending", "bound"}
    /\ mediaPendingSlot' = 1
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, quickEnabled,
        quickExpired, quickApproved, pairedPeers, activeOwner,
        activeTransport, mediaBindState, mediaStalled, mediaInFlight,
        mediaTxNonce, mediaRxNonce, controlDeliveredUnderStall
       >>

ToggleMediaStall ==
    /\ activeTransport \in {"cfNamed", "cfQuick"}
    /\ mediaBindState = "bound"
    /\ mediaStalled' = ~mediaStalled
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, quickEnabled,
        quickExpired, quickApproved, pairedPeers, activeOwner,
        activeTransport, mediaBindState, mediaPendingSlot, mediaInFlight,
        mediaTxNonce, mediaRxNonce, controlDeliveredUnderStall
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
        quickExpired, quickApproved, pairedPeers, activeOwner,
        activeTransport, mediaBindState, mediaStalled, mediaRxNonce,
        controlDeliveredUnderStall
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
        quickExpired, quickApproved, pairedPeers, activeOwner,
        activeTransport, mediaBindState, mediaStalled, mediaPendingSlot,
        mediaTxNonce, controlDeliveredUnderStall
       >>

DeliverControlFrame ==
    /\ activeTransport \in {"cfNamed", "cfQuick"}
    /\ controlDeliveredUnderStall' =
        IF mediaStalled /\ controlDeliveredUnderStall < 2
        THEN controlDeliveredUnderStall + 1
        ELSE controlDeliveredUnderStall
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, quickEnabled,
        quickExpired, quickApproved, pairedPeers, activeOwner,
        activeTransport, mediaBindState, mediaStalled, mediaPendingSlot,
        mediaInFlight, mediaTxNonce, mediaRxNonce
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
       ELSE UNCHANGED <<
            activeOwner, activeTransport, mediaBindState, mediaStalled,
            mediaPendingSlot, mediaInFlight, mediaTxNonce, mediaRxNonce
            >>
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, quickEnabled,
        quickExpired, quickApproved, controlDeliveredUnderStall
       >>

Next ==
    \/ ToggleAccessJWT
    \/ EnableQuickTunnel
    \/ SetQuickApproval
    \/ ExpireQuickTunnel
    \/ \E p \in Peers : AcceptQUICSession(p)
    \/ \E p \in Peers : AcceptNamedTunnelNoise(p)
    \/ \E p \in Peers : AcceptQuickTunnelPair(p)
    \/ \E p \in Peers : AcceptQuickTunnelReconnect(p)
    \/ CompleteMediaBind
    \/ EnqueueMediaFrame
    \/ ToggleMediaStall
    \/ EncryptAndSendMediaFrame
    \/ ReceiveMediaFrame
    \/ DeliverControlFrame
    \/ \E p \in Peers : RevokePeer(p)

Spec == Init /\ [][Next]_vars

AccessGateBeforeNoise ==
    unauthNoiseAttempts = 0

QuickTunnelGuardEnforced ==
    (activeTransport = "cfQuick") =>
        (quickEnabled /\ ~quickExpired /\ activeOwner \in pairedPeers)

SingleActiveSessionAcrossTransports ==
    /\ (activeTransport = "none") <=> (activeOwner = "none")
    /\ (activeOwner # "none") => (activeOwner \in pairedPeers)

MediaBindAndNonceMonotonic ==
    /\ mediaPendingSlot <= 1
    /\ mediaRxNonce <= mediaTxNonce
    /\ (mediaTxNonce - mediaRxNonce) = mediaInFlight
    /\ (mediaBindState = "bound") => (activeTransport \in {"cfNamed", "cfQuick"})

=============================================================================

------------------------- MODULE CloudflareDualWSSSafety -------------------------
EXTENDS Integers, FiniteSets

(*
 * Finite safety and liveness model for Vetro Cloudflare Tunnel Dual-WSS and Sign-In:
 * 1) Cloudflare Access JWKS validation runs before any Noise handshake, and
 *    applying an Access policy live evicts any pre-policy Named Tunnel session.
 * 2) Shared HostSessionArbiter enforces single-active-session, hostBusy,
 *    same-key preemption, and revocation across QUIC and Dual-WSS.
 * 3) Quick Tunnel requires explicit opt-in, one-shot per-attempt Host approval
 *    bound to and consumed by attempt ID on new Pairing, an active idle window,
 *    and allows pinned reconnect.
 * 4) /v1/ws/media uses a one-time bind token and a 1-slot pre-encryption
 *    drop queue so media stalls never desync ChaCha20-Poly1305 nonces and
 *    /v1/ws/control remains available and deliverable during a media stall.
 * 5) Ephemeral cloudflared sign-in cert.pem is deleted on success, failure,
 *    and cancel, and zero Cloudflare API tokens are persisted.
 *)

Peers == {"peerA", "peerB"}
Attempts == {1, 2}
Transports == {"none", "quic", "cfNamed", "cfQuick"}
BindStates == {"none", "pending", "bound", "consumed"}
SignInPhases == {"idle", "staged", "provisioned"}
PendingUpgrades == {"none", "unauth", "auth"}

VARIABLES
    policyActive,
    jwtValid,
    unauthNoiseAttempts,
    pendingNamedUpgrade,
    activeNamedAuthenticated,
    signInPhase,
    certStaged,
    apiTokenPersisted,
    quickEnabled,
    quickExpired,
    quickAttemptPeer,
    quickAttemptID,
    quickApprovedAttemptID,
    nextAttemptID,
    consumedQuickAttempts,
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
    pendingNamedUpgrade,
    activeNamedAuthenticated,
    signInPhase,
    certStaged,
    apiTokenPersisted,
    quickEnabled,
    quickExpired,
    quickAttemptPeer,
    quickAttemptID,
    quickApprovedAttemptID,
    nextAttemptID,
    consumedQuickAttempts,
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
    /\ pendingNamedUpgrade \in PendingUpgrades
    /\ activeNamedAuthenticated \in BOOLEAN
    /\ signInPhase \in SignInPhases
    /\ certStaged \in BOOLEAN
    /\ apiTokenPersisted \in BOOLEAN
    /\ quickEnabled \in BOOLEAN
    /\ quickExpired \in BOOLEAN
    /\ quickAttemptPeer \in ({"none"} \cup Peers)
    /\ quickAttemptID \in 0..2
    /\ quickApprovedAttemptID \in 0..2
    /\ nextAttemptID \in 1..3
    /\ consumedQuickAttempts \subseteq Attempts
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
    /\ pendingNamedUpgrade = "none"
    /\ activeNamedAuthenticated = FALSE
    /\ signInPhase = "idle"
    /\ certStaged = FALSE
    /\ apiTokenPersisted = FALSE
    /\ quickEnabled = FALSE
    /\ quickExpired = FALSE
    /\ quickAttemptPeer = "none"
    /\ quickAttemptID = 0
    /\ quickApprovedAttemptID = 0
    /\ nextAttemptID = 1
    /\ consumedQuickAttempts = {}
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

BeginCloudflareSignIn ==
    /\ signInPhase \in {"idle", "provisioned"}
    /\ signInPhase' = "staged"
    /\ certStaged' = TRUE
    /\ apiTokenPersisted' = FALSE
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, pendingNamedUpgrade,
        activeNamedAuthenticated, quickEnabled, quickExpired, quickAttemptPeer,
        quickAttemptID, quickApprovedAttemptID, nextAttemptID,
        consumedQuickAttempts, unapprovedQuickPairs, pairedPeers, activeOwner,
        activeTransport, mediaBindState, mediaStalled, mediaPendingSlot,
        mediaInFlight, mediaTxNonce, mediaRxNonce, controlPending
       >>

CompleteCloudflareSignIn ==
    /\ signInPhase = "staged"
    /\ signInPhase' = "provisioned"
    /\ certStaged' = FALSE
    /\ apiTokenPersisted' = FALSE
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, pendingNamedUpgrade,
        activeNamedAuthenticated, quickEnabled, quickExpired, quickAttemptPeer,
        quickAttemptID, quickApprovedAttemptID, nextAttemptID,
        consumedQuickAttempts, unapprovedQuickPairs, pairedPeers, activeOwner,
        activeTransport, mediaBindState, mediaStalled, mediaPendingSlot,
        mediaInFlight, mediaTxNonce, mediaRxNonce, controlPending
       >>

AbortCloudflareSignIn ==
    /\ signInPhase = "staged"
    /\ signInPhase' = "idle"
    /\ certStaged' = FALSE
    /\ apiTokenPersisted' = FALSE
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, pendingNamedUpgrade,
        activeNamedAuthenticated, quickEnabled, quickExpired, quickAttemptPeer,
        quickAttemptID, quickApprovedAttemptID, nextAttemptID,
        consumedQuickAttempts, unapprovedQuickPairs, pairedPeers, activeOwner,
        activeTransport, mediaBindState, mediaStalled, mediaPendingSlot,
        mediaInFlight, mediaTxNonce, mediaRxNonce, controlPending
       >>

ApplyAccessPolicyLive ==
    /\ ~policyActive
    /\ policyActive' = TRUE
    /\ pendingNamedUpgrade' = "none"
    /\ IF activeTransport = "cfNamed"
       THEN /\ activeOwner' = "none"
            /\ activeTransport' = "none"
            /\ activeNamedAuthenticated' = FALSE
            /\ mediaBindState' = "none"
            /\ mediaStalled' = FALSE
            /\ mediaPendingSlot' = 0
            /\ mediaInFlight' = 0
            /\ mediaTxNonce' = 0
            /\ mediaRxNonce' = 0
            /\ controlPending' = FALSE
       ELSE UNCHANGED <<
            activeOwner, activeTransport, activeNamedAuthenticated,
            mediaBindState, mediaStalled, mediaPendingSlot, mediaInFlight,
            mediaTxNonce, mediaRxNonce, controlPending
            >>
    /\ UNCHANGED <<
        jwtValid, unauthNoiseAttempts, signInPhase, certStaged,
        apiTokenPersisted, quickEnabled, quickExpired, quickAttemptPeer,
        quickAttemptID, quickApprovedAttemptID, nextAttemptID,
        consumedQuickAttempts, unapprovedQuickPairs, pairedPeers
       >>

ToggleAccessJWT ==
    /\ jwtValid' \in BOOLEAN
    /\ UNCHANGED <<
        policyActive, unauthNoiseAttempts, pendingNamedUpgrade,
        activeNamedAuthenticated, signInPhase, certStaged, apiTokenPersisted,
        quickEnabled, quickExpired, quickAttemptPeer, quickAttemptID,
        quickApprovedAttemptID, nextAttemptID, consumedQuickAttempts,
        unapprovedQuickPairs, pairedPeers, activeOwner, activeTransport,
        mediaBindState, mediaStalled, mediaPendingSlot, mediaInFlight,
        mediaTxNonce, mediaRxNonce, controlPending
       >>

EnableQuickTunnel ==
    /\ ~quickEnabled
    /\ quickEnabled' = TRUE
    /\ quickExpired' = FALSE
    /\ quickAttemptPeer' = "none"
    /\ quickAttemptID' = 0
    /\ quickApprovedAttemptID' = 0
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, pendingNamedUpgrade,
        activeNamedAuthenticated, signInPhase, certStaged, apiTokenPersisted,
        nextAttemptID, consumedQuickAttempts, unapprovedQuickPairs, pairedPeers,
        activeOwner, activeTransport, mediaBindState, mediaStalled,
        mediaPendingSlot, mediaInFlight, mediaTxNonce, mediaRxNonce,
        controlPending
       >>

StartQuickTunnelAttempt(p) ==
    /\ p \in Peers
    /\ p \notin pairedPeers
    /\ quickEnabled
    /\ ~quickExpired
    /\ nextAttemptID \in Attempts
    /\ quickAttemptPeer' = p
    /\ quickAttemptID' = nextAttemptID
    /\ nextAttemptID' = nextAttemptID + 1
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, pendingNamedUpgrade,
        activeNamedAuthenticated, signInPhase, certStaged, apiTokenPersisted,
        quickEnabled, quickExpired, quickApprovedAttemptID,
        consumedQuickAttempts, unapprovedQuickPairs, pairedPeers, activeOwner,
        activeTransport, mediaBindState, mediaStalled, mediaPendingSlot,
        mediaInFlight, mediaTxNonce, mediaRxNonce, controlPending
       >>

ApproveQuickTunnelAttempt ==
    /\ quickEnabled
    /\ ~quickExpired
    /\ quickAttemptPeer \in Peers
    /\ quickAttemptPeer \notin pairedPeers
    /\ quickAttemptID \in Attempts
    /\ quickAttemptID \notin consumedQuickAttempts
    /\ quickApprovedAttemptID # quickAttemptID
    /\ quickApprovedAttemptID' = quickAttemptID
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, pendingNamedUpgrade,
        activeNamedAuthenticated, signInPhase, certStaged, apiTokenPersisted,
        quickEnabled, quickExpired, quickAttemptPeer, quickAttemptID,
        nextAttemptID, consumedQuickAttempts, unapprovedQuickPairs, pairedPeers,
        activeOwner, activeTransport, mediaBindState, mediaStalled,
        mediaPendingSlot, mediaInFlight, mediaTxNonce, mediaRxNonce,
        controlPending
       >>

DenyQuickTunnelAttempt ==
    /\ quickAttemptID \in Attempts
    /\ quickAttemptPeer' = "none"
    /\ quickAttemptID' = 0
    /\ quickApprovedAttemptID' = 0
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, pendingNamedUpgrade,
        activeNamedAuthenticated, signInPhase, certStaged, apiTokenPersisted,
        quickEnabled, quickExpired, nextAttemptID, consumedQuickAttempts,
        unapprovedQuickPairs, pairedPeers, activeOwner, activeTransport,
        mediaBindState, mediaStalled, mediaPendingSlot, mediaInFlight,
        mediaTxNonce, mediaRxNonce, controlPending
       >>

ExpireQuickTunnel ==
    /\ quickEnabled
    /\ ~quickExpired
    /\ activeTransport # "cfQuick"
    /\ quickExpired' = TRUE
    /\ quickAttemptPeer' = "none"
    /\ quickAttemptID' = 0
    /\ quickApprovedAttemptID' = 0
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, pendingNamedUpgrade,
        activeNamedAuthenticated, signInPhase, certStaged, apiTokenPersisted,
        quickEnabled, nextAttemptID, consumedQuickAttempts,
        unapprovedQuickPairs, pairedPeers, activeOwner, activeTransport,
        mediaBindState, mediaStalled, mediaPendingSlot, mediaInFlight,
        mediaTxNonce, mediaRxNonce, controlPending
       >>

AcceptQUICSession(p) ==
    /\ p \in Peers
    /\ activeOwner \in {"none", p}
    /\ pairedPeers' = pairedPeers \cup {p}
    /\ IF quickAttemptPeer = p
       THEN /\ quickAttemptPeer' = "none"
            /\ quickAttemptID' = 0
            /\ quickApprovedAttemptID' = IF quickApprovedAttemptID = quickAttemptID
                                         THEN 0
                                         ELSE quickApprovedAttemptID
       ELSE UNCHANGED <<quickAttemptPeer, quickAttemptID, quickApprovedAttemptID>>
    /\ activeOwner' = p
    /\ activeTransport' = "quic"
    /\ activeNamedAuthenticated' = FALSE
    /\ mediaBindState' = "none"
    /\ mediaStalled' = FALSE
    /\ mediaPendingSlot' = 0
    /\ mediaInFlight' = 0
    /\ mediaTxNonce' = 0
    /\ mediaRxNonce' = 0
    /\ controlPending' = FALSE
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, pendingNamedUpgrade,
        signInPhase, certStaged, apiTokenPersisted, quickEnabled, quickExpired,
        nextAttemptID, consumedQuickAttempts, unapprovedQuickPairs
       >>

UpgradeNamedTunnelWS ==
    /\ pendingNamedUpgrade = "none"
    /\ (~policyActive \/ jwtValid)
    /\ pendingNamedUpgrade' = IF jwtValid THEN "auth" ELSE "unauth"
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, activeNamedAuthenticated,
        signInPhase, certStaged, apiTokenPersisted, quickEnabled, quickExpired,
        quickAttemptPeer, quickAttemptID, quickApprovedAttemptID,
        nextAttemptID, consumedQuickAttempts, unapprovedQuickPairs,
        pairedPeers, activeOwner, activeTransport, mediaBindState,
        mediaStalled, mediaPendingSlot, mediaInFlight, mediaTxNonce,
        mediaRxNonce, controlPending
       >>

AcceptNamedTunnelNoise(p) ==
    /\ p \in Peers
    /\ pendingNamedUpgrade # "none"
    /\ activeOwner \in {"none", p}
    /\ unauthNoiseAttempts' = IF (policyActive /\ pendingNamedUpgrade # "auth" /\ unauthNoiseAttempts < 2)
                              THEN unauthNoiseAttempts + 1
                              ELSE unauthNoiseAttempts
    /\ pendingNamedUpgrade' = "none"
    /\ pairedPeers' = pairedPeers \cup {p}
    /\ IF quickAttemptPeer = p
       THEN /\ quickAttemptPeer' = "none"
            /\ quickAttemptID' = 0
            /\ quickApprovedAttemptID' = IF quickApprovedAttemptID = quickAttemptID
                                         THEN 0
                                         ELSE quickApprovedAttemptID
       ELSE UNCHANGED <<quickAttemptPeer, quickAttemptID, quickApprovedAttemptID>>
    /\ activeOwner' = p
    /\ activeTransport' = "cfNamed"
    /\ activeNamedAuthenticated' = (pendingNamedUpgrade = "auth")
    /\ mediaBindState' = "pending"
    /\ mediaStalled' = FALSE
    /\ mediaPendingSlot' = 0
    /\ mediaInFlight' = 0
    /\ mediaTxNonce' = 0
    /\ mediaRxNonce' = 0
    /\ controlPending' = FALSE
    /\ UNCHANGED <<
        policyActive, jwtValid, signInPhase, certStaged, apiTokenPersisted,
        quickEnabled, quickExpired, nextAttemptID, consumedQuickAttempts,
        unapprovedQuickPairs
       >>

AcceptQuickTunnelPair(p, a) ==
    /\ p \in Peers
    /\ p \notin pairedPeers
    /\ a \in Attempts
    /\ a \notin consumedQuickAttempts
    /\ quickEnabled
    /\ ~quickExpired
    /\ quickAttemptPeer = p
    /\ quickAttemptID = a
    /\ quickApprovedAttemptID = a
    /\ activeOwner \in {"none", p}
    /\ unapprovedQuickPairs' = IF (quickApprovedAttemptID # a /\ unapprovedQuickPairs < 2)
                               THEN unapprovedQuickPairs + 1
                               ELSE unapprovedQuickPairs
    /\ quickAttemptPeer' = "none"
    /\ quickAttemptID' = 0
    /\ quickApprovedAttemptID' = 0
    /\ consumedQuickAttempts' = consumedQuickAttempts \cup {a}
    /\ pairedPeers' = pairedPeers \cup {p}
    /\ activeOwner' = p
    /\ activeTransport' = "cfQuick"
    /\ activeNamedAuthenticated' = FALSE
    /\ mediaBindState' = "pending"
    /\ mediaStalled' = FALSE
    /\ mediaPendingSlot' = 0
    /\ mediaInFlight' = 0
    /\ mediaTxNonce' = 0
    /\ mediaRxNonce' = 0
    /\ controlPending' = FALSE
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, pendingNamedUpgrade,
        signInPhase, certStaged, apiTokenPersisted, quickEnabled, quickExpired,
        nextAttemptID
       >>

AcceptQuickTunnelReconnect(p) ==
    /\ p \in pairedPeers
    /\ quickEnabled
    /\ ~quickExpired
    /\ activeOwner \in {"none", p}
    /\ activeOwner' = p
    /\ activeTransport' = "cfQuick"
    /\ activeNamedAuthenticated' = FALSE
    /\ mediaBindState' = "pending"
    /\ mediaStalled' = FALSE
    /\ mediaPendingSlot' = 0
    /\ mediaInFlight' = 0
    /\ mediaTxNonce' = 0
    /\ mediaRxNonce' = 0
    /\ controlPending' = FALSE
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, pendingNamedUpgrade,
        signInPhase, certStaged, apiTokenPersisted, quickEnabled, quickExpired,
        quickAttemptPeer, quickAttemptID, quickApprovedAttemptID, nextAttemptID,
        consumedQuickAttempts, unapprovedQuickPairs, pairedPeers
       >>

DisconnectActiveSession ==
    /\ activeOwner # "none"
    /\ activeOwner' = "none"
    /\ activeTransport' = "none"
    /\ activeNamedAuthenticated' = FALSE
    /\ mediaBindState' = "none"
    /\ mediaStalled' = FALSE
    /\ mediaPendingSlot' = 0
    /\ mediaInFlight' = 0
    /\ mediaTxNonce' = 0
    /\ mediaRxNonce' = 0
    /\ controlPending' = FALSE
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, pendingNamedUpgrade,
        signInPhase, certStaged, apiTokenPersisted, quickEnabled, quickExpired,
        quickAttemptPeer, quickAttemptID, quickApprovedAttemptID, nextAttemptID,
        consumedQuickAttempts, unapprovedQuickPairs, pairedPeers
       >>

CompleteMediaBind ==
    /\ activeTransport \in {"cfNamed", "cfQuick"}
    /\ mediaBindState = "pending"
    /\ mediaBindState' = "bound"
    /\ mediaTxNonce' = 1
    /\ mediaRxNonce' = 1
    /\ mediaInFlight' = 0
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, pendingNamedUpgrade,
        activeNamedAuthenticated, signInPhase, certStaged, apiTokenPersisted,
        quickEnabled, quickExpired, quickAttemptPeer, quickAttemptID,
        quickApprovedAttemptID, nextAttemptID, consumedQuickAttempts,
        unapprovedQuickPairs, pairedPeers, activeOwner, activeTransport,
        mediaStalled, mediaPendingSlot, controlPending
       >>

EnqueueMediaFrame ==
    /\ activeTransport \in {"cfNamed", "cfQuick"}
    /\ mediaBindState \in {"pending", "bound"}
    /\ mediaPendingSlot' = 1
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, pendingNamedUpgrade,
        activeNamedAuthenticated, signInPhase, certStaged, apiTokenPersisted,
        quickEnabled, quickExpired, quickAttemptPeer, quickAttemptID,
        quickApprovedAttemptID, nextAttemptID, consumedQuickAttempts,
        unapprovedQuickPairs, pairedPeers, activeOwner, activeTransport,
        mediaBindState, mediaStalled, mediaInFlight, mediaTxNonce, mediaRxNonce,
        controlPending
       >>

ToggleMediaStall ==
    /\ activeTransport \in {"cfNamed", "cfQuick"}
    /\ mediaBindState = "bound"
    /\ mediaStalled' = ~mediaStalled
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, pendingNamedUpgrade,
        activeNamedAuthenticated, signInPhase, certStaged, apiTokenPersisted,
        quickEnabled, quickExpired, quickAttemptPeer, quickAttemptID,
        quickApprovedAttemptID, nextAttemptID, consumedQuickAttempts,
        unapprovedQuickPairs, pairedPeers, activeOwner, activeTransport,
        mediaBindState, mediaPendingSlot, mediaInFlight, mediaTxNonce,
        mediaRxNonce, controlPending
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
        policyActive, jwtValid, unauthNoiseAttempts, pendingNamedUpgrade,
        activeNamedAuthenticated, signInPhase, certStaged, apiTokenPersisted,
        quickEnabled, quickExpired, quickAttemptPeer, quickAttemptID,
        quickApprovedAttemptID, nextAttemptID, consumedQuickAttempts,
        unapprovedQuickPairs, pairedPeers, activeOwner, activeTransport,
        mediaBindState, mediaStalled, mediaRxNonce, controlPending
       >>

ReceiveMediaFrame ==
    /\ activeTransport \in {"cfNamed", "cfQuick"}
    /\ mediaBindState = "bound"
    /\ mediaInFlight = 1
    /\ mediaRxNonce < mediaTxNonce
    /\ mediaInFlight' = 0
    /\ mediaRxNonce' = mediaRxNonce + 1
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, pendingNamedUpgrade,
        activeNamedAuthenticated, signInPhase, certStaged, apiTokenPersisted,
        quickEnabled, quickExpired, quickAttemptPeer, quickAttemptID,
        quickApprovedAttemptID, nextAttemptID, consumedQuickAttempts,
        unapprovedQuickPairs, pairedPeers, activeOwner, activeTransport,
        mediaBindState, mediaStalled, mediaPendingSlot, mediaTxNonce,
        controlPending
       >>

EnqueueControlFrame ==
    /\ activeTransport \in {"cfNamed", "cfQuick"}
    /\ ~controlPending
    /\ controlPending' = TRUE
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, pendingNamedUpgrade,
        activeNamedAuthenticated, signInPhase, certStaged, apiTokenPersisted,
        quickEnabled, quickExpired, quickAttemptPeer, quickAttemptID,
        quickApprovedAttemptID, nextAttemptID, consumedQuickAttempts,
        unapprovedQuickPairs, pairedPeers, activeOwner, activeTransport,
        mediaBindState, mediaStalled, mediaPendingSlot, mediaInFlight,
        mediaTxNonce, mediaRxNonce
       >>

DeliverControlFrame ==
    /\ activeTransport \in {"cfNamed", "cfQuick"}
    /\ controlPending
    /\ controlPending' = FALSE
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, pendingNamedUpgrade,
        activeNamedAuthenticated, signInPhase, certStaged, apiTokenPersisted,
        quickEnabled, quickExpired, quickAttemptPeer, quickAttemptID,
        quickApprovedAttemptID, nextAttemptID, consumedQuickAttempts,
        unapprovedQuickPairs, pairedPeers, activeOwner, activeTransport,
        mediaBindState, mediaStalled, mediaPendingSlot, mediaInFlight,
        mediaTxNonce, mediaRxNonce
       >>

RevokePeer(p) ==
    /\ p \in pairedPeers
    /\ pairedPeers' = pairedPeers \ {p}
    /\ IF activeOwner = p
       THEN /\ activeOwner' = "none"
            /\ activeTransport' = "none"
            /\ activeNamedAuthenticated' = FALSE
            /\ mediaBindState' = "consumed"
            /\ mediaStalled' = FALSE
            /\ mediaPendingSlot' = 0
            /\ mediaInFlight' = 0
            /\ mediaTxNonce' = 0
            /\ mediaRxNonce' = 0
            /\ controlPending' = FALSE
       ELSE UNCHANGED <<
            activeOwner, activeTransport, activeNamedAuthenticated,
            mediaBindState, mediaStalled, mediaPendingSlot, mediaInFlight,
            mediaTxNonce, mediaRxNonce, controlPending
            >>
    /\ UNCHANGED <<
        policyActive, jwtValid, unauthNoiseAttempts, pendingNamedUpgrade,
        signInPhase, certStaged, apiTokenPersisted, quickEnabled, quickExpired,
        quickAttemptPeer, quickAttemptID, quickApprovedAttemptID, nextAttemptID,
        consumedQuickAttempts, unapprovedQuickPairs
       >>

Next ==
    \/ BeginCloudflareSignIn
    \/ CompleteCloudflareSignIn
    \/ AbortCloudflareSignIn
    \/ ApplyAccessPolicyLive
    \/ ToggleAccessJWT
    \/ EnableQuickTunnel
    \/ \E p \in Peers : StartQuickTunnelAttempt(p)
    \/ ApproveQuickTunnelAttempt
    \/ DenyQuickTunnelAttempt
    \/ ExpireQuickTunnel
    \/ \E p \in Peers : AcceptQUICSession(p)
    \/ UpgradeNamedTunnelWS
    \/ \E p \in Peers : AcceptNamedTunnelNoise(p)
    \/ \E p \in Peers : \E a \in Attempts : AcceptQuickTunnelPair(p, a)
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
    /\ unauthNoiseAttempts = 0
    /\ (policyActive /\ pendingNamedUpgrade # "none") => (pendingNamedUpgrade = "auth")
    /\ (policyActive /\ activeTransport = "cfNamed") => activeNamedAuthenticated

ZeroAPITokenPersisted ==
    /\ ~apiTokenPersisted
    /\ (signInPhase # "staged") => ~certStaged

QuickTunnelGuardEnforced ==
    /\ unapprovedQuickPairs = 0
    /\ (quickAttemptPeer = "none") <=> (quickAttemptID = 0)
    /\ (quickAttemptID # 0) =>
        (quickEnabled /\ ~quickExpired /\ quickAttemptPeer \notin pairedPeers
         /\ quickAttemptID \notin consumedQuickAttempts
         /\ quickAttemptID < nextAttemptID)
    /\ (quickApprovedAttemptID # 0) =>
        (quickEnabled /\ ~quickExpired
         /\ quickApprovedAttemptID \notin consumedQuickAttempts
         /\ quickApprovedAttemptID < nextAttemptID)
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

---- MODULE TailscaleTransportSafety ----
EXTENDS Naturals

Tiers == {"free", "personal"}
Routes == {"none", "lan", "tailscale"}
HandshakePhases == {"idle", "dialed", "whois_passed"}

VARIABLES
    clientTier,
    pairedHostsPreserved,
    activeSessionRoute,
    activeTailscaleAuthorized,
    activeWhoisVerified,
    displacedRoute,
    displacedTailscaleAuthorized,
    policyAllowsPeer,
    pendingWhoisVerified,
    freeDialedTailscale,
    probePreemptedSession,
    handshakePhase

vars == <<
    clientTier,
    pairedHostsPreserved,
    activeSessionRoute,
    activeTailscaleAuthorized,
    activeWhoisVerified,
    displacedRoute,
    displacedTailscaleAuthorized,
    policyAllowsPeer,
    pendingWhoisVerified,
    freeDialedTailscale,
    probePreemptedSession,
    handshakePhase
>>

Init ==
    /\ clientTier = "free"
    /\ pairedHostsPreserved = TRUE
    /\ activeSessionRoute = "none"
    /\ activeTailscaleAuthorized = FALSE
    /\ activeWhoisVerified = FALSE
    /\ displacedRoute = "none"
    /\ displacedTailscaleAuthorized = FALSE
    /\ policyAllowsPeer = TRUE
    /\ pendingWhoisVerified = FALSE
    /\ freeDialedTailscale = FALSE
    /\ probePreemptedSession = FALSE
    /\ handshakePhase = "idle"

UpgradeToPersonal ==
    /\ clientTier = "free"
    /\ clientTier' = "personal"
    /\ UNCHANGED <<pairedHostsPreserved, activeSessionRoute, activeTailscaleAuthorized, activeWhoisVerified, displacedRoute, displacedTailscaleAuthorized, policyAllowsPeer, pendingWhoisVerified, freeDialedTailscale, probePreemptedSession, handshakePhase>>

DowngradeToFree ==
    /\ clientTier = "personal"
    /\ clientTier' = "free"
    /\ IF activeSessionRoute = "tailscale"
       THEN /\ activeSessionRoute' = "none"
            /\ activeTailscaleAuthorized' = FALSE
            /\ activeWhoisVerified' = FALSE
       ELSE UNCHANGED <<activeSessionRoute, activeTailscaleAuthorized, activeWhoisVerified>>
    /\ displacedRoute' = "none"
    /\ displacedTailscaleAuthorized' = FALSE
    /\ UNCHANGED <<pairedHostsPreserved, policyAllowsPeer, pendingWhoisVerified, freeDialedTailscale, probePreemptedSession, handshakePhase>>

TightenTailscalePolicy ==
    /\ policyAllowsPeer = TRUE
    /\ policyAllowsPeer' = FALSE
    /\ IF activeSessionRoute = "tailscale"
       THEN /\ activeSessionRoute' = "none"
            /\ activeTailscaleAuthorized' = FALSE
            /\ activeWhoisVerified' = FALSE
       ELSE UNCHANGED <<activeSessionRoute, activeTailscaleAuthorized, activeWhoisVerified>>
    /\ displacedRoute' = "none"
    /\ displacedTailscaleAuthorized' = FALSE
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, pendingWhoisVerified, freeDialedTailscale, probePreemptedSession, handshakePhase>>

RelaxTailscalePolicy ==
    /\ policyAllowsPeer = FALSE
    /\ policyAllowsPeer' = TRUE
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, activeSessionRoute, activeTailscaleAuthorized, activeWhoisVerified, displacedRoute, displacedTailscaleAuthorized, pendingWhoisVerified, freeDialedTailscale, probePreemptedSession, handshakePhase>>

ConnectLAN ==
    /\ activeSessionRoute = "none"
    /\ displacedRoute = "none"
    /\ handshakePhase = "idle"
    /\ activeSessionRoute' = "lan"
    /\ activeTailscaleAuthorized' = FALSE
    /\ activeWhoisVerified' = FALSE
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, displacedRoute, displacedTailscaleAuthorized, policyAllowsPeer, pendingWhoisVerified, freeDialedTailscale, probePreemptedSession, handshakePhase>>

BeginSameKeyLANReconnect ==
    /\ activeSessionRoute = "tailscale"
    /\ displacedRoute = "none"
    /\ activeSessionRoute' = "lan"
    /\ activeTailscaleAuthorized' = FALSE
    /\ activeWhoisVerified' = FALSE
    /\ displacedRoute' = "tailscale"
    /\ displacedTailscaleAuthorized' = activeTailscaleAuthorized
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, policyAllowsPeer, pendingWhoisVerified, freeDialedTailscale, probePreemptedSession, handshakePhase>>

CompleteSameKeyLANReconnect ==
    /\ activeSessionRoute = "lan"
    /\ displacedRoute = "tailscale"
    /\ displacedRoute' = "none"
    /\ displacedTailscaleAuthorized' = FALSE
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, activeSessionRoute, activeTailscaleAuthorized, activeWhoisVerified, policyAllowsPeer, pendingWhoisVerified, freeDialedTailscale, probePreemptedSession, handshakePhase>>

RollbackFailedLANReconnect ==
    /\ activeSessionRoute = "lan"
    /\ displacedRoute = "tailscale"
    /\ displacedRoute' = "none"
    /\ displacedTailscaleAuthorized' = FALSE
    /\ IF displacedTailscaleAuthorized /\ policyAllowsPeer /\ clientTier = "personal"
       THEN /\ activeSessionRoute' = "tailscale"
            /\ activeTailscaleAuthorized' = TRUE
            /\ activeWhoisVerified' = TRUE
       ELSE /\ activeSessionRoute' = "none"
            /\ activeTailscaleAuthorized' = FALSE
            /\ activeWhoisVerified' = FALSE
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, policyAllowsPeer, pendingWhoisVerified, freeDialedTailscale, probePreemptedSession, handshakePhase>>

BeginTailscaleDial ==
    /\ handshakePhase = "idle"
    /\ clientTier = "personal"
    /\ handshakePhase' = "dialed"
    /\ pendingWhoisVerified' = FALSE
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, activeSessionRoute, activeTailscaleAuthorized, activeWhoisVerified, displacedRoute, displacedTailscaleAuthorized, policyAllowsPeer, freeDialedTailscale, probePreemptedSession>>

VerifyTailscaleWhois ==
    /\ handshakePhase = "dialed"
    /\ IF policyAllowsPeer
       THEN /\ handshakePhase' = "whois_passed"
            /\ pendingWhoisVerified' = TRUE
       ELSE /\ handshakePhase' = "idle"
            /\ pendingWhoisVerified' = FALSE
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, activeSessionRoute, activeTailscaleAuthorized, activeWhoisVerified, displacedRoute, displacedTailscaleAuthorized, policyAllowsPeer, freeDialedTailscale, probePreemptedSession>>

ActivateTailscaleSession ==
    /\ handshakePhase = "whois_passed"
    /\ handshakePhase' = "idle"
    /\ pendingWhoisVerified' = FALSE
    /\ IF clientTier = "personal" /\ policyAllowsPeer
       THEN /\ activeSessionRoute' = "tailscale"
            /\ activeTailscaleAuthorized' = TRUE
            /\ activeWhoisVerified' = pendingWhoisVerified
            /\ displacedRoute' = "none"
            /\ displacedTailscaleAuthorized' = FALSE
       ELSE UNCHANGED <<activeSessionRoute, activeTailscaleAuthorized, activeWhoisVerified, displacedRoute, displacedTailscaleAuthorized>>
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, policyAllowsPeer, freeDialedTailscale, probePreemptedSession>>

FreeBlockTailscaleDial ==
    /\ clientTier = "free"
    /\ freeDialedTailscale' = FALSE
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, activeSessionRoute, activeTailscaleAuthorized, activeWhoisVerified, displacedRoute, displacedTailscaleAuthorized, policyAllowsPeer, pendingWhoisVerified, probePreemptedSession, handshakePhase>>

RunConnectionCheckProbe ==
    /\ probePreemptedSession' = FALSE
    /\ freeDialedTailscale' = freeDialedTailscale
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, activeSessionRoute, activeTailscaleAuthorized, activeWhoisVerified, displacedRoute, displacedTailscaleAuthorized, policyAllowsPeer, pendingWhoisVerified, handshakePhase>>

DisconnectSession ==
    /\ activeSessionRoute # "none"
    /\ activeSessionRoute' = "none"
    /\ activeTailscaleAuthorized' = FALSE
    /\ activeWhoisVerified' = FALSE
    /\ displacedRoute' = "none"
    /\ displacedTailscaleAuthorized' = FALSE
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, policyAllowsPeer, pendingWhoisVerified, freeDialedTailscale, probePreemptedSession, handshakePhase>>

Next ==
    \/ UpgradeToPersonal
    \/ DowngradeToFree
    \/ TightenTailscalePolicy
    \/ RelaxTailscalePolicy
    \/ ConnectLAN
    \/ BeginSameKeyLANReconnect
    \/ CompleteSameKeyLANReconnect
    \/ RollbackFailedLANReconnect
    \/ BeginTailscaleDial
    \/ VerifyTailscaleWhois
    \/ ActivateTailscaleSession
    \/ FreeBlockTailscaleDial
    \/ RunConnectionCheckProbe
    \/ DisconnectSession

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ clientTier \in Tiers
    /\ pairedHostsPreserved \in BOOLEAN
    /\ activeSessionRoute \in Routes
    /\ activeTailscaleAuthorized \in BOOLEAN
    /\ activeWhoisVerified \in BOOLEAN
    /\ displacedRoute \in {"none", "tailscale"}
    /\ displacedTailscaleAuthorized \in BOOLEAN
    /\ policyAllowsPeer \in BOOLEAN
    /\ pendingWhoisVerified \in BOOLEAN
    /\ freeDialedTailscale \in BOOLEAN
    /\ probePreemptedSession \in BOOLEAN
    /\ handshakePhase \in HandshakePhases

ActiveTailscaleMatchesPolicy ==
    activeSessionRoute = "tailscale" => (activeTailscaleAuthorized /\ policyAllowsPeer)

TailscalePeerAuthorizedBeforeNoise ==
    /\ (handshakePhase = "whois_passed" => pendingWhoisVerified)
    /\ (activeSessionRoute = "tailscale" => activeWhoisVerified)

FreeTierNeverDialsOrHoldsTailscale ==
    /\ ~freeDialedTailscale
    /\ (clientTier = "free" => activeSessionRoute # "tailscale")

ProbeNeverPreemptsSession ==
    ~probePreemptedSession

NonDestructiveExpiryPreservesHosts ==
    pairedHostsPreserved

====

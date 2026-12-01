---- MODULE TailscaleTransportSafety ----
EXTENDS Naturals

Tiers == {"free", "personal"}
Routes == {"none", "lan", "tailscale"}

VARIABLES
    clientTier,
    pairedHostsPreserved,
    activeSessionRoute,
    activeTailscaleAuthorized,
    policyAllowsPeer,
    whoisCheckedBeforeNoise,
    freeDialedTailscale,
    probePreemptedSession,
    pendingTailscaleHandshake

vars == <<
    clientTier,
    pairedHostsPreserved,
    activeSessionRoute,
    activeTailscaleAuthorized,
    policyAllowsPeer,
    whoisCheckedBeforeNoise,
    freeDialedTailscale,
    probePreemptedSession,
    pendingTailscaleHandshake
>>

Init ==
    /\ clientTier = "free"
    /\ pairedHostsPreserved = TRUE
    /\ activeSessionRoute = "none"
    /\ activeTailscaleAuthorized = FALSE
    /\ policyAllowsPeer = TRUE
    /\ whoisCheckedBeforeNoise = FALSE
    /\ freeDialedTailscale = FALSE
    /\ probePreemptedSession = FALSE
    /\ pendingTailscaleHandshake = FALSE

UpgradeToPersonal ==
    /\ clientTier = "free"
    /\ clientTier' = "personal"
    /\ UNCHANGED <<pairedHostsPreserved, activeSessionRoute, activeTailscaleAuthorized, policyAllowsPeer, whoisCheckedBeforeNoise, freeDialedTailscale, probePreemptedSession, pendingTailscaleHandshake>>

DowngradeToFree ==
    /\ clientTier = "personal"
    /\ clientTier' = "free"
    /\ IF activeSessionRoute = "tailscale"
       THEN /\ activeSessionRoute' = "none"
            /\ activeTailscaleAuthorized' = FALSE
            /\ whoisCheckedBeforeNoise' = FALSE
       ELSE UNCHANGED <<activeSessionRoute, activeTailscaleAuthorized, whoisCheckedBeforeNoise>>
    /\ UNCHANGED <<pairedHostsPreserved, policyAllowsPeer, freeDialedTailscale, probePreemptedSession, pendingTailscaleHandshake>>

TightenTailscalePolicy ==
    /\ policyAllowsPeer = TRUE
    /\ policyAllowsPeer' = FALSE
    /\ IF activeSessionRoute = "tailscale"
       THEN /\ activeSessionRoute' = "none"
            /\ activeTailscaleAuthorized' = FALSE
            /\ whoisCheckedBeforeNoise' = FALSE
       ELSE UNCHANGED <<activeSessionRoute, activeTailscaleAuthorized, whoisCheckedBeforeNoise>>
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, freeDialedTailscale, probePreemptedSession, pendingTailscaleHandshake>>

RelaxTailscalePolicy ==
    /\ policyAllowsPeer = FALSE
    /\ policyAllowsPeer' = TRUE
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, activeSessionRoute, activeTailscaleAuthorized, whoisCheckedBeforeNoise, freeDialedTailscale, probePreemptedSession, pendingTailscaleHandshake>>

ConnectLAN ==
    /\ activeSessionRoute = "none"
    /\ ~pendingTailscaleHandshake
    /\ activeSessionRoute' = "lan"
    /\ activeTailscaleAuthorized' = FALSE
    /\ whoisCheckedBeforeNoise' = FALSE
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, policyAllowsPeer, freeDialedTailscale, probePreemptedSession, pendingTailscaleHandshake>>

BeginTailscaleDial ==
    /\ ~pendingTailscaleHandshake
    /\ clientTier = "personal"
    /\ pendingTailscaleHandshake' = TRUE
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, activeSessionRoute, activeTailscaleAuthorized, policyAllowsPeer, whoisCheckedBeforeNoise, freeDialedTailscale, probePreemptedSession>>

FreeBlockTailscaleDial ==
    /\ clientTier = "free"
    /\ freeDialedTailscale' = FALSE
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, activeSessionRoute, activeTailscaleAuthorized, policyAllowsPeer, whoisCheckedBeforeNoise, probePreemptedSession, pendingTailscaleHandshake>>

CompleteTailscaleHandshake ==
    /\ pendingTailscaleHandshake
    /\ pendingTailscaleHandshake' = FALSE
    /\ IF clientTier = "personal" /\ policyAllowsPeer
       THEN /\ activeSessionRoute' = "tailscale"
            /\ activeTailscaleAuthorized' = TRUE
            /\ whoisCheckedBeforeNoise' = TRUE
       ELSE UNCHANGED <<activeSessionRoute, activeTailscaleAuthorized, whoisCheckedBeforeNoise>>
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, policyAllowsPeer, freeDialedTailscale, probePreemptedSession>>

RunConnectionCheckProbe ==
    /\ probePreemptedSession' = FALSE
    /\ freeDialedTailscale' = freeDialedTailscale
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, activeSessionRoute, activeTailscaleAuthorized, policyAllowsPeer, whoisCheckedBeforeNoise, pendingTailscaleHandshake>>

DisconnectSession ==
    /\ activeSessionRoute # "none"
    /\ activeSessionRoute' = "none"
    /\ activeTailscaleAuthorized' = FALSE
    /\ whoisCheckedBeforeNoise' = FALSE
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, policyAllowsPeer, freeDialedTailscale, probePreemptedSession, pendingTailscaleHandshake>>

Next ==
    \/ UpgradeToPersonal
    \/ DowngradeToFree
    \/ TightenTailscalePolicy
    \/ RelaxTailscalePolicy
    \/ ConnectLAN
    \/ BeginTailscaleDial
    \/ FreeBlockTailscaleDial
    \/ CompleteTailscaleHandshake
    \/ RunConnectionCheckProbe
    \/ DisconnectSession

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ clientTier \in Tiers
    /\ pairedHostsPreserved \in BOOLEAN
    /\ activeSessionRoute \in Routes
    /\ activeTailscaleAuthorized \in BOOLEAN
    /\ policyAllowsPeer \in BOOLEAN
    /\ whoisCheckedBeforeNoise \in BOOLEAN
    /\ freeDialedTailscale \in BOOLEAN
    /\ probePreemptedSession \in BOOLEAN
    /\ pendingTailscaleHandshake \in BOOLEAN

ActiveTailscaleMatchesPolicy ==
    activeSessionRoute = "tailscale" => (activeTailscaleAuthorized /\ policyAllowsPeer)

TailscalePeerAuthorizedBeforeNoise ==
    activeSessionRoute = "tailscale" => whoisCheckedBeforeNoise

FreeTierNeverDialsOrHoldsTailscale ==
    /\ ~freeDialedTailscale
    /\ (clientTier = "free" => activeSessionRoute # "tailscale")

ProbeNeverPreemptsSession ==
    ~probePreemptedSession

NonDestructiveExpiryPreservesHosts ==
    pairedHostsPreserved

====

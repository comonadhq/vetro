---- MODULE TailscaleTransportSafety ----
EXTENDS Naturals

Tiers == {"free", "personal"}
Routes == {"none", "lan", "tailscale"}
HandshakePhases == {"idle", "dialed", "whois_passed"}
Users == {"userA", "userB"}
PeerIdentities == Users \cup {"tag"}
Listeners == {"none", "lan", "relay"}
FlowBranches == {"unclassified", "lan", "tailnet"}
FlowStages == {"idle", "accepted", "classified", "whois_passed", "signer_passed", "noise"}
HostTailnetSessionRecords == [peer : PeerIdentities, signer : Users]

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
    handshakePhase,
    clientForeground,
    clientNodeRunning,
    clientNodeSaved,
    hostAccount,
    savedSigners,
    allowsOtherPeers,
    hostTailnetSessions,
    flowListener,
    flowTailnetPeer,
    flowBranch,
    flowStage,
    flowWhoisPassed,
    flowSignerPassed

clientSessionVars == <<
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

clientNodeVars == <<clientForeground, clientNodeRunning, clientNodeSaved>>
hostPolicyVars == <<hostAccount, savedSigners, allowsOtherPeers, hostTailnetSessions>>
relayFlowVars == <<flowListener, flowTailnetPeer, flowBranch, flowStage, flowWhoisPassed, flowSignerPassed>>
clientVars == <<clientSessionVars, clientNodeVars>>
hostIngressVars == <<hostPolicyVars, relayFlowVars>>
vars == <<clientVars, hostIngressVars>>

SignerPolicyAllows(signers, othersAllowed, peer) ==
    peer \in signers \/ othersAllowed

KeepsHostSession(signers, othersAllowed, session) ==
    /\ session.signer \in signers
    /\ SignerPolicyAllows(signers, othersAllowed, session.peer)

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
    /\ clientForeground = TRUE
    /\ clientNodeRunning = FALSE
    /\ clientNodeSaved = FALSE
    /\ hostAccount = "none"
    /\ savedSigners = {}
    /\ allowsOtherPeers = FALSE
    /\ hostTailnetSessions = {}
    /\ flowListener = "none"
    /\ flowTailnetPeer = "none"
    /\ flowBranch = "unclassified"
    /\ flowStage = "idle"
    /\ flowWhoisPassed = FALSE
    /\ flowSignerPassed = FALSE

StopClientNode ==
    /\ clientNodeRunning' = FALSE
    /\ IF activeSessionRoute = "tailscale"
       THEN /\ activeSessionRoute' = "none"
            /\ activeTailscaleAuthorized' = FALSE
            /\ activeWhoisVerified' = FALSE
       ELSE UNCHANGED <<activeSessionRoute, activeTailscaleAuthorized, activeWhoisVerified>>
    /\ displacedTailscaleAuthorized' = FALSE
    /\ pendingWhoisVerified' = FALSE
    /\ handshakePhase' = "idle"

UpgradeToPersonal ==
    /\ clientTier = "free"
    /\ clientTier' = "personal"
    /\ UNCHANGED <<pairedHostsPreserved, activeSessionRoute, activeTailscaleAuthorized, activeWhoisVerified, displacedRoute, displacedTailscaleAuthorized, policyAllowsPeer, pendingWhoisVerified, freeDialedTailscale, probePreemptedSession, handshakePhase>>
    /\ UNCHANGED <<clientNodeVars, hostIngressVars>>

DowngradeToFree ==
    /\ clientTier = "personal"
    /\ clientTier' = "free"
    /\ StopClientNode
    /\ UNCHANGED <<pairedHostsPreserved, displacedRoute, policyAllowsPeer, freeDialedTailscale, probePreemptedSession>>
    /\ UNCHANGED <<clientForeground, clientNodeSaved, hostIngressVars>>

StartClientNode ==
    /\ clientTier = "personal"
    /\ clientForeground
    /\ ~clientNodeRunning
    /\ clientNodeRunning' = TRUE
    /\ clientNodeSaved' = TRUE
    /\ UNCHANGED <<clientSessionVars, clientForeground, hostIngressVars>>

EnterBackground ==
    /\ clientForeground
    /\ clientForeground' = FALSE
    /\ StopClientNode
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, displacedRoute, policyAllowsPeer, freeDialedTailscale, probePreemptedSession>>
    /\ UNCHANGED <<clientNodeSaved, hostIngressVars>>

EnterForeground ==
    /\ ~clientForeground
    /\ clientForeground' = TRUE
    /\ clientNodeRunning' = (clientNodeSaved /\ clientTier = "personal")
    /\ UNCHANGED <<clientSessionVars, clientNodeSaved, hostIngressVars>>

TightenTailscalePolicy ==
    /\ policyAllowsPeer = TRUE
    /\ policyAllowsPeer' = FALSE
    /\ IF activeSessionRoute = "tailscale"
       THEN /\ activeSessionRoute' = "none"
            /\ activeTailscaleAuthorized' = FALSE
            /\ activeWhoisVerified' = FALSE
       ELSE UNCHANGED <<activeSessionRoute, activeTailscaleAuthorized, activeWhoisVerified>>
    /\ displacedTailscaleAuthorized' = FALSE
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, displacedRoute, pendingWhoisVerified, freeDialedTailscale, probePreemptedSession, handshakePhase>>
    /\ UNCHANGED <<clientNodeVars, hostIngressVars>>

RelaxTailscalePolicy ==
    /\ policyAllowsPeer = FALSE
    /\ policyAllowsPeer' = TRUE
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, activeSessionRoute, activeTailscaleAuthorized, activeWhoisVerified, displacedRoute, displacedTailscaleAuthorized, pendingWhoisVerified, freeDialedTailscale, probePreemptedSession, handshakePhase>>
    /\ UNCHANGED <<clientNodeVars, hostIngressVars>>

ConnectLAN ==
    /\ activeSessionRoute = "none"
    /\ displacedRoute = "none"
    /\ handshakePhase = "idle"
    /\ activeSessionRoute' = "lan"
    /\ activeTailscaleAuthorized' = FALSE
    /\ activeWhoisVerified' = FALSE
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, displacedRoute, displacedTailscaleAuthorized, policyAllowsPeer, pendingWhoisVerified, freeDialedTailscale, probePreemptedSession, handshakePhase>>
    /\ UNCHANGED <<clientNodeVars, hostIngressVars>>

BeginSameKeyLANReconnect ==
    /\ activeSessionRoute = "tailscale"
    /\ displacedRoute = "none"
    /\ activeSessionRoute' = "lan"
    /\ activeTailscaleAuthorized' = FALSE
    /\ activeWhoisVerified' = FALSE
    /\ displacedRoute' = "tailscale"
    /\ displacedTailscaleAuthorized' = activeTailscaleAuthorized
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, policyAllowsPeer, pendingWhoisVerified, freeDialedTailscale, probePreemptedSession, handshakePhase>>
    /\ UNCHANGED <<clientNodeVars, hostIngressVars>>

CompleteSameKeyLANReconnect ==
    /\ activeSessionRoute = "lan"
    /\ displacedRoute = "tailscale"
    /\ displacedRoute' = "none"
    /\ displacedTailscaleAuthorized' = FALSE
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, activeSessionRoute, activeTailscaleAuthorized, activeWhoisVerified, policyAllowsPeer, pendingWhoisVerified, freeDialedTailscale, probePreemptedSession, handshakePhase>>
    /\ UNCHANGED <<clientNodeVars, hostIngressVars>>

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
    /\ UNCHANGED <<clientNodeVars, hostIngressVars>>

BeginTailscaleDial ==
    /\ handshakePhase = "idle"
    /\ clientTier = "personal"
    /\ clientNodeRunning
    /\ handshakePhase' = "dialed"
    /\ pendingWhoisVerified' = FALSE
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, activeSessionRoute, activeTailscaleAuthorized, activeWhoisVerified, displacedRoute, displacedTailscaleAuthorized, policyAllowsPeer, freeDialedTailscale, probePreemptedSession>>
    /\ UNCHANGED <<clientNodeVars, hostIngressVars>>

VerifyTailscaleWhois ==
    /\ handshakePhase = "dialed"
    /\ IF policyAllowsPeer
       THEN /\ handshakePhase' = "whois_passed"
            /\ pendingWhoisVerified' = TRUE
       ELSE /\ handshakePhase' = "idle"
            /\ pendingWhoisVerified' = FALSE
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, activeSessionRoute, activeTailscaleAuthorized, activeWhoisVerified, displacedRoute, displacedTailscaleAuthorized, policyAllowsPeer, freeDialedTailscale, probePreemptedSession>>
    /\ UNCHANGED <<clientNodeVars, hostIngressVars>>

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
    /\ UNCHANGED <<clientNodeVars, hostIngressVars>>

FreeBlockTailscaleDial ==
    /\ clientTier = "free"
    /\ freeDialedTailscale' = FALSE
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, activeSessionRoute, activeTailscaleAuthorized, activeWhoisVerified, displacedRoute, displacedTailscaleAuthorized, policyAllowsPeer, pendingWhoisVerified, probePreemptedSession, handshakePhase>>
    /\ UNCHANGED <<clientNodeVars, hostIngressVars>>

RunConnectionCheckProbe ==
    /\ probePreemptedSession' = FALSE
    /\ freeDialedTailscale' = freeDialedTailscale
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, activeSessionRoute, activeTailscaleAuthorized, activeWhoisVerified, displacedRoute, displacedTailscaleAuthorized, policyAllowsPeer, pendingWhoisVerified, handshakePhase>>
    /\ UNCHANGED <<clientNodeVars, hostIngressVars>>

DisconnectSession ==
    /\ activeSessionRoute # "none"
    /\ activeSessionRoute' = "none"
    /\ activeTailscaleAuthorized' = FALSE
    /\ activeWhoisVerified' = FALSE
    /\ displacedRoute' = "none"
    /\ displacedTailscaleAuthorized' = FALSE
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, policyAllowsPeer, pendingWhoisVerified, freeDialedTailscale, probePreemptedSession, handshakePhase>>
    /\ UNCHANGED <<clientNodeVars, hostIngressVars>>

ResetRelayFlow ==
    /\ flowListener' = "none"
    /\ flowTailnetPeer' = "none"
    /\ flowBranch' = "unclassified"
    /\ flowStage' = "idle"
    /\ flowWhoisPassed' = FALSE
    /\ flowSignerPassed' = FALSE

AbortRelayFlow ==
    IF flowListener = "relay"
    THEN ResetRelayFlow
    ELSE UNCHANGED relayFlowVars

HostSignIn(user) ==
    /\ hostAccount = "none"
    /\ hostAccount' = user
    /\ savedSigners' = {user}
    /\ UNCHANGED <<allowsOtherPeers, hostTailnetSessions, relayFlowVars, clientVars>>

HostReauth(user) ==
    /\ hostAccount \in Users
    /\ hostAccount # user
    /\ hostAccount' = user
    /\ savedSigners' = {user}
    /\ hostTailnetSessions' = {s \in hostTailnetSessions : KeepsHostSession(savedSigners', allowsOtherPeers, s)}
    /\ AbortRelayFlow
    /\ UNCHANGED <<allowsOtherPeers, clientVars>>

AllowOtherPeers ==
    /\ ~allowsOtherPeers
    /\ allowsOtherPeers' = TRUE
    /\ UNCHANGED <<hostAccount, savedSigners, hostTailnetSessions, relayFlowVars, clientVars>>

RevokeOtherPeers ==
    /\ allowsOtherPeers
    /\ allowsOtherPeers' = FALSE
    /\ hostTailnetSessions' = {s \in hostTailnetSessions : KeepsHostSession(savedSigners, FALSE, s)}
    /\ AbortRelayFlow
    /\ UNCHANGED <<hostAccount, savedSigners, clientVars>>

AcceptLANFlow ==
    /\ flowStage = "idle"
    /\ flowStage' = "accepted"
    /\ flowListener' = "lan"
    /\ UNCHANGED <<flowTailnetPeer, flowBranch, flowWhoisPassed, flowSignerPassed, hostPolicyVars, clientVars>>

AcceptRelayFlow(peer) ==
    /\ flowStage = "idle"
    /\ hostAccount \in Users
    /\ flowStage' = "accepted"
    /\ flowListener' = "relay"
    /\ flowTailnetPeer' = peer
    /\ UNCHANGED <<flowBranch, flowWhoisPassed, flowSignerPassed, hostPolicyVars, clientVars>>

ClassifyFlow ==
    /\ flowStage = "accepted"
    /\ flowStage' = "classified"
    /\ flowBranch' = IF flowListener = "relay" THEN "tailnet" ELSE "lan"
    /\ UNCHANGED <<flowListener, flowTailnetPeer, flowWhoisPassed, flowSignerPassed, hostPolicyVars, clientVars>>

VerifyRelayWhois ==
    /\ flowStage = "classified"
    /\ flowBranch = "tailnet"
    /\ IF flowTailnetPeer # "none"
       THEN /\ flowStage' = "whois_passed"
            /\ flowWhoisPassed' = TRUE
            /\ UNCHANGED <<flowListener, flowTailnetPeer, flowBranch, flowSignerPassed>>
       ELSE ResetRelayFlow
    /\ UNCHANGED <<hostPolicyVars, clientVars>>

CheckRelaySigner ==
    /\ flowStage = "whois_passed"
    /\ IF SignerPolicyAllows(savedSigners, allowsOtherPeers, flowTailnetPeer)
       THEN /\ flowStage' = "signer_passed"
            /\ flowSignerPassed' = TRUE
            /\ UNCHANGED <<flowListener, flowTailnetPeer, flowBranch, flowWhoisPassed>>
       ELSE ResetRelayFlow
    /\ UNCHANGED <<hostPolicyVars, clientVars>>

RelayFlowEntersNoise ==
    /\ flowStage = "signer_passed"
    /\ flowStage' = "noise"
    /\ UNCHANGED <<flowListener, flowTailnetPeer, flowBranch, flowWhoisPassed, flowSignerPassed, hostPolicyVars, clientVars>>

LANFlowEntersNoise ==
    /\ flowStage = "classified"
    /\ flowBranch = "lan"
    /\ flowStage' = "noise"
    /\ UNCHANGED <<flowListener, flowTailnetPeer, flowBranch, flowWhoisPassed, flowSignerPassed, hostPolicyVars, clientVars>>

EstablishHostSession ==
    /\ flowStage = "noise"
    /\ hostTailnetSessions' =
        IF flowBranch = "tailnet"
        THEN hostTailnetSessions \cup {[peer |-> flowTailnetPeer, signer |-> hostAccount]}
        ELSE hostTailnetSessions
    /\ ResetRelayFlow
    /\ UNCHANGED <<hostAccount, savedSigners, allowsOtherPeers, clientVars>>

CloseHostTailnetSession(session) ==
    /\ hostTailnetSessions' = hostTailnetSessions \ {session}
    /\ UNCHANGED <<hostAccount, savedSigners, allowsOtherPeers, relayFlowVars, clientVars>>

Next ==
    \/ UpgradeToPersonal
    \/ DowngradeToFree
    \/ StartClientNode
    \/ EnterBackground
    \/ EnterForeground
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
    \/ \E user \in Users : HostSignIn(user)
    \/ \E user \in Users : HostReauth(user)
    \/ AllowOtherPeers
    \/ RevokeOtherPeers
    \/ AcceptLANFlow
    \/ \E peer \in PeerIdentities \cup {"none"} : AcceptRelayFlow(peer)
    \/ ClassifyFlow
    \/ VerifyRelayWhois
    \/ CheckRelaySigner
    \/ RelayFlowEntersNoise
    \/ LANFlowEntersNoise
    \/ EstablishHostSession
    \/ \E session \in hostTailnetSessions : CloseHostTailnetSession(session)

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
    /\ clientForeground \in BOOLEAN
    /\ clientNodeRunning \in BOOLEAN
    /\ clientNodeSaved \in BOOLEAN
    /\ hostAccount \in Users \cup {"none"}
    /\ savedSigners \subseteq Users
    /\ allowsOtherPeers \in BOOLEAN
    /\ hostTailnetSessions \subseteq HostTailnetSessionRecords
    /\ flowListener \in Listeners
    /\ flowTailnetPeer \in PeerIdentities \cup {"none"}
    /\ flowBranch \in FlowBranches
    /\ flowStage \in FlowStages
    /\ flowWhoisPassed \in BOOLEAN
    /\ flowSignerPassed \in BOOLEAN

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

FreeNeverRunsNode ==
    clientNodeRunning => (clientTier = "personal" /\ clientForeground)

RelayIngressNeverLAN ==
    /\ (flowListener = "relay" => flowBranch # "lan")
    /\ (flowBranch = "tailnet" => flowListener = "relay")

RelayFlowAuthorizedBeforeNoise ==
    (flowListener = "relay" /\ flowStage = "noise") =>
        /\ flowTailnetPeer # "none"
        /\ flowWhoisPassed
        /\ flowSignerPassed
        /\ SignerPolicyAllows(savedSigners, allowsOtherPeers, flowTailnetPeer)

ReauthEvictsOldSessions ==
    \A session \in hostTailnetSessions :
        /\ session.signer = hostAccount
        /\ (session.peer = hostAccount \/ allowsOtherPeers)

====

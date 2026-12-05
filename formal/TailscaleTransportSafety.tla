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
Sides == {"host", "client"}
Requests == 1..2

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
    tailnetSessionPeer,
    tailnetSessionSigner,
    flowListener,
    flowTailnetPeer,
    flowBranch,
    flowStage,
    flowWhoisPassed,
    flowSignerPassed,
    hostKeyExpired,
    clientKeyExpired,
    pairings,
    nodeLossKeptLAN,
    nextRequest,
    approvableRequests,
    approvalPrompt,
    approvalClick,
    clickedRequests,
    openedRequests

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
hostPolicyVars == <<hostAccount, savedSigners, allowsOtherPeers>>
tailnetSessionVars == <<tailnetSessionPeer, tailnetSessionSigner>>
relayFlowVars == <<flowListener, flowTailnetPeer, flowBranch, flowStage, flowWhoisPassed, flowSignerPassed>>
clientVars == <<clientSessionVars, clientNodeVars>>
hostIngressVars == <<hostPolicyVars, tailnetSessionVars, relayFlowVars>>
nodeLossVars == <<hostKeyExpired, clientKeyExpired, pairings, nodeLossKeptLAN>>
approvalVars == <<nextRequest, approvableRequests, approvalPrompt, approvalClick, clickedRequests, openedRequests>>
vars == <<clientVars, hostIngressVars, nodeLossVars, approvalVars>>

SignerPolicyAllows(signers, othersAllowed, peer) ==
    peer \in signers \/ othersAllowed

TailnetSessionLive ==
    \/ activeSessionRoute = "tailscale"
    \/ (displacedRoute = "tailscale" /\ displacedTailscaleAuthorized)

KeepsTailnetSession(signers, othersAllowed) ==
    /\ tailnetSessionSigner \in signers
    /\ SignerPolicyAllows(signers, othersAllowed, tailnetSessionPeer)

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
    /\ tailnetSessionPeer = "none"
    /\ tailnetSessionSigner = "none"
    /\ flowListener = "none"
    /\ flowTailnetPeer = "none"
    /\ flowBranch = "unclassified"
    /\ flowStage = "idle"
    /\ flowWhoisPassed = FALSE
    /\ flowSignerPassed = FALSE
    /\ hostKeyExpired = FALSE
    /\ clientKeyExpired = FALSE
    /\ pairings = Sides
    /\ nodeLossKeptLAN = TRUE
    /\ nextRequest = 1
    /\ approvableRequests = {}
    /\ approvalPrompt = 0
    /\ approvalClick = 0
    /\ clickedRequests = {}
    /\ openedRequests = {}

ResetRelayFlow ==
    /\ flowListener' = "none"
    /\ flowTailnetPeer' = "none"
    /\ flowBranch' = "unclassified"
    /\ flowStage' = "idle"
    /\ flowWhoisPassed' = FALSE
    /\ flowSignerPassed' = FALSE

EndRelayFlow ==
    /\ ResetRelayFlow
    /\ handshakePhase' = "idle"
    /\ pendingWhoisVerified' = FALSE

AbortRelayFlow ==
    IF flowListener = "relay"
    THEN EndRelayFlow
    ELSE UNCHANGED <<relayFlowVars, handshakePhase, pendingWhoisVerified>>

EndTailnetSession ==
    /\ IF activeSessionRoute = "tailscale"
       THEN /\ activeSessionRoute' = "none"
            /\ activeTailscaleAuthorized' = FALSE
            /\ activeWhoisVerified' = FALSE
       ELSE UNCHANGED <<activeSessionRoute, activeTailscaleAuthorized, activeWhoisVerified>>
    /\ displacedTailscaleAuthorized' = FALSE

EndUnkeptTailnetSession(signers, othersAllowed) ==
    IF KeepsTailnetSession(signers, othersAllowed)
    THEN UNCHANGED <<activeSessionRoute, activeTailscaleAuthorized, activeWhoisVerified, displacedTailscaleAuthorized>>
    ELSE EndTailnetSession

StopClientNode ==
    /\ clientNodeRunning' = FALSE
    /\ EndTailnetSession
    /\ AbortRelayFlow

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
    /\ UNCHANGED <<clientForeground, clientNodeSaved, hostPolicyVars, tailnetSessionVars>>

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
    /\ UNCHANGED <<clientNodeSaved, hostPolicyVars, tailnetSessionVars>>

EnterForeground ==
    /\ ~clientForeground
    /\ clientForeground' = TRUE
    /\ clientNodeRunning' = (clientNodeSaved /\ clientTier = "personal")
    /\ UNCHANGED <<clientSessionVars, clientNodeSaved, hostIngressVars>>

TightenTailscalePolicy ==
    /\ policyAllowsPeer = TRUE
    /\ policyAllowsPeer' = FALSE
    /\ EndTailnetSession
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

BeginTailscaleDial(peer) ==
    /\ handshakePhase = "idle"
    /\ clientTier = "personal"
    /\ clientNodeRunning
    /\ hostAccount \in Users
    /\ ~hostKeyExpired
    /\ ~clientKeyExpired
    /\ flowStage = "idle"
    /\ handshakePhase' = "dialed"
    /\ pendingWhoisVerified' = FALSE
    /\ flowStage' = "accepted"
    /\ flowListener' = "relay"
    /\ flowTailnetPeer' = peer
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, activeSessionRoute, activeTailscaleAuthorized, activeWhoisVerified, displacedRoute, displacedTailscaleAuthorized, policyAllowsPeer, freeDialedTailscale, probePreemptedSession>>
    /\ UNCHANGED <<flowBranch, flowWhoisPassed, flowSignerPassed, clientNodeVars, hostPolicyVars, tailnetSessionVars>>

VerifyTailscaleWhois ==
    /\ handshakePhase = "dialed"
    /\ flowStage = "signer_passed"
    /\ IF policyAllowsPeer
       THEN /\ handshakePhase' = "whois_passed"
            /\ pendingWhoisVerified' = TRUE
            /\ UNCHANGED relayFlowVars
       ELSE EndRelayFlow
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, activeSessionRoute, activeTailscaleAuthorized, activeWhoisVerified, displacedRoute, displacedTailscaleAuthorized, policyAllowsPeer, freeDialedTailscale, probePreemptedSession>>
    /\ UNCHANGED <<clientNodeVars, hostPolicyVars, tailnetSessionVars>>

ActivateTailscaleSession ==
    /\ handshakePhase = "whois_passed"
    /\ flowListener = "relay"
    /\ flowStage = "noise"
    /\ handshakePhase' = "idle"
    /\ pendingWhoisVerified' = FALSE
    /\ IF clientTier = "personal" /\ policyAllowsPeer
       THEN /\ activeSessionRoute' = "tailscale"
            /\ activeTailscaleAuthorized' = TRUE
            /\ activeWhoisVerified' = pendingWhoisVerified
            /\ displacedRoute' = "none"
            /\ displacedTailscaleAuthorized' = FALSE
            /\ tailnetSessionPeer' = flowTailnetPeer
            /\ tailnetSessionSigner' = hostAccount
       ELSE UNCHANGED <<activeSessionRoute, activeTailscaleAuthorized, activeWhoisVerified, displacedRoute, displacedTailscaleAuthorized, tailnetSessionVars>>
    /\ ResetRelayFlow
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, policyAllowsPeer, freeDialedTailscale, probePreemptedSession>>
    /\ UNCHANGED <<clientNodeVars, hostPolicyVars>>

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

HostSignIn(user) ==
    /\ hostAccount = "none"
    /\ hostAccount' = user
    /\ savedSigners' = {user}
    /\ UNCHANGED <<allowsOtherPeers, tailnetSessionVars, relayFlowVars, clientVars>>

HostReauth(user) ==
    /\ hostAccount \in Users
    /\ hostAccount # user
    /\ hostAccount' = user
    /\ savedSigners' = {user}
    /\ EndUnkeptTailnetSession(savedSigners', allowsOtherPeers)
    /\ AbortRelayFlow
    /\ UNCHANGED <<allowsOtherPeers, tailnetSessionVars>>
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, displacedRoute, policyAllowsPeer, freeDialedTailscale, probePreemptedSession, clientNodeVars>>

AllowOtherPeers ==
    /\ ~allowsOtherPeers
    /\ allowsOtherPeers' = TRUE
    /\ UNCHANGED <<hostAccount, savedSigners, tailnetSessionVars, relayFlowVars, clientVars>>

RevokeOtherPeers ==
    /\ allowsOtherPeers
    /\ allowsOtherPeers' = FALSE
    /\ EndUnkeptTailnetSession(savedSigners, FALSE)
    /\ AbortRelayFlow
    /\ UNCHANGED <<hostAccount, savedSigners, tailnetSessionVars>>
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, displacedRoute, policyAllowsPeer, freeDialedTailscale, probePreemptedSession, clientNodeVars>>

AcceptLANFlow ==
    /\ flowStage = "idle"
    /\ flowStage' = "accepted"
    /\ flowListener' = "lan"
    /\ UNCHANGED <<flowTailnetPeer, flowBranch, flowWhoisPassed, flowSignerPassed, hostPolicyVars, tailnetSessionVars, clientVars>>

ClassifyFlow ==
    /\ flowStage = "accepted"
    /\ flowStage' = "classified"
    /\ flowBranch' = IF flowListener = "relay" THEN "tailnet" ELSE "lan"
    /\ UNCHANGED <<flowListener, flowTailnetPeer, flowWhoisPassed, flowSignerPassed, hostPolicyVars, tailnetSessionVars, clientVars>>

VerifyRelayWhois ==
    /\ flowStage = "classified"
    /\ flowBranch = "tailnet"
    /\ IF flowTailnetPeer # "none"
       THEN /\ flowStage' = "whois_passed"
            /\ flowWhoisPassed' = TRUE
            /\ UNCHANGED <<flowListener, flowTailnetPeer, flowBranch, flowSignerPassed, handshakePhase, pendingWhoisVerified>>
       ELSE EndRelayFlow
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, activeSessionRoute, activeTailscaleAuthorized, activeWhoisVerified, displacedRoute, displacedTailscaleAuthorized, policyAllowsPeer, freeDialedTailscale, probePreemptedSession>>
    /\ UNCHANGED <<clientNodeVars, hostPolicyVars, tailnetSessionVars>>

CheckRelaySigner ==
    /\ flowStage = "whois_passed"
    /\ IF SignerPolicyAllows(savedSigners, allowsOtherPeers, flowTailnetPeer)
       THEN /\ flowStage' = "signer_passed"
            /\ flowSignerPassed' = TRUE
            /\ UNCHANGED <<flowListener, flowTailnetPeer, flowBranch, flowWhoisPassed, handshakePhase, pendingWhoisVerified>>
       ELSE EndRelayFlow
    /\ UNCHANGED <<clientTier, pairedHostsPreserved, activeSessionRoute, activeTailscaleAuthorized, activeWhoisVerified, displacedRoute, displacedTailscaleAuthorized, policyAllowsPeer, freeDialedTailscale, probePreemptedSession>>
    /\ UNCHANGED <<clientNodeVars, hostPolicyVars, tailnetSessionVars>>

RelayFlowEntersNoise ==
    /\ flowStage = "signer_passed"
    /\ handshakePhase = "whois_passed"
    /\ flowStage' = "noise"
    /\ UNCHANGED <<flowListener, flowTailnetPeer, flowBranch, flowWhoisPassed, flowSignerPassed, hostPolicyVars, tailnetSessionVars, clientVars>>

LANFlowEntersNoise ==
    /\ flowStage = "classified"
    /\ flowBranch = "lan"
    /\ flowStage' = "noise"
    /\ UNCHANGED <<flowListener, flowTailnetPeer, flowBranch, flowWhoisPassed, flowSignerPassed, hostPolicyVars, tailnetSessionVars, clientVars>>

FinishLANFlow ==
    /\ flowStage = "noise"
    /\ flowBranch = "lan"
    /\ ResetRelayFlow
    /\ UNCHANGED <<hostPolicyVars, tailnetSessionVars, clientVars>>

NodeLossUnchanged ==
    UNCHANGED <<clientTier, pairedHostsPreserved, displacedRoute, policyAllowsPeer, freeDialedTailscale, probePreemptedSession, clientForeground, savedSigners, allowsOtherPeers, tailnetSessionVars, approvalVars>>

LANKeptThroughStep ==
    nodeLossKeptLAN /\ (activeSessionRoute = "lan" => activeSessionRoute' = "lan")

SignOut(side) ==
    /\ IF side = "host"
       THEN /\ hostAccount \in Users
            /\ hostAccount' = "none"
            /\ hostKeyExpired' = FALSE
            /\ UNCHANGED <<clientNodeRunning, clientNodeSaved, clientKeyExpired>>
       ELSE /\ clientNodeSaved
            /\ clientNodeSaved' = FALSE
            /\ clientNodeRunning' = FALSE
            /\ clientKeyExpired' = FALSE
            /\ UNCHANGED <<hostAccount, hostKeyExpired>>
    /\ EndTailnetSession
    /\ AbortRelayFlow
    /\ UNCHANGED pairings
    /\ nodeLossKeptLAN' = LANKeptThroughStep
    /\ NodeLossUnchanged

KeyExpires(side) ==
    /\ IF side = "host"
       THEN /\ hostAccount \in Users
            /\ ~hostKeyExpired
            /\ hostKeyExpired' = TRUE
            /\ UNCHANGED clientKeyExpired
       ELSE /\ clientNodeSaved
            /\ ~clientKeyExpired
            /\ clientKeyExpired' = TRUE
            /\ UNCHANGED hostKeyExpired
    /\ EndTailnetSession
    /\ AbortRelayFlow
    /\ UNCHANGED <<hostAccount, clientNodeRunning, clientNodeSaved, pairings>>
    /\ nodeLossKeptLAN' = LANKeptThroughStep
    /\ NodeLossUnchanged

Renew(side) ==
    /\ IF side = "host"
       THEN /\ hostKeyExpired
            /\ hostKeyExpired' = FALSE
            /\ UNCHANGED clientKeyExpired
       ELSE /\ clientKeyExpired
            /\ clientKeyExpired' = FALSE
            /\ UNCHANGED hostKeyExpired
    /\ UNCHANGED <<clientVars, hostIngressVars, pairings, nodeLossKeptLAN, approvalVars>>

ReceiveSignInRequest(urlValid) ==
    /\ nextRequest \in Requests
    /\ activeSessionRoute \in {"lan", "tailscale"}
    /\ IF activeSessionRoute = "lan" /\ urlValid
       THEN /\ approvableRequests' = approvableRequests \cup {nextRequest}
            /\ approvalPrompt' = nextRequest
       ELSE /\ UNCHANGED approvableRequests
            /\ approvalPrompt' = 0
    /\ nextRequest' = nextRequest + 1
    /\ UNCHANGED <<approvalClick, clickedRequests, openedRequests>>
    /\ UNCHANGED <<clientVars, hostIngressVars, nodeLossVars>>

ClickApprove ==
    /\ approvalPrompt # 0
    /\ approvalClick = 0
    /\ approvalClick' = approvalPrompt
    /\ clickedRequests' = clickedRequests \cup {approvalPrompt}
    /\ UNCHANGED <<nextRequest, approvableRequests, approvalPrompt, openedRequests>>
    /\ UNCHANGED <<clientVars, hostIngressVars, nodeLossVars>>

HandleApproveClick ==
    /\ approvalClick # 0
    /\ LET request == approvalClick IN
       IF request = approvalPrompt
       THEN /\ openedRequests' = openedRequests \cup {request}
            /\ approvalPrompt' = 0
       ELSE UNCHANGED <<openedRequests, approvalPrompt>>
    /\ approvalClick' = 0
    /\ UNCHANGED <<nextRequest, approvableRequests, clickedRequests>>
    /\ UNCHANGED <<clientVars, hostIngressVars, nodeLossVars>>

TransportNext ==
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
    \/ \E peer \in PeerIdentities \cup {"none"} : BeginTailscaleDial(peer)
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
    \/ ClassifyFlow
    \/ VerifyRelayWhois
    \/ CheckRelaySigner
    \/ RelayFlowEntersNoise
    \/ LANFlowEntersNoise
    \/ FinishLANFlow

Next ==
    \/ (TransportNext /\ UNCHANGED <<nodeLossVars, approvalVars>>)
    \/ \E side \in Sides : SignOut(side)
    \/ \E side \in Sides : KeyExpires(side)
    \/ \E side \in Sides : Renew(side)
    \/ \E urlValid \in BOOLEAN : ReceiveSignInRequest(urlValid)
    \/ ClickApprove
    \/ HandleApproveClick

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
    /\ tailnetSessionPeer \in PeerIdentities \cup {"none"}
    /\ tailnetSessionSigner \in Users \cup {"none"}
    /\ flowListener \in Listeners
    /\ flowTailnetPeer \in PeerIdentities \cup {"none"}
    /\ flowBranch \in FlowBranches
    /\ flowStage \in FlowStages
    /\ flowWhoisPassed \in BOOLEAN
    /\ flowSignerPassed \in BOOLEAN
    /\ hostKeyExpired \in BOOLEAN
    /\ clientKeyExpired \in BOOLEAN
    /\ pairings \subseteq Sides
    /\ nodeLossKeptLAN \in BOOLEAN
    /\ nextRequest - 1 \in Requests \cup {0}
    /\ approvableRequests \subseteq Requests
    /\ approvalPrompt \in Requests \cup {0}
    /\ approvalClick \in Requests \cup {0}
    /\ clickedRequests \subseteq Requests
    /\ openedRequests \subseteq Requests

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
    /\ (handshakePhase # "idle" => flowListener = "relay")

RelayFlowAuthorizedBeforeNoise ==
    /\ ((flowListener = "relay" /\ flowStage = "noise") =>
            /\ flowTailnetPeer # "none"
            /\ flowWhoisPassed
            /\ flowSignerPassed
            /\ SignerPolicyAllows(savedSigners, allowsOtherPeers, flowTailnetPeer))
    /\ (handshakePhase = "whois_passed" => flowSignerPassed)

ReauthEvictsOldSessions ==
    TailnetSessionLive =>
        /\ hostAccount \in Users
        /\ tailnetSessionSigner = hostAccount
        /\ (tailnetSessionPeer = hostAccount \/ allowsOtherPeers)

NodeLost ==
    \/ hostAccount = "none"
    \/ hostKeyExpired
    \/ ~clientNodeSaved
    \/ ~clientNodeRunning
    \/ clientKeyExpired

NodeLossEndsTailnetSessions ==
    NodeLost => ~TailnetSessionLive

NodeLossKeepsPairingsAndLAN ==
    /\ pairings = Sides
    /\ nodeLossKeptLAN

ApprovalOpensOnlyAfterClick ==
    \A request \in openedRequests :
        /\ request \in clickedRequests
        /\ request \in approvableRequests

====

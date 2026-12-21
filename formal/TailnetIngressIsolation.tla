---- MODULE TailnetIngressIsolation ----
EXTENDS Naturals

Listeners == {"none", "network", "tailnetRelay"}
IPClasses == {"none", "lan", "tailscale"}
Decisions == {"unclassified", "localNetwork", "verifyEmbeddedTailnetPeer", "rejectTailnetPeer"}
Stages == {"idle", "accepted", "classified", "whois_passed", "noise", "rejected"}
NodeIDs == {"none", "embeddedPeer"}

VARIABLES
    embeddedTailnetRunning,
    flowListener,
    sourceIPClass,
    flowDecision,
    flowStage,
    whoisQueried,
    whoisApproved,
    attributedNodeID

vars == <<
    embeddedTailnetRunning,
    flowListener,
    sourceIPClass,
    flowDecision,
    flowStage,
    whoisQueried,
    whoisApproved,
    attributedNodeID
>>

Init ==
    /\ embeddedTailnetRunning = FALSE
    /\ flowListener = "none"
    /\ sourceIPClass = "none"
    /\ flowDecision = "unclassified"
    /\ flowStage = "idle"
    /\ whoisQueried = FALSE
    /\ whoisApproved = FALSE
    /\ attributedNodeID = "none"

ToggleEmbeddedTailnet ==
    /\ embeddedTailnetRunning' = ~embeddedTailnetRunning
    /\ UNCHANGED <<flowListener, sourceIPClass, flowDecision, flowStage, whoisQueried, whoisApproved, attributedNodeID>>

AcceptIncoming(listener, ipClass) ==
    /\ flowStage = "idle"
    /\ listener \in {"network", "tailnetRelay"}
    /\ ipClass \in IPClasses
    /\ flowListener' = listener
    /\ sourceIPClass' = ipClass
    /\ flowDecision' = "unclassified"
    /\ flowStage' = "accepted"
    /\ whoisQueried' = FALSE
    /\ whoisApproved' = FALSE
    /\ attributedNodeID' = "none"
    /\ UNCHANGED embeddedTailnetRunning

ClassifyIngress ==
    /\ flowStage = "accepted"
    /\ flowDecision' =
        IF flowListener = "tailnetRelay"
        THEN IF sourceIPClass = "tailscale"
             THEN "verifyEmbeddedTailnetPeer"
             ELSE "rejectTailnetPeer"
        ELSE IF sourceIPClass = "tailscale"
             THEN "rejectTailnetPeer"
             ELSE "localNetwork"
    /\ flowStage' =
        IF flowDecision' = "rejectTailnetPeer"
        THEN "rejected"
        ELSE "classified"
    /\ UNCHANGED <<embeddedTailnetRunning, flowListener, sourceIPClass, whoisQueried, whoisApproved, attributedNodeID>>

RunEmbeddedWhois(allowed) ==
    /\ flowStage = "classified"
    /\ flowDecision = "verifyEmbeddedTailnetPeer"
    /\ embeddedTailnetRunning
    /\ whoisQueried' = TRUE
    /\ whoisApproved' = allowed
    /\ flowStage' = IF allowed THEN "whois_passed" ELSE "rejected"
    /\ UNCHANGED <<embeddedTailnetRunning, flowListener, sourceIPClass, flowDecision, attributedNodeID>>

FailWhoisUnavailable ==
    /\ flowStage = "classified"
    /\ flowDecision = "verifyEmbeddedTailnetPeer"
    /\ ~embeddedTailnetRunning
    /\ flowStage' = "rejected"
    /\ UNCHANGED <<embeddedTailnetRunning, flowListener, sourceIPClass, flowDecision, whoisQueried, whoisApproved, attributedNodeID>>

EnterLocalNetworkNoise ==
    /\ flowStage = "classified"
    /\ flowDecision = "localNetwork"
    /\ flowStage' = "noise"
    /\ UNCHANGED <<embeddedTailnetRunning, flowListener, sourceIPClass, flowDecision, whoisQueried, whoisApproved, attributedNodeID>>

EnterTailnetNoiseAndAttributePeer ==
    /\ flowStage = "whois_passed"
    /\ flowDecision = "verifyEmbeddedTailnetPeer"
    /\ flowStage' = "noise"
    /\ attributedNodeID' = "embeddedPeer"
    /\ UNCHANGED <<embeddedTailnetRunning, flowListener, sourceIPClass, flowDecision, whoisQueried, whoisApproved>>

ResetFlow ==
    /\ flowStage \in {"noise", "rejected"}
    /\ flowListener' = "none"
    /\ sourceIPClass' = "none"
    /\ flowDecision' = "unclassified"
    /\ flowStage' = "idle"
    /\ whoisQueried' = FALSE
    /\ whoisApproved' = FALSE
    /\ attributedNodeID' = "none"
    /\ UNCHANGED embeddedTailnetRunning

Next ==
    \/ ToggleEmbeddedTailnet
    \/ \E listener \in {"network", "tailnetRelay"}, ipClass \in IPClasses : AcceptIncoming(listener, ipClass)
    \/ ClassifyIngress
    \/ \E allowed \in BOOLEAN : RunEmbeddedWhois(allowed)
    \/ FailWhoisUnavailable
    \/ EnterLocalNetworkNoise
    \/ EnterTailnetNoiseAndAttributePeer
    \/ ResetFlow

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ embeddedTailnetRunning \in BOOLEAN
    /\ flowListener \in Listeners
    /\ sourceIPClass \in IPClasses
    /\ flowDecision \in Decisions
    /\ flowStage \in Stages
    /\ whoisQueried \in BOOLEAN
    /\ whoisApproved \in BOOLEAN
    /\ attributedNodeID \in NodeIDs

OnlyRelayQueriesEmbeddedWhois ==
    (flowDecision = "verifyEmbeddedTailnetPeer" \/ whoisQueried \/ whoisApproved) =>
        (flowListener = "tailnetRelay" /\ sourceIPClass = "tailscale")

NetworkListenerNeverAllowsTailscaleAsLAN ==
    (flowListener = "network" /\ sourceIPClass = "tailscale") =>
        flowDecision # "localNetwork"

NetworkTailscaleNeverReachesNoise ==
    (flowListener = "network" /\ sourceIPClass = "tailscale") =>
        (flowStage # "noise" /\ attributedNodeID = "none")

RelayIngressNeverTakesLocalNetwork ==
    flowListener = "tailnetRelay" =>
        /\ flowDecision # "localNetwork"
        /\ (flowStage = "noise" => (sourceIPClass = "tailscale" /\ whoisQueried /\ whoisApproved))

NodeIDAttributionRequiresRelayWhois ==
    attributedNodeID # "none" =>
        (flowListener = "tailnetRelay" /\ sourceIPClass = "tailscale" /\ whoisQueried /\ whoisApproved)

====

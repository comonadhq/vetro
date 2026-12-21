---- MODULE HostSession ----
EXTENDS Naturals, FiniteSets

Clients == {"c1", "c2"}
ActiveValues == Clients \cup {"none"}
TicketIds == {1, 2}

VARIABLES
    hosting,
    pairingVisible,
    issuedTickets,
    activeTickets,
    invalidatedTickets,
    consumedTickets,
    pairedPeers,
    revokedPeers,
    pendingReconnects,
    activePeer,
    sessionHold,
    inputEnabled,
    lastError

vars == <<hosting, pairingVisible, issuedTickets, activeTickets, invalidatedTickets, consumedTickets, pairedPeers, revokedPeers, pendingReconnects, activePeer, sessionHold, inputEnabled, lastError>>

Init ==
    /\ hosting = TRUE
    /\ pairingVisible = TRUE
    /\ issuedTickets = {1}
    /\ activeTickets = {1}
    /\ invalidatedTickets = {}
    /\ consumedTickets = {}
    /\ pairedPeers = {}
    /\ revokedPeers = {}
    /\ pendingReconnects = {}
    /\ activePeer = "none"
    /\ sessionHold = "none"
    /\ inputEnabled = TRUE
    /\ lastError = "none"

IssueTicket ==
    /\ hosting = TRUE
    /\ \E t \in TicketIds :
        /\ t \notin issuedTickets
        /\ pairingVisible' = TRUE
        /\ issuedTickets' = issuedTickets \cup {t}
        /\ invalidatedTickets' = invalidatedTickets \cup activeTickets
        /\ activeTickets' = {t}
        /\ UNCHANGED <<hosting, consumedTickets, pairedPeers, revokedPeers, pendingReconnects, activePeer, sessionHold, inputEnabled, lastError>>

DismissPairing ==
    /\ hosting = TRUE
    /\ pairingVisible = TRUE
    /\ pairingVisible' = FALSE
    /\ invalidatedTickets' = invalidatedTickets \cup activeTickets
    /\ activeTickets' = {}
    /\ UNCHANGED <<hosting, issuedTickets, consumedTickets, pairedPeers, revokedPeers, pendingReconnects, activePeer, sessionHold, inputEnabled, lastError>>

ExpireTicket ==
    /\ activeTickets # {}
    /\ invalidatedTickets' = invalidatedTickets \cup activeTickets
    /\ activeTickets' = {}
    /\ lastError' = "expired"
    /\ UNCHANGED <<hosting, pairingVisible, issuedTickets, consumedTickets, pairedPeers, revokedPeers, pendingReconnects, activePeer, sessionHold, inputEnabled>>

PairClient(c) ==
    /\ hosting = TRUE
    /\ c \in Clients
    /\ c \notin revokedPeers
    /\ \E t \in activeTickets :
        /\ t \notin consumedTickets
        /\ t \notin invalidatedTickets
        /\ (activePeer = "none" \/ activePeer = c)
        /\ pendingReconnects \subseteq {c}
        /\ consumedTickets' = consumedTickets \cup {t}
        /\ activeTickets' = activeTickets \ {t}
        /\ pairedPeers' = pairedPeers \cup {c}
        /\ activePeer' = c
        /\ sessionHold' = c
        /\ lastError' = "none"
        /\ UNCHANGED <<hosting, pairingVisible, issuedTickets, invalidatedTickets, revokedPeers, pendingReconnects, inputEnabled>>

PairClientSaveFails(c) ==
    /\ hosting = TRUE
    /\ \E t \in activeTickets :
        /\ t \notin consumedTickets
        /\ t \notin invalidatedTickets
        /\ consumedTickets' = consumedTickets \cup {t}
        /\ activeTickets' = activeTickets \ {t}
        /\ lastError' = "saveFailed"
        /\ UNCHANGED <<hosting, pairingVisible, issuedTickets, invalidatedTickets, pairedPeers, revokedPeers, pendingReconnects, activePeer, sessionHold, inputEnabled>>

StartReconnect(c) ==
    /\ hosting = TRUE
    /\ c \in Clients
    /\ c \notin revokedPeers
    /\ c \in pairedPeers
    /\ (activePeer = "none" \/ activePeer = c)
    /\ pendingReconnects \subseteq {c}
    /\ pendingReconnects' = pendingReconnects \cup {c}
    /\ lastError' = "none"
    /\ UNCHANGED <<hosting, pairingVisible, issuedTickets, activeTickets, invalidatedTickets, consumedTickets, pairedPeers, revokedPeers, activePeer, sessionHold, inputEnabled>>

FinishReconnect(c) ==
    /\ hosting = TRUE
    /\ c \in pendingReconnects
    /\ (activePeer = "none" \/ activePeer = c)
    /\ activePeer' = c
    /\ sessionHold' = c
    /\ pendingReconnects' = pendingReconnects \ {c}
    /\ lastError' = "none"
    /\ UNCHANGED <<hosting, pairingVisible, issuedTickets, activeTickets, invalidatedTickets, consumedTickets, pairedPeers, revokedPeers, inputEnabled>>

RejectBusyClient(c) ==
    /\ hosting = TRUE
    /\ c \in Clients
    /\ c \notin revokedPeers
    /\ c \in pairedPeers
    /\ activePeer # "none"
    /\ activePeer # c
    /\ lastError' = "hostBusy"
    /\ UNCHANGED <<hosting, pairingVisible, issuedTickets, activeTickets, invalidatedTickets, consumedTickets, pairedPeers, revokedPeers, pendingReconnects, activePeer, sessionHold, inputEnabled>>

ToggleViewOnly ==
    /\ inputEnabled' = ~inputEnabled
    /\ UNCHANGED <<hosting, pairingVisible, issuedTickets, activeTickets, invalidatedTickets, consumedTickets, pairedPeers, revokedPeers, pendingReconnects, activePeer, sessionHold, lastError>>

ReceiveInput ==
    /\ hosting = TRUE
    /\ activePeer # "none"
    /\ inputEnabled = TRUE
    /\ lastError' = "none"
    /\ UNCHANGED <<hosting, pairingVisible, issuedTickets, activeTickets, invalidatedTickets, consumedTickets, pairedPeers, revokedPeers, pendingReconnects, activePeer, sessionHold, inputEnabled>>

RejectViewOnlyInput ==
    /\ hosting = TRUE
    /\ activePeer # "none"
    /\ inputEnabled = FALSE
    /\ lastError' = "inputDisabled"
    /\ UNCHANGED <<hosting, pairingVisible, issuedTickets, activeTickets, invalidatedTickets, consumedTickets, pairedPeers, revokedPeers, pendingReconnects, activePeer, sessionHold, inputEnabled>>

RevokePeer(c) ==
    /\ c \in Clients
    /\ revokedPeers' = revokedPeers \cup {c}
    /\ pendingReconnects' = pendingReconnects \ {c}
    /\ activePeer' = IF activePeer = c THEN "none" ELSE activePeer
    /\ sessionHold' = IF activePeer = c THEN "none" ELSE sessionHold
    /\ lastError' = "revoked"
    /\ UNCHANGED <<hosting, pairingVisible, issuedTickets, activeTickets, invalidatedTickets, consumedTickets, pairedPeers, inputEnabled>>

DeletePeer(c) ==
    /\ c \in revokedPeers
    /\ pairedPeers' = pairedPeers \ {c}
    /\ UNCHANGED <<hosting, pairingVisible, issuedTickets, activeTickets, invalidatedTickets, consumedTickets, revokedPeers, pendingReconnects, activePeer, sessionHold, inputEnabled, lastError>>

ClearMark(c) ==
    /\ c \in revokedPeers
    /\ c \notin pairedPeers
    /\ revokedPeers' = revokedPeers \ {c}
    /\ UNCHANGED <<hosting, pairingVisible, issuedTickets, activeTickets, invalidatedTickets, consumedTickets, pairedPeers, pendingReconnects, activePeer, sessionHold, inputEnabled, lastError>>

DisconnectActive ==
    /\ activePeer # "none"
    /\ activePeer' = "none"
    /\ sessionHold' = "none"
    /\ UNCHANGED <<hosting, pairingVisible, issuedTickets, activeTickets, invalidatedTickets, consumedTickets, pairedPeers, revokedPeers, pendingReconnects, inputEnabled, lastError>>

SleepActive ==
    /\ activePeer # "none"
    /\ inputEnabled = TRUE
    /\ activePeer' = "none"
    /\ sessionHold' = "none"
    /\ lastError' = "sleeping"
    /\ UNCHANGED <<hosting, pairingVisible, issuedTickets, activeTickets, invalidatedTickets, consumedTickets, pairedPeers, revokedPeers, pendingReconnects, inputEnabled>>

StopHosting ==
    /\ hosting = TRUE
    /\ hosting' = FALSE
    /\ pairingVisible' = FALSE
    /\ invalidatedTickets' = invalidatedTickets \cup activeTickets
    /\ activeTickets' = {}
    /\ pendingReconnects' = {}
    /\ activePeer' = "none"
    /\ sessionHold' = "none"
    /\ UNCHANGED <<issuedTickets, consumedTickets, pairedPeers, revokedPeers, inputEnabled, lastError>>

StartHosting ==
    /\ hosting = FALSE
    /\ hosting' = TRUE
    /\ UNCHANGED <<pairingVisible, issuedTickets, activeTickets, invalidatedTickets, consumedTickets, pairedPeers, revokedPeers, pendingReconnects, activePeer, sessionHold, inputEnabled, lastError>>

Next ==
    \/ IssueTicket
    \/ DismissPairing
    \/ ExpireTicket
    \/ \E c \in Clients : PairClient(c)
    \/ \E c \in Clients : PairClientSaveFails(c)
    \/ \E c \in Clients : StartReconnect(c)
    \/ \E c \in Clients : FinishReconnect(c)
    \/ \E c \in Clients : RejectBusyClient(c)
    \/ ToggleViewOnly
    \/ ReceiveInput
    \/ RejectViewOnlyInput
    \/ \E c \in Clients : RevokePeer(c)
    \/ \E c \in Clients : DeletePeer(c)
    \/ \E c \in Clients : ClearMark(c)
    \/ DisconnectActive
    \/ SleepActive
    \/ StopHosting
    \/ StartHosting

Spec == Init /\ [][Next]_vars /\ WF_vars(ExpireTicket)

TypeOK ==
    /\ hosting \in BOOLEAN
    /\ pairingVisible \in BOOLEAN
    /\ issuedTickets \subseteq TicketIds
    /\ activeTickets \subseteq issuedTickets
    /\ invalidatedTickets \subseteq issuedTickets
    /\ consumedTickets \subseteq issuedTickets
    /\ pairedPeers \subseteq Clients
    /\ revokedPeers \subseteq Clients
    /\ pendingReconnects \subseteq Clients
    /\ activePeer \in ActiveValues
    /\ sessionHold \in ActiveValues
    /\ inputEnabled \in BOOLEAN
    /\ lastError \in {"none", "expired", "saveFailed", "hostBusy", "inputDisabled", "revoked", "sleeping"}

ActivePeerIsAuthorized ==
    activePeer # "none" => activePeer \in (pairedPeers \ revokedPeers)

PendingPeersAreAuthorized ==
    pendingReconnects \subseteq (pairedPeers \ revokedPeers)

NoHoldWithoutActiveSession ==
    /\ (activePeer = "none" => sessionHold = "none")
    /\ (sessionHold # "none" => sessionHold = activePeer)

SingleUsePairingTicket ==
    /\ activeTickets \cap consumedTickets = {}
    /\ activeTickets \cap invalidatedTickets = {}
    /\ invalidatedTickets \cap consumedTickets = {}
    /\ Cardinality(pairedPeers) <= Cardinality(consumedTickets)

AtMostOneActiveTicket ==
    Cardinality(activeTickets) <= 1

NoActiveTicketWhenStopped ==
    ~hosting => activeTickets = {}

NoActiveTicketWhenDismissed ==
    ~pairingVisible => activeTickets = {}

TicketEventuallyEnds ==
    [](activeTickets # {} => <>(activeTickets = {}))

====

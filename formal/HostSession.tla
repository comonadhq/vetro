---- MODULE HostSession ----
EXTENDS Naturals, FiniteSets

Clients == {"c1", "c2"}
ActiveValues == Clients \cup {"none"}
TicketIds == {1, 2}

VARIABLES
    issuedTickets,
    activeTicket,
    consumedTickets,
    pairedPeers,
    pendingReconnects,
    activePeer,
    inputEnabled,
    lastError

vars == <<issuedTickets, activeTicket, consumedTickets, pairedPeers, pendingReconnects, activePeer, inputEnabled, lastError>>

Init ==
    /\ issuedTickets = {1}
    /\ activeTicket = 1
    /\ consumedTickets = {}
    /\ pairedPeers = {}
    /\ pendingReconnects = {}
    /\ activePeer = "none"
    /\ inputEnabled = TRUE
    /\ lastError = "none"

IssueTicket ==
    /\ activeTicket = 0
    /\ \E t \in TicketIds :
        /\ t \notin issuedTickets
        /\ issuedTickets' = issuedTickets \cup {t}
        /\ activeTicket' = t
        /\ UNCHANGED <<consumedTickets, pairedPeers, pendingReconnects, activePeer, inputEnabled, lastError>>

ExpireTicket ==
    /\ activeTicket # 0
    /\ consumedTickets' = consumedTickets \cup {activeTicket}
    /\ activeTicket' = 0
    /\ lastError' = "expired"
    /\ UNCHANGED <<issuedTickets, pairedPeers, pendingReconnects, activePeer, inputEnabled>>

PairClient(c) ==
    /\ c \in Clients
    /\ activeTicket # 0
    /\ activeTicket \notin consumedTickets
    /\ (activePeer = "none" \/ activePeer = c)
    /\ pendingReconnects \subseteq {c}
    /\ consumedTickets' = consumedTickets \cup {activeTicket}
    /\ activeTicket' = 0
    /\ pairedPeers' = pairedPeers \cup {c}
    /\ activePeer' = c
    /\ lastError' = "none"
    /\ UNCHANGED <<issuedTickets, pendingReconnects, inputEnabled>>

PairClientSaveFails(c) ==
    /\ c \in Clients
    /\ activeTicket # 0
    /\ activeTicket \notin consumedTickets
    /\ consumedTickets' = consumedTickets \cup {activeTicket}
    /\ activeTicket' = 0
    /\ lastError' = "saveFailed"
    /\ UNCHANGED <<issuedTickets, pairedPeers, pendingReconnects, activePeer, inputEnabled>>

StartReconnect(c) ==
    /\ c \in Clients
    /\ c \in pairedPeers
    /\ (activePeer = "none" \/ activePeer = c)
    /\ pendingReconnects \subseteq {c}
    /\ pendingReconnects' = pendingReconnects \cup {c}
    /\ lastError' = "none"
    /\ UNCHANGED <<issuedTickets, activeTicket, consumedTickets, pairedPeers, activePeer, inputEnabled>>

FinishReconnect(c) ==
    /\ c \in pendingReconnects
    /\ (activePeer = "none" \/ activePeer = c)
    /\ activePeer' = c
    /\ pendingReconnects' = pendingReconnects \ {c}
    /\ lastError' = "none"
    /\ UNCHANGED <<issuedTickets, activeTicket, consumedTickets, pairedPeers, inputEnabled>>

RejectBusyClient(c) ==
    /\ c \in Clients
    /\ c \in pairedPeers
    /\ activePeer # "none"
    /\ activePeer # c
    /\ lastError' = "hostBusy"
    /\ UNCHANGED <<issuedTickets, activeTicket, consumedTickets, pairedPeers, pendingReconnects, activePeer, inputEnabled>>

ToggleViewOnly ==
    /\ inputEnabled' = ~inputEnabled
    /\ UNCHANGED <<issuedTickets, activeTicket, consumedTickets, pairedPeers, pendingReconnects, activePeer, lastError>>

ReceiveInput ==
    /\ activePeer # "none"
    /\ inputEnabled = TRUE
    /\ lastError' = "none"
    /\ UNCHANGED <<issuedTickets, activeTicket, consumedTickets, pairedPeers, pendingReconnects, activePeer, inputEnabled>>

RejectViewOnlyInput ==
    /\ activePeer # "none"
    /\ inputEnabled = FALSE
    /\ lastError' = "inputDisabled"
    /\ UNCHANGED <<issuedTickets, activeTicket, consumedTickets, pairedPeers, pendingReconnects, activePeer, inputEnabled>>

RevokePeer(c) ==
    /\ c \in pairedPeers
    /\ pairedPeers' = pairedPeers \ {c}
    /\ pendingReconnects' = pendingReconnects \ {c}
    /\ activePeer' = IF activePeer = c THEN "none" ELSE activePeer
    /\ lastError' = "revoked"
    /\ UNCHANGED <<issuedTickets, activeTicket, consumedTickets, inputEnabled>>

DisconnectActive ==
    /\ activePeer # "none"
    /\ activePeer' = "none"
    /\ UNCHANGED <<issuedTickets, activeTicket, consumedTickets, pairedPeers, pendingReconnects, inputEnabled, lastError>>

Next ==
    \/ IssueTicket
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
    \/ DisconnectActive

Spec == Init /\ [][Next]_vars /\ WF_vars(ExpireTicket)

TypeOK ==
    /\ issuedTickets \subseteq TicketIds
    /\ activeTicket \in (TicketIds \cup {0})
    /\ consumedTickets \subseteq issuedTickets
    /\ pairedPeers \subseteq Clients
    /\ pendingReconnects \subseteq Clients
    /\ activePeer \in ActiveValues
    /\ inputEnabled \in BOOLEAN
    /\ lastError \in {"none", "expired", "saveFailed", "hostBusy", "inputDisabled", "revoked"}

ActivePeerIsAuthorized ==
    activePeer # "none" => activePeer \in pairedPeers

SingleUsePairingTicket ==
    /\ (activeTicket # 0 => activeTicket \notin consumedTickets)
    /\ Cardinality(pairedPeers) <= Cardinality(consumedTickets)

TicketEventuallyEnds ==
    [](activeTicket # 0 => <>(activeTicket = 0))

====

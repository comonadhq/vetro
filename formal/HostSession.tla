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
    activePeer,
    inputEnabled,
    lastError

vars == <<issuedTickets, activeTicket, consumedTickets, pairedPeers, activePeer, inputEnabled, lastError>>

Init ==
    /\ issuedTickets = {1}
    /\ activeTicket = 1
    /\ consumedTickets = {}
    /\ pairedPeers = {}
    /\ activePeer = "none"
    /\ inputEnabled = TRUE
    /\ lastError = "none"

IssueTicket ==
    /\ activeTicket = 0
    /\ \E t \in TicketIds :
        /\ t \notin issuedTickets
        /\ issuedTickets' = issuedTickets \cup {t}
        /\ activeTicket' = t
        /\ UNCHANGED <<consumedTickets, pairedPeers, activePeer, inputEnabled, lastError>>

ExpireTicket ==
    /\ activeTicket # 0
    /\ consumedTickets' = consumedTickets \cup {activeTicket}
    /\ activeTicket' = 0
    /\ lastError' = "expired"
    /\ UNCHANGED <<issuedTickets, pairedPeers, activePeer, inputEnabled>>

PairClient(c) ==
    /\ c \in Clients
    /\ activeTicket # 0
    /\ activeTicket \notin consumedTickets
    /\ (activePeer = "none" \/ activePeer = c)
    /\ consumedTickets' = consumedTickets \cup {activeTicket}
    /\ activeTicket' = 0
    /\ pairedPeers' = pairedPeers \cup {c}
    /\ activePeer' = c
    /\ lastError' = "none"
    /\ UNCHANGED <<issuedTickets, inputEnabled>>

PairClientSaveFails(c) ==
    /\ c \in Clients
    /\ activeTicket # 0
    /\ activeTicket \notin consumedTickets
    /\ consumedTickets' = consumedTickets \cup {activeTicket}
    /\ activeTicket' = 0
    /\ lastError' = "saveFailed"
    /\ UNCHANGED <<issuedTickets, pairedPeers, activePeer, inputEnabled>>

ReconnectClient(c) ==
    /\ c \in Clients
    /\ c \in pairedPeers
    /\ (activePeer = "none" \/ activePeer = c)
    /\ activePeer' = c
    /\ lastError' = "none"
    /\ UNCHANGED <<issuedTickets, activeTicket, consumedTickets, pairedPeers, inputEnabled>>

RejectBusyClient(c) ==
    /\ c \in Clients
    /\ c \in pairedPeers
    /\ activePeer # "none"
    /\ activePeer # c
    /\ lastError' = "hostBusy"
    /\ UNCHANGED <<issuedTickets, activeTicket, consumedTickets, pairedPeers, activePeer, inputEnabled>>

ToggleViewOnly ==
    /\ inputEnabled' = ~inputEnabled
    /\ UNCHANGED <<issuedTickets, activeTicket, consumedTickets, pairedPeers, activePeer, lastError>>

ReceiveInput ==
    /\ activePeer # "none"
    /\ inputEnabled = TRUE
    /\ lastError' = "none"
    /\ UNCHANGED <<issuedTickets, activeTicket, consumedTickets, pairedPeers, activePeer, inputEnabled>>

RejectViewOnlyInput ==
    /\ activePeer # "none"
    /\ inputEnabled = FALSE
    /\ lastError' = "inputDisabled"
    /\ UNCHANGED <<issuedTickets, activeTicket, consumedTickets, pairedPeers, activePeer, inputEnabled>>

RevokePeer(c) ==
    /\ c \in pairedPeers
    /\ pairedPeers' = pairedPeers \ {c}
    /\ activePeer' = IF activePeer = c THEN "none" ELSE activePeer
    /\ lastError' = "revoked"
    /\ UNCHANGED <<issuedTickets, activeTicket, consumedTickets, inputEnabled>>

DisconnectActive ==
    /\ activePeer # "none"
    /\ activePeer' = "none"
    /\ UNCHANGED <<issuedTickets, activeTicket, consumedTickets, pairedPeers, inputEnabled, lastError>>

Next ==
    \/ IssueTicket
    \/ ExpireTicket
    \/ \E c \in Clients : PairClient(c)
    \/ \E c \in Clients : PairClientSaveFails(c)
    \/ \E c \in Clients : ReconnectClient(c)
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

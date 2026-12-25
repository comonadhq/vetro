---- MODULE TailnetAccessEnd ----
EXTENDS Naturals

CONSTANTS CheckLimit, SignOutLimit

Nodes == {"running", "starting", "awaitingApproval"}
Peers == {"allowed", "denied", "unproven"}

VARIABLES node, seenNode, peer, verdict, unprovenChecks, session, stateFile, key, signOuts, backupKey, backupSignOuts

sessionVars == <<seenNode, verdict, unprovenChecks, session>>
stateVars == <<stateFile, key, signOuts, backupKey, backupSignOuts>>
vars == <<node, peer, sessionVars, stateVars>>

Init ==
    /\ node = "running"
    /\ seenNode = "running"
    /\ peer = "allowed"
    /\ verdict = "allowed"
    /\ unprovenChecks = 0
    /\ session = FALSE
    /\ stateFile = TRUE
    /\ key = 1
    /\ signOuts = 0
    /\ backupKey = 0
    /\ backupSignOuts = 0

ChangeNode(next) ==
    /\ node' = next
    /\ UNCHANGED <<peer, sessionVars, stateVars>>

ChangePeer(next) ==
    /\ peer' = next
    /\ UNCHANGED <<node, sessionVars, stateVars>>

Connect ==
    /\ stateFile
    /\ seenNode # "awaitingApproval"
    /\ peer = "allowed"
    /\ ~session
    /\ session' = TRUE
    /\ verdict' = "allowed"
    /\ unprovenChecks' = 0
    /\ UNCHANGED <<node, seenNode, peer, stateVars>>

ReadNodeLoss ==
    /\ node = "awaitingApproval"
    /\ seenNode' = node
    /\ session' = FALSE
    /\ UNCHANGED <<node, peer, verdict, unprovenChecks, stateVars>>

ReadNodeStart ==
    /\ node = "starting"
    /\ seenNode' = node
    /\ UNCHANGED <<node, peer, verdict, unprovenChecks, session, stateVars>>

CheckPeer ==
    /\ node = "running"
    /\ seenNode' = node
    /\ session
    /\ verdict' = peer
    /\ unprovenChecks' = IF peer = "unproven" THEN unprovenChecks + 1 ELSE 0
    /\ session' = (peer = "allowed" \/ (peer = "unproven" /\ unprovenChecks + 1 < CheckLimit))
    /\ UNCHANGED <<node, peer, stateVars>>

ReadIdleNode ==
    /\ node = "running"
    /\ ~session
    /\ seenNode' = node
    /\ UNCHANGED <<node, peer, verdict, unprovenChecks, session, stateVars>>

BackUp ==
    /\ stateFile
    /\ backupKey' = key
    /\ backupSignOuts' = signOuts
    /\ UNCHANGED <<node, peer, sessionVars, stateFile, key, signOuts>>

SignOut ==
    /\ stateFile
    /\ signOuts < SignOutLimit
    /\ session' = FALSE
    /\ key' = key + 1
    /\ stateFile' = FALSE
    /\ signOuts' = signOuts + 1
    /\ UNCHANGED <<node, peer, seenNode, verdict, unprovenChecks, backupKey, backupSignOuts>>

SignIn ==
    /\ ~stateFile
    /\ stateFile' = TRUE
    /\ UNCHANGED <<node, peer, sessionVars, key, signOuts, backupKey, backupSignOuts>>

Next ==
    \/ \E next \in Nodes : ChangeNode(next)
    \/ \E next \in Peers : ChangePeer(next)
    \/ Connect
    \/ ReadNodeLoss
    \/ ReadNodeStart
    \/ CheckPeer
    \/ ReadIdleNode
    \/ BackUp
    \/ SignOut
    \/ SignIn

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ node \in Nodes
    /\ seenNode \in Nodes
    /\ peer \in Peers
    /\ verdict \in Peers
    /\ unprovenChecks \in 0..CheckLimit
    /\ session \in BOOLEAN
    /\ stateFile \in BOOLEAN
    /\ key \in 1..(SignOutLimit + 1)
    /\ signOuts \in 0..SignOutLimit
    /\ backupKey \in 0..(SignOutLimit + 1)
    /\ backupSignOuts \in 0..SignOutLimit

NoSessionWhileTheNodeWaitsForApproval ==
    seenNode = "awaitingApproval" => ~session

NoSessionForADeniedPeer ==
    verdict = "denied" => ~session

NoSessionForAPeerThatStaysUnproven ==
    unprovenChecks = CheckLimit => ~session

NoKeyOpensABackupFromBeforeASignOut ==
    backupSignOuts < signOuts => backupKey # key
====

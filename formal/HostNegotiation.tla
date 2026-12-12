---- MODULE HostNegotiation ----
EXTENDS Naturals

VARIABLES phase, pending, applied
vars == <<phase, pending, applied>>

Init ==
    /\ phase = "closed"
    /\ pending = FALSE
    /\ applied = FALSE

InstallSession ==
    /\ phase = "closed"
    /\ phase' = "awaitingHello"
    /\ UNCHANGED <<pending, applied>>

AcceptHello ==
    /\ phase = "awaitingHello"
    /\ phase' = "preparingWelcome"
    /\ UNCHANGED <<pending, applied>>

FinishWelcome ==
    /\ phase = "preparingWelcome"
    /\ phase' \in {"ready", "failed"}
    /\ UNCHANGED <<pending, applied>>

AdmitFrame ==
    /\ phase \in {"preparingWelcome", "ready", "failed"}
    /\ ~pending
    /\ pending' = TRUE
    /\ UNCHANGED <<phase, applied>>

ApplyAction ==
    /\ pending
    /\ phase = "ready"
    /\ applied' = TRUE
    /\ pending' = FALSE
    /\ UNCHANGED phase

DiscardAction ==
    /\ phase = "failed"
    /\ pending
    /\ pending' = FALSE
    /\ UNCHANGED <<phase, applied>>

Disconnect ==
    /\ phase # "closed"
    /\ phase' = "closed"
    /\ pending' = FALSE
    /\ applied' = FALSE

Next == InstallSession \/ AcceptHello \/ FinishWelcome \/ AdmitFrame
        \/ ApplyAction \/ DiscardAction \/ Disconnect

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ phase \in {"closed", "awaitingHello", "preparingWelcome", "ready", "failed"}
    /\ pending \in BOOLEAN
    /\ applied \in BOOLEAN

NoFrameBeforeHello == pending => phase \notin {"closed", "awaitingHello"}
NoActionWithoutWelcome == applied => phase = "ready"
====

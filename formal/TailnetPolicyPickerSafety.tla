---- MODULE TailnetPolicyPickerSafety ----
EXTENDS Naturals

Modes == {"anyPeer", "allowedLogins", "allowedTags"}
Policies == {"none", "anyPeer", "allowedLogins", "allowedTags"}
SessionPeers == {"none", "signer", "other"}

VARIABLES
    serverDefaultPolicy,
    allowsOtherPeers,
    pickerMode,
    activePolicy,
    arbiterPolicy,
    pendingSync,
    activeSessionPeer

vars == <<
    serverDefaultPolicy,
    allowsOtherPeers,
    pickerMode,
    activePolicy,
    arbiterPolicy,
    pendingSync,
    activeSessionPeer
>>

Init ==
    /\ serverDefaultPolicy = "uninitialized"
    /\ allowsOtherPeers = FALSE
    /\ pickerMode = "allowedLogins"
    /\ activePolicy = "none"
    /\ arbiterPolicy = "none"
    /\ pendingSync = FALSE
    /\ activeSessionPeer = "none"

InitializeDefaultServer ==
    /\ serverDefaultPolicy = "uninitialized"
    /\ serverDefaultPolicy' = "none"
    /\ arbiterPolicy' = "none"
    /\ UNCHANGED <<allowsOtherPeers, pickerMode, activePolicy, pendingSync, activeSessionPeer>>

ToggleAllowsOtherPeers(allows) ==
    /\ serverDefaultPolicy # "uninitialized"
    /\ IF ~allows
       THEN /\ allowsOtherPeers' = FALSE
            /\ pickerMode' = "allowedLogins"
            /\ activePolicy' = "none"
            /\ pendingSync' = TRUE
            /\ UNCHANGED <<serverDefaultPolicy, arbiterPolicy, activeSessionPeer>>
       ELSE IF allowsOtherPeers
            THEN UNCHANGED vars
            ELSE /\ allowsOtherPeers' = TRUE
                 /\ pickerMode' = "allowedLogins"
                 /\ activePolicy' = "none"
                 /\ UNCHANGED <<serverDefaultPolicy, arbiterPolicy, pendingSync, activeSessionPeer>>

SelectPickerMode(nextMode) ==
    /\ serverDefaultPolicy # "uninitialized"
    /\ nextMode \in Modes
    /\ allowsOtherPeers' = TRUE
    /\ pickerMode' = nextMode
    /\ activePolicy' =
        IF nextMode = "anyPeer"
        THEN "anyPeer"
        ELSE IF activePolicy = nextMode
             THEN activePolicy
             ELSE "none"
    /\ pendingSync' = (pendingSync \/ nextMode = "anyPeer" \/ activePolicy' # activePolicy)
    /\ UNCHANGED <<serverDefaultPolicy, arbiterPolicy, activeSessionPeer>>

ApplyDraft(mode, nonEmpty) ==
    /\ serverDefaultPolicy # "uninitialized"
    /\ mode \in Modes
    /\ IF mode = "anyPeer"
       THEN /\ allowsOtherPeers' = TRUE
            /\ pickerMode' = "anyPeer"
            /\ activePolicy' = "anyPeer"
            /\ pendingSync' = TRUE
            /\ UNCHANGED <<serverDefaultPolicy, arbiterPolicy, activeSessionPeer>>
       ELSE IF nonEmpty
            THEN /\ allowsOtherPeers' = TRUE
                 /\ pickerMode' = mode
                 /\ activePolicy' = mode
                 /\ pendingSync' = TRUE
                 /\ UNCHANGED <<serverDefaultPolicy, arbiterPolicy, activeSessionPeer>>
            ELSE UNCHANGED vars

DeliverPolicyToArbiter ==
    /\ pendingSync
    /\ arbiterPolicy' = activePolicy
    /\ pendingSync' = FALSE
    /\ activeSessionPeer' =
        IF activeSessionPeer = "other" /\ activePolicy = "none"
        THEN "none"
        ELSE activeSessionPeer
    /\ UNCHANGED <<serverDefaultPolicy, allowsOtherPeers, pickerMode, activePolicy>>

ConnectPeer(peer) ==
    /\ serverDefaultPolicy # "uninitialized"
    /\ activeSessionPeer = "none"
    /\ peer \in {"signer", "other"}
    /\ (peer = "signer" \/ arbiterPolicy # "none")
    /\ activeSessionPeer' = peer
    /\ UNCHANGED <<serverDefaultPolicy, allowsOtherPeers, pickerMode, activePolicy, arbiterPolicy, pendingSync>>

DisconnectPeer ==
    /\ activeSessionPeer # "none"
    /\ activeSessionPeer' = "none"
    /\ UNCHANGED <<serverDefaultPolicy, allowsOtherPeers, pickerMode, activePolicy, arbiterPolicy, pendingSync>>

Next ==
    \/ InitializeDefaultServer
    \/ \E allows \in BOOLEAN : ToggleAllowsOtherPeers(allows)
    \/ \E nextMode \in Modes : SelectPickerMode(nextMode)
    \/ \E mode \in Modes, nonEmpty \in BOOLEAN : ApplyDraft(mode, nonEmpty)
    \/ DeliverPolicyToArbiter
    \/ \E peer \in {"signer", "other"} : ConnectPeer(peer)
    \/ DisconnectPeer

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ serverDefaultPolicy \in {"uninitialized", "none", "anyPeer"}
    /\ allowsOtherPeers \in BOOLEAN
    /\ pickerMode \in Modes
    /\ activePolicy \in Policies
    /\ arbiterPolicy \in Policies
    /\ pendingSync \in BOOLEAN
    /\ activeSessionPeer \in SessionPeers

DefaultServerPolicyFailsClosed ==
    serverDefaultPolicy # "anyPeer"

OptOutAlwaysFailClosed ==
    ~allowsOtherPeers => activePolicy = "none"

ActivePolicyMatchesPickerMode ==
    activePolicy # "none" => (allowsOtherPeers /\ pickerMode = activePolicy)

OtherPeerRequiresActiveOptIn ==
    activeSessionPeer = "other" => arbiterPolicy # "none"

SyncedArbiterMatchesUI ==
    ~pendingSync => arbiterPolicy = activePolicy

====

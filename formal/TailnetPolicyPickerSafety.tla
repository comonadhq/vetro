---- MODULE TailnetPolicyPickerSafety ----
EXTENDS Naturals, Sequences

Modes == {"anyPeer", "allowedLogins", "allowedTags"}
Policies == {"none", "anyPeer", "allowedLogins", "allowedTags"}
PendingConfirmations == {"empty"} \cup Policies
SessionPeers == {"none", "signer", "other"}
MaxInstallQueue == 2

VARIABLES
    serverDefaultPolicy,
    allowsOtherPeers,
    pickerMode,
    desiredPolicy,
    confirmedPolicy,
    arbiterPolicy,
    installQueue,
    pendingConfirmation,
    activeSessionPeer,
    whoisInFlight,
    whoisStale

vars == <<
    serverDefaultPolicy,
    allowsOtherPeers,
    pickerMode,
    desiredPolicy,
    confirmedPolicy,
    arbiterPolicy,
    installQueue,
    pendingConfirmation,
    activeSessionPeer,
    whoisInFlight,
    whoisStale
>>

Init ==
    /\ serverDefaultPolicy = "uninitialized"
    /\ allowsOtherPeers = FALSE
    /\ pickerMode = "allowedLogins"
    /\ desiredPolicy = "none"
    /\ confirmedPolicy = "none"
    /\ arbiterPolicy = "none"
    /\ installQueue = << >>
    /\ pendingConfirmation = "empty"
    /\ activeSessionPeer = "none"
    /\ whoisInFlight = FALSE
    /\ whoisStale = FALSE

InitializeDefaultServer ==
    /\ serverDefaultPolicy = "uninitialized"
    /\ serverDefaultPolicy' = "none"
    /\ arbiterPolicy' = "none"
    /\ confirmedPolicy' = "none"
    /\ UNCHANGED <<allowsOtherPeers, pickerMode, desiredPolicy, installQueue, pendingConfirmation, activeSessionPeer, whoisInFlight, whoisStale>>

ToggleAllowsOtherPeers(allows) ==
    /\ serverDefaultPolicy # "uninitialized"
    /\ IF ~allows
       THEN /\ Len(installQueue) < MaxInstallQueue
            /\ allowsOtherPeers' = FALSE
            /\ pickerMode' = "allowedLogins"
            /\ desiredPolicy' = "none"
            /\ installQueue' = Append(installQueue, "none")
            /\ UNCHANGED <<serverDefaultPolicy, confirmedPolicy, arbiterPolicy, pendingConfirmation, activeSessionPeer, whoisInFlight, whoisStale>>
       ELSE IF allowsOtherPeers
            THEN UNCHANGED vars
            ELSE /\ allowsOtherPeers' = TRUE
                 /\ pickerMode' = "allowedLogins"
                 /\ desiredPolicy' = "none"
                 /\ UNCHANGED <<serverDefaultPolicy, confirmedPolicy, arbiterPolicy, installQueue, pendingConfirmation, activeSessionPeer, whoisInFlight, whoisStale>>

SelectPickerMode(nextMode) ==
    /\ serverDefaultPolicy # "uninitialized"
    /\ nextMode \in Modes
    /\ LET nextDesired ==
             IF nextMode = "anyPeer"
             THEN "anyPeer"
             ELSE IF desiredPolicy = nextMode
                  THEN desiredPolicy
                  ELSE "none"
           needsSync == nextMode = "anyPeer" \/ nextDesired # desiredPolicy
       IN /\ (needsSync => Len(installQueue) < MaxInstallQueue)
          /\ allowsOtherPeers' = TRUE
          /\ pickerMode' = nextMode
          /\ desiredPolicy' = nextDesired
          /\ confirmedPolicy' = confirmedPolicy
          /\ installQueue' = IF needsSync THEN Append(installQueue, nextDesired) ELSE installQueue
          /\ UNCHANGED <<serverDefaultPolicy, arbiterPolicy, pendingConfirmation, activeSessionPeer, whoisInFlight, whoisStale>>

ApplyDraft(mode, nonEmpty) ==
    /\ serverDefaultPolicy # "uninitialized"
    /\ mode \in Modes
    /\ IF mode = "anyPeer"
       THEN /\ Len(installQueue) < MaxInstallQueue
            /\ allowsOtherPeers' = TRUE
            /\ pickerMode' = "anyPeer"
            /\ desiredPolicy' = "anyPeer"
            /\ installQueue' = Append(installQueue, "anyPeer")
            /\ UNCHANGED <<serverDefaultPolicy, confirmedPolicy, arbiterPolicy, pendingConfirmation, activeSessionPeer, whoisInFlight, whoisStale>>
       ELSE IF nonEmpty
            THEN /\ Len(installQueue) < MaxInstallQueue
                 /\ allowsOtherPeers' = TRUE
                 /\ pickerMode' = mode
                 /\ desiredPolicy' = mode
                 /\ installQueue' = Append(installQueue, mode)
                 /\ UNCHANGED <<serverDefaultPolicy, confirmedPolicy, arbiterPolicy, pendingConfirmation, activeSessionPeer, whoisInFlight, whoisStale>>
            ELSE UNCHANGED vars

InstallNextPolicy ==
    /\ Len(installQueue) > 0
    /\ pendingConfirmation = "empty"
    /\ LET target == Head(installQueue)
           nextPeer ==
             IF activeSessionPeer = "other" /\ target = "none"
             THEN "none"
             ELSE activeSessionPeer
       IN /\ installQueue' = Tail(installQueue)
          /\ arbiterPolicy' = target
          /\ pendingConfirmation' = target
          /\ activeSessionPeer' = nextPeer
          /\ whoisStale' = IF whoisInFlight THEN TRUE ELSE FALSE
          /\ UNCHANGED <<serverDefaultPolicy, allowsOtherPeers, pickerMode, desiredPolicy, confirmedPolicy, whoisInFlight>>

ConfirmInstalledPolicy ==
    /\ pendingConfirmation # "empty"
    /\ confirmedPolicy' = pendingConfirmation
    /\ pendingConfirmation' = "empty"
    /\ whoisInFlight' =
         IF activeSessionPeer = "other" /\ pendingConfirmation # "none"
         THEN TRUE
         ELSE whoisInFlight
    /\ whoisStale' =
         IF activeSessionPeer = "other" /\ pendingConfirmation # "none"
         THEN FALSE
         ELSE whoisStale
    /\ UNCHANGED <<serverDefaultPolicy, allowsOtherPeers, pickerMode, desiredPolicy, arbiterPolicy, installQueue, activeSessionPeer>>

FinishSlowWhois(stillAuthorized) ==
    /\ whoisInFlight
    /\ stillAuthorized \in BOOLEAN
    /\ whoisInFlight' = FALSE
    /\ whoisStale' = FALSE
    /\ activeSessionPeer' =
         IF ~whoisStale /\ ~stillAuthorized /\ activeSessionPeer = "other"
         THEN "none"
         ELSE activeSessionPeer
    /\ UNCHANGED <<serverDefaultPolicy, allowsOtherPeers, pickerMode, desiredPolicy, confirmedPolicy, arbiterPolicy, installQueue, pendingConfirmation>>

ConnectPeer(peer) ==
    /\ serverDefaultPolicy # "uninitialized"
    /\ activeSessionPeer = "none"
    /\ peer \in {"signer", "other"}
    /\ (peer = "signer" \/ arbiterPolicy # "none")
    /\ activeSessionPeer' = peer
    /\ UNCHANGED <<serverDefaultPolicy, allowsOtherPeers, pickerMode, desiredPolicy, confirmedPolicy, arbiterPolicy, installQueue, pendingConfirmation, whoisInFlight, whoisStale>>

DisconnectPeer ==
    /\ activeSessionPeer # "none"
    /\ activeSessionPeer' = "none"
    /\ UNCHANGED <<serverDefaultPolicy, allowsOtherPeers, pickerMode, desiredPolicy, confirmedPolicy, arbiterPolicy, installQueue, pendingConfirmation, whoisInFlight, whoisStale>>

Next ==
    \/ InitializeDefaultServer
    \/ \E allows \in BOOLEAN : ToggleAllowsOtherPeers(allows)
    \/ \E nextMode \in Modes : SelectPickerMode(nextMode)
    \/ \E mode \in Modes, nonEmpty \in BOOLEAN : ApplyDraft(mode, nonEmpty)
    \/ InstallNextPolicy
    \/ ConfirmInstalledPolicy
    \/ \E stillAuthorized \in BOOLEAN : FinishSlowWhois(stillAuthorized)
    \/ \E peer \in {"signer", "other"} : ConnectPeer(peer)
    \/ DisconnectPeer

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ serverDefaultPolicy \in {"uninitialized", "none", "anyPeer"}
    /\ allowsOtherPeers \in BOOLEAN
    /\ pickerMode \in Modes
    /\ desiredPolicy \in Policies
    /\ confirmedPolicy \in Policies
    /\ arbiterPolicy \in Policies
    /\ Len(installQueue) <= MaxInstallQueue
    /\ \A i \in 1..Len(installQueue) : installQueue[i] \in Policies
    /\ pendingConfirmation \in PendingConfirmations
    /\ activeSessionPeer \in SessionPeers
    /\ whoisInFlight \in BOOLEAN
    /\ whoisStale \in BOOLEAN

DefaultServerPolicyFailsClosed ==
    serverDefaultPolicy # "anyPeer"

OptOutAlwaysFailClosed ==
    ~allowsOtherPeers => desiredPolicy = "none"

ActivePolicyMatchesPickerMode ==
    /\ (desiredPolicy # "none" => (allowsOtherPeers /\ pickerMode = desiredPolicy))
    /\ ((Len(installQueue) = 0 /\ pendingConfirmation = "empty")
        => (confirmedPolicy # "none" => (allowsOtherPeers /\ pickerMode = confirmedPolicy)))

OtherPeerRequiresActiveOptIn ==
    activeSessionPeer = "other" => arbiterPolicy # "none"

ConfirmationNeverPrecedesInstallation ==
    pendingConfirmation # "empty" => arbiterPolicy = pendingConfirmation

ConfirmedMatchesArbiterAfterConfirmation ==
    pendingConfirmation = "empty" => confirmedPolicy = arbiterPolicy

SyncedArbiterMatchesDesired ==
    (Len(installQueue) = 0 /\ pendingConfirmation = "empty")
        => (arbiterPolicy = desiredPolicy /\ confirmedPolicy = desiredPolicy)

====

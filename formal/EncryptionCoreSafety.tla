------------------------ MODULE EncryptionCoreSafety ------------------------
Transports == {"quic", "tunnel"}
Steps == {"idle", "sent", "open", "asked", "finished", "saved", "refused"}
KeySources == {"none", "secret", "public"}

VARIABLES
    step,
    madeFor,
    listener,
    wasAsked,
    holdsSecret,
    mediaKey,
    hasCipherKey,
    sentPlainText

vars == <<step, madeFor, listener, wasAsked, holdsSecret, mediaKey, hasCipherKey, sentPlainText>>

TypeOK ==
    /\ step \in Steps
    /\ madeFor \in Transports
    /\ listener \in Transports
    /\ wasAsked \in BOOLEAN
    /\ holdsSecret \in BOOLEAN
    /\ mediaKey \in KeySources
    /\ hasCipherKey \in BOOLEAN
    /\ sentPlainText \in BOOLEAN

Init ==
    /\ step = "idle"
    /\ madeFor \in Transports
    /\ listener = madeFor
    /\ wasAsked = FALSE
    /\ holdsSecret = TRUE
    /\ mediaKey = "none"
    /\ hasCipherKey = FALSE
    /\ sentPlainText = FALSE

SendFirstMessage ==
    /\ step = "idle"
    /\ step' = "sent"
    /\ UNCHANGED <<madeFor, listener, wasAsked, holdsSecret, mediaKey, hasCipherKey, sentPlainText>>

MoveToAnotherListener ==
    /\ step = "sent"
    /\ listener' \in Transports
    /\ UNCHANGED <<step, madeFor, wasAsked, holdsSecret, mediaKey, hasCipherKey, sentPlainText>>

OpenFirstMessage ==
    /\ step = "sent"
    /\ step' = IF madeFor = listener THEN "open" ELSE "refused"
    /\ UNCHANGED <<madeFor, listener, wasAsked, holdsSecret, mediaKey, hasCipherKey, sentPlainText>>

AskTheOwner ==
    /\ step = "open"
    /\ step' = "asked"
    /\ wasAsked' = (listener = "tunnel")
    /\ UNCHANGED <<madeFor, listener, holdsSecret, mediaKey, hasCipherKey, sentPlainText>>

FinishHandshake ==
    /\ step = "asked"
    /\ step' = "finished"
    /\ mediaKey' = IF holdsSecret THEN "secret" ELSE "public"
    /\ hasCipherKey' = TRUE
    /\ holdsSecret' = FALSE
    /\ UNCHANGED <<madeFor, listener, wasAsked, sentPlainText>>

SendMessage ==
    /\ step \in {"finished", "saved"}
    /\ step' = "saved"
    /\ sentPlainText' = ~hasCipherKey
    /\ UNCHANGED <<madeFor, listener, wasAsked, holdsSecret, mediaKey, hasCipherKey>>

Rest ==
    /\ step \in {"saved", "refused"}
    /\ UNCHANGED vars

Next ==
    \/ SendFirstMessage
    \/ MoveToAnotherListener
    \/ OpenFirstMessage
    \/ AskTheOwner
    \/ FinishHandshake
    \/ SendMessage
    \/ Rest

Spec == Init /\ [][Next]_vars

ATunnelPairingHasItsQuestion == (step = "saved" /\ madeFor = "tunnel") => wasAsked

AFinishedHandshakeForgets == step \in {"finished", "saved"} => ~holdsSecret

TheMediaKeyIsSecret == mediaKey # "public"

NoMessageWithoutAKey == ~sentPlainText

=============================================================================

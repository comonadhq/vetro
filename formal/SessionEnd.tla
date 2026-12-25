----------------------------- MODULE SessionEnd -----------------------------
EXTENDS Integers

CONSTANTS HoldLimit, MaxTries

VARIABLES mac, cause, held, message, hasLink, phone, tries, card

vars == <<mac, cause, held, message, hasLink, phone, tries, card>>

TypeOK ==
    /\ mac \in {"awake", "ending", "gone"}
    /\ cause \in {"none", "sleep", "quit"}
    /\ held \in 0..(HoldLimit + 1)
    /\ message \in {"none", "sent", "arrived"}
    /\ hasLink \in BOOLEAN
    /\ phone \in {"session", "trying", "ended"}
    /\ tries \in 0..MaxTries
    /\ card \in {"none", "sleep", "quit", "network"}

Init ==
    /\ mac = "awake"
    /\ cause = "none"
    /\ held = 0
    /\ message = "none"
    /\ hasLink = TRUE
    /\ phone = "session"
    /\ tries = 0
    /\ card = "none"

StartToEnd ==
    /\ mac = "awake"
    /\ phone = "session"
    /\ mac' = "ending"
    /\ cause' \in {"sleep", "quit"}
    /\ UNCHANGED <<held, message, hasLink, phone, tries, card>>

SendTheReason ==
    /\ mac = "ending"
    /\ message = "none"
    /\ hasLink
    /\ message' = "sent"
    /\ UNCHANGED <<mac, cause, held, hasLink, phone, tries, card>>

HoldTheEnd ==
    /\ mac = "ending"
    /\ message = "none"
    /\ held < HoldLimit
    /\ held' = held + 1
    /\ UNCHANGED <<mac, cause, message, hasLink, phone, tries, card>>

AllowTheEnd ==
    /\ mac = "ending"
    /\ message # "none" \/ held = HoldLimit
    /\ mac' = "gone"
    /\ UNCHANGED <<cause, held, message, hasLink, phone, tries, card>>

ReadTheReason ==
    /\ message = "sent"
    /\ hasLink
    /\ phone = "session"
    /\ message' = "arrived"
    /\ phone' = "ended"
    /\ card' = cause
    /\ UNCHANGED <<mac, cause, held, hasLink, tries>>

LoseTheLink ==
    /\ hasLink
    /\ hasLink' = FALSE
    /\ UNCHANGED <<mac, cause, held, message, phone, tries, card>>

FindTheLink ==
    /\ ~hasLink
    /\ hasLink' = TRUE
    /\ UNCHANGED <<mac, cause, held, message, phone, tries, card>>

NoticeTheLoss ==
    /\ phone = "session"
    /\ ~hasLink \/ (mac = "gone" /\ message = "none")
    /\ phone' = "trying"
    /\ tries' = 0
    /\ UNCHANGED <<mac, cause, held, message, hasLink, card>>

TryInVain ==
    /\ phone = "trying"
    /\ tries < MaxTries
    /\ ~hasLink \/ mac # "awake"
    /\ tries' = tries + 1
    /\ UNCHANGED <<mac, cause, held, message, hasLink, phone, card>>

Reconnect ==
    /\ phone = "trying"
    /\ hasLink
    /\ mac = "awake"
    /\ phone' = "session"
    /\ UNCHANGED <<mac, cause, held, message, hasLink, tries, card>>

GiveUp ==
    /\ phone = "trying"
    /\ tries = MaxTries
    /\ phone' = "ended"
    /\ card' = "network"
    /\ UNCHANGED <<mac, cause, held, message, hasLink, tries>>

Next ==
    \/ StartToEnd
    \/ SendTheReason
    \/ HoldTheEnd
    \/ AllowTheEnd
    \/ ReadTheReason
    \/ LoseTheLink
    \/ FindTheLink
    \/ NoticeTheLoss
    \/ TryInVain
    \/ Reconnect
    \/ GiveUp

Spec ==
    /\ Init
    /\ [][Next]_vars
    /\ WF_vars(HoldTheEnd)
    /\ WF_vars(AllowTheEnd)
    /\ WF_vars(TryInVain \/ Reconnect)
    /\ WF_vars(GiveUp)

TheMacWaitsForTheMessage == mac = "gone" /\ message = "none" => held = HoldLimit

TheMacWaitsOnlyForTheLimit == held <= HoldLimit

AToldEndStartsNoReconnect == message = "arrived" => phone # "trying"

TheCardNamesTheCause == card \in {"sleep", "quit"} => card = cause /\ message = "arrived"

ACardMeansTheEnd == (card = "none") <=> (phone # "ended")

TheMacAlwaysGetsItsEnd == mac = "ending" ~> mac = "gone"

EachReconnectEnds == phone = "trying" ~> phone # "trying"

=============================================================================

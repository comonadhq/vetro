-------------------------- MODULE ApprovalReading --------------------------
EXTENDS Naturals

CONSTANTS Requests, Longest

VARIABLES
    card,
    below,
    isOpen,
    isRead,
    phase,
    grew,
    endWasShown,
    approvedUnread

vars == <<card, below, isOpen, isRead, phase, grew, endWasShown, approvedUnread>>

TypeOK ==
    /\ card \in 1..Requests
    /\ below \in 0..Longest
    /\ isOpen \in BOOLEAN
    /\ isRead \in BOOLEAN
    /\ phase \in {"asking", "checking", "over"}
    /\ grew \in BOOLEAN
    /\ endWasShown \in BOOLEAN
    /\ approvedUnread \in BOOLEAN

Init ==
    /\ card = 1
    /\ below \in 0..Longest
    /\ isOpen = FALSE
    /\ isRead = FALSE
    /\ phase = "asking"
    /\ grew = FALSE
    /\ endWasShown = FALSE
    /\ approvedUnread = FALSE

OpenThePanel ==
    /\ ~isOpen
    /\ phase = "asking"
    /\ isOpen' = TRUE
    /\ endWasShown' = (endWasShown \/ below = 0)
    /\ UNCHANGED <<card, below, isRead, phase, grew, approvedUnread>>

LeaveThePanel ==
    /\ isOpen
    /\ phase = "asking"
    /\ isOpen' = FALSE
    /\ UNCHANGED <<card, below, isRead, phase, grew, endWasShown, approvedUnread>>

Scroll ==
    /\ isOpen
    /\ below > 0
    /\ below' = below - 1
    /\ endWasShown' = (endWasShown \/ below' = 0)
    /\ UNCHANGED <<card, isOpen, isRead, phase, grew, approvedUnread>>

MakeTheTextLarger ==
    /\ ~grew
    /\ below < Longest
    /\ grew' = TRUE
    /\ below' = below + 1
    /\ UNCHANGED <<card, isOpen, isRead, phase, endWasShown, approvedUnread>>

NoteTheEnd ==
    /\ isOpen
    /\ ~isRead
    /\ below = 0
    /\ isRead' = TRUE
    /\ UNCHANGED <<card, below, isOpen, phase, grew, endWasShown, approvedUnread>>

Approve ==
    /\ isOpen
    /\ phase = "asking"
    /\ isRead
    /\ phase' = "checking"
    /\ approvedUnread' = (approvedUnread \/ ~endWasShown)
    /\ UNCHANGED <<card, below, isOpen, isRead, grew, endWasShown>>

FailTheCheck ==
    /\ phase = "checking"
    /\ phase' = "asking"
    /\ UNCHANGED <<card, below, isOpen, isRead, grew, endWasShown, approvedUnread>>

EndTheRequest ==
    /\ phase # "over"
    /\ phase' = "over"
    /\ UNCHANGED <<card, below, isOpen, isRead, grew, endWasShown, approvedUnread>>

ShowTheNextRequest ==
    /\ phase = "over"
    /\ card < Requests
    /\ card' = card + 1
    /\ below' \in 0..Longest
    /\ isOpen' = FALSE
    /\ isRead' = FALSE
    /\ phase' = "asking"
    /\ endWasShown' = FALSE
    /\ UNCHANGED <<grew, approvedUnread>>

Rest ==
    /\ phase = "over"
    /\ card = Requests
    /\ UNCHANGED vars

Next ==
    \/ OpenThePanel
    \/ LeaveThePanel
    \/ Scroll
    \/ MakeTheTextLarger
    \/ NoteTheEnd
    \/ Approve
    \/ FailTheCheck
    \/ EndTheRequest
    \/ ShowTheNextRequest
    \/ Rest

Spec ==
    /\ Init
    /\ [][Next]_vars
    /\ WF_vars(Scroll)
    /\ WF_vars(NoteTheEnd)

NoApprovalOfAnUnreadText == ~approvedUnread

ReadMeansThisText == isRead => endWasShown

EachOpenTextCanBeRead == isOpen ~> (isRead \/ ~isOpen \/ phase = "over")

=============================================================================

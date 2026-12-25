----------------------------- MODULE MacSwitch -----------------------------
EXTENDS Naturals

CONSTANT EventLimit

VARIABLES session, dialing, open, back, ended, locked, held, zoomedMac, newMacInput, overlap, shownLocked, events

vars == <<session, dialing, open, back, ended, locked, held, zoomedMac, newMacInput, overlap, shownLocked, events>>

Macs == {"home", "work"}

None == "none"

TypeOK ==
    /\ session \in Macs \cup {None}
    /\ dialing \in Macs \cup {None}
    /\ open \subseteq Macs
    /\ back \in Macs \cup {None}
    /\ ended \in BOOLEAN
    /\ locked \in BOOLEAN
    /\ held \in BOOLEAN
    /\ zoomedMac \in Macs \cup {None}
    /\ newMacInput \in BOOLEAN
    /\ overlap \in BOOLEAN
    /\ shownLocked \in BOOLEAN
    /\ events \in 0..EventLimit

Init ==
    /\ session = "home"
    /\ dialing = None
    /\ open = {"home"}
    /\ back = None
    /\ ended = FALSE
    /\ locked = FALSE
    /\ held = FALSE
    /\ zoomedMac = None
    /\ newMacInput = FALSE
    /\ overlap = FALSE
    /\ shownLocked = FALSE
    /\ events = 0

Count == events' = events + 1

HoldKeyAndZoom ==
    /\ events < EventLimit
    /\ session # None
    /\ ~locked
    /\ held' = TRUE
    /\ zoomedMac' = session
    /\ Count
    /\ UNCHANGED <<session, dialing, open, back, ended, locked, newMacInput, overlap, shownLocked>>

Choose ==
    /\ events < EventLimit
    /\ ~locked
    /\ \E target \in Macs \ {session, dialing} :
        /\ dialing' = target
        /\ back' = IF session # None THEN session ELSE back
    /\ session' = None
    /\ held' = FALSE
    /\ Count
    /\ UNCHANGED <<open, ended, locked, zoomedMac, newMacInput, overlap, shownLocked>>

CloseOld ==
    /\ dialing # None
    /\ open \ {dialing} # {}
    /\ open' = open \cap {dialing}
    /\ UNCHANGED <<session, dialing, back, ended, locked, held, zoomedMac, newMacInput, overlap, shownLocked, events>>

Dial ==
    /\ dialing # None
    /\ open = {}
    /\ overlap' = (overlap \/ open # {})
    /\ open' = open \cup {dialing}
    /\ UNCHANGED <<session, dialing, back, ended, locked, held, zoomedMac, newMacInput, shownLocked, events>>

Welcome ==
    /\ dialing # None
    /\ dialing \in open
    /\ ~locked
    /\ session' = dialing
    /\ dialing' = None
    /\ back' = None
    /\ ended' = FALSE
    /\ newMacInput' = (newMacInput \/ held)
    /\ zoomedMac' = IF zoomedMac = dialing THEN zoomedMac ELSE None
    /\ shownLocked' = (shownLocked \/ locked)
    /\ UNCHANGED <<open, locked, held, overlap, events>>

Fail ==
    /\ events < EventLimit
    /\ dialing # None
    /\ dialing' = None
    /\ open' = {}
    /\ Count
    /\ UNCHANGED <<session, back, ended, locked, held, zoomedMac, newMacInput, overlap, shownLocked>>

EndSession ==
    /\ events < EventLimit
    /\ session # None
    /\ session' = None
    /\ open' = {}
    /\ back' = None
    /\ ended' = TRUE
    /\ held' = FALSE
    /\ Count
    /\ UNCHANGED <<dialing, locked, zoomedMac, newMacInput, overlap, shownLocked>>

Lock ==
    /\ events < EventLimit
    /\ ~locked
    /\ locked' = TRUE
    /\ held' = FALSE
    /\ Count
    /\ UNCHANGED <<session, dialing, open, back, ended, zoomedMac, newMacInput, overlap, shownLocked>>

RefuseWhileLocked ==
    /\ locked
    /\ dialing # None
    /\ dialing' = None
    /\ open' = {}
    /\ UNCHANGED <<session, back, ended, locked, held, zoomedMac, newMacInput, overlap, shownLocked, events>>

Unlock ==
    /\ events < EventLimit
    /\ locked
    /\ locked' = FALSE
    /\ Count
    /\ UNCHANGED <<session, dialing, open, back, ended, held, zoomedMac, newMacInput, overlap, shownLocked>>

Rest ==
    /\ events = EventLimit
    /\ UNCHANGED vars

Next ==
    \/ HoldKeyAndZoom
    \/ Choose
    \/ CloseOld
    \/ Dial
    \/ Welcome
    \/ Fail
    \/ EndSession
    \/ Lock
    \/ RefuseWhileLocked
    \/ Unlock
    \/ Rest

Spec == Init /\ [][Next]_vars

OldSessionEndsFirst == ~overlap

NewMacGetsNoOldKey == ~newMacInput

NoFrameWhileLocked == ~shownLocked

TheWayBackStays == (session = None /\ ~ended) => back # None

NoWayBackInASession == session # None => back = None

ZoomIsOfThisMac == session = None \/ zoomedMac \in {None, session}
=============================================================================

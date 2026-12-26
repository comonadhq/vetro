------------------------------ MODULE ShownMac ------------------------------
EXTENDS Naturals

Macs == {"studio", "laptop"}
None == "none"

VARIABLES
    paired,
    lastUsed,
    chosen,
    session,
    typing,
    pageOpen,
    returnMissed,
    card,
    cardLost

vars == <<paired, lastUsed, chosen, session, typing, pageOpen, returnMissed, card, cardLost>>

Shown ==
    IF chosen \in paired THEN chosen
    ELSE IF lastUsed \in paired THEN lastUsed
    ELSE IF paired = {} THEN None
    ELSE CHOOSE mac \in paired : TRUE

CardIsOnThePage == card # None /\ card = Shown

RowHasTheMark(mac) == card = mac /\ mac # Shown

TypeOK ==
    /\ paired \subseteq Macs
    /\ lastUsed \in Macs \cup {None}
    /\ chosen \in Macs \cup {None}
    /\ session \in Macs \cup {None}
    /\ typing \in BOOLEAN
    /\ pageOpen \in BOOLEAN
    /\ returnMissed \in BOOLEAN
    /\ card \in Macs \cup {None}
    /\ cardLost \in BOOLEAN

Init ==
    /\ paired = Macs
    /\ lastUsed \in Macs \cup {None}
    /\ chosen = None
    /\ session = None
    /\ typing = FALSE
    /\ pageOpen = FALSE
    /\ returnMissed = FALSE
    /\ card = None
    /\ cardLost = FALSE

TapAMac(mac) ==
    /\ session = None
    /\ mac \in paired
    /\ ~pageOpen
    /\ chosen' = mac
    /\ typing' = FALSE
    /\ card' = card
    /\ cardLost' = (cardLost \/ card' # card)
    /\ UNCHANGED <<paired, lastUsed, session, pageOpen, returnMissed>>

StartASession(mac) ==
    /\ session' = mac
    /\ lastUsed' = mac
    /\ chosen' = mac
    /\ typing' = FALSE
    /\ pageOpen' = FALSE
    /\ card' = None
    /\ UNCHANGED cardLost

PressReturn ==
    /\ session = None
    /\ ~typing
    /\ ~pageOpen
    /\ Shown # None
    /\ StartASession(Shown)
    /\ returnMissed' = (returnMissed \/ typing \/ pageOpen \/ session' # Shown)
    /\ UNCHANGED paired

TapAWidget(mac) ==
    /\ mac \in paired
    /\ StartASession(mac)
    /\ UNCHANGED <<paired, returnMissed>>

EndTheSession ==
    /\ session # None
    /\ session' = None
    /\ card' \in {session, None}
    /\ UNCHANGED <<paired, lastUsed, chosen, typing, pageOpen, returnMissed, cardLost>>

AConnectionFails(mac) ==
    /\ session = None
    /\ mac \in paired
    /\ card' = mac
    /\ UNCHANGED <<paired, lastUsed, chosen, session, typing, pageOpen, returnMissed, cardLost>>

CloseTheCard ==
    /\ CardIsOnThePage
    /\ card' = None
    /\ UNCHANGED <<paired, lastUsed, chosen, session, typing, pageOpen, returnMissed, cardLost>>

RemoveTheShownMac ==
    /\ session = None
    /\ Shown # None
    /\ paired' = paired \ {Shown}
    /\ chosen' = None
    /\ pageOpen' = FALSE
    /\ card' = None
    /\ UNCHANGED <<lastUsed, session, typing, returnMissed, cardLost>>

TypeInTheSearch ==
    /\ session = None
    /\ ~pageOpen
    /\ typing' = ~typing
    /\ UNCHANGED <<paired, lastUsed, chosen, session, pageOpen, returnMissed, card, cardLost>>

OpenOrCloseAPage ==
    /\ session = None
    /\ pageOpen' = ~pageOpen
    /\ UNCHANGED <<paired, lastUsed, chosen, session, typing, returnMissed, card, cardLost>>

StopTheApp ==
    /\ session' = None
    /\ chosen' = None
    /\ typing' = FALSE
    /\ pageOpen' = FALSE
    /\ card' = None
    /\ UNCHANGED <<paired, lastUsed, returnMissed, cardLost>>

Next ==
    \/ \E mac \in Macs : TapAMac(mac) \/ TapAWidget(mac) \/ AConnectionFails(mac)
    \/ PressReturn
    \/ EndTheSession
    \/ CloseTheCard
    \/ RemoveTheShownMac
    \/ TypeInTheSearch
    \/ OpenOrCloseAPage
    \/ StopTheApp

Spec == Init /\ [][Next]_vars

TheShownMacIsPaired == Shown = None \/ Shown \in paired

AMacShowsWhenOneIsPaired == paired # {} => Shown # None

TheMacOfTheSessionShowsNext == session # None => Shown = session

ReturnOpensOnlyTheShownMac == ~returnMissed

ATapKeepsTheCard == ~cardLost

ThePersonCanReachTheCard ==
    card # None => CardIsOnThePage \/ \E mac \in paired : RowHasTheMark(mac)

=============================================================================

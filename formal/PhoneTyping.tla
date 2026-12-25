---- MODULE PhoneTyping ----
EXTENDS Naturals

CONSTANTS EventLimit, Fields

VARIABLES focus, shown, opener, closedFor, refused, hardware, waitingText, heldKeys, keyboard,
          commits, arrivals, lostSecret, lostChoice, events

vars == <<focus, shown, opener, closedFor, refused, hardware, waitingText, heldKeys, keyboard,
          commits, arrivals, lostSecret, lostChoice, events>>

NoField == 0

PhoneKeysOpen == shown /\ keyboard = "phone" /\ ~refused /\ ~hardware

Init ==
    /\ focus = NoField
    /\ shown = FALSE
    /\ opener = "nobody"
    /\ closedFor = NoField
    /\ refused = FALSE
    /\ hardware = FALSE
    /\ waitingText = FALSE
    /\ heldKeys = 0
    /\ keyboard = "phone"
    /\ commits = 0
    /\ arrivals = 0
    /\ lostSecret = FALSE
    /\ lostChoice = FALSE
    /\ events = 0

FocusField(field) ==
    /\ events < EventLimit
    /\ field # focus
    /\ focus' = field
    /\ closedFor' = IF field = closedFor THEN closedFor ELSE NoField
    /\ events' = events + 1
    /\ UNCHANGED <<shown, opener, refused, hardware, waitingText, heldKeys, keyboard, commits, arrivals, lostSecret, lostChoice>>

OpenByItself ==
    /\ focus # NoField
    /\ ~shown
    /\ ~refused
    /\ ~hardware
    /\ closedFor = NoField
    /\ shown' = TRUE
    /\ opener' = "itself"
    /\ UNCHANGED <<focus, closedFor, refused, hardware, waitingText, heldKeys, keyboard, commits, arrivals, lostSecret, lostChoice, events>>

CloseByItself ==
    /\ focus = NoField
    /\ shown
    /\ opener = "itself"
    /\ ~hardware
    /\ shown' = FALSE
    /\ opener' = "nobody"
    /\ waitingText' = FALSE
    /\ arrivals' = IF waitingText /\ ~refused THEN arrivals + 1 ELSE arrivals
    /\ commits' = IF waitingText /\ ~refused THEN commits + 1 ELSE commits
    /\ heldKeys' = 0
    /\ lostChoice' = (lostChoice \/ opener = "person")
    /\ UNCHANGED <<focus, closedFor, refused, hardware, keyboard, lostSecret, events>>

PersonOpens ==
    /\ events < EventLimit
    /\ ~shown
    /\ shown' = TRUE
    /\ opener' = "person"
    /\ closedFor' = NoField
    /\ events' = events + 1
    /\ UNCHANGED <<focus, refused, hardware, waitingText, heldKeys, keyboard, commits, arrivals, lostSecret, lostChoice>>

PersonCloses ==
    /\ events < EventLimit
    /\ shown
    /\ ~waitingText
    /\ shown' = FALSE
    /\ opener' = "nobody"
    /\ closedFor' = focus
    /\ heldKeys' = 0
    /\ events' = events + 1
    /\ UNCHANGED <<focus, refused, hardware, waitingText, keyboard, commits, arrivals, lostSecret, lostChoice>>

Compose ==
    /\ events < EventLimit
    /\ PhoneKeysOpen
    /\ ~waitingText
    /\ waitingText' = TRUE
    /\ events' = events + 1
    /\ UNCHANGED <<focus, shown, opener, closedFor, refused, hardware, heldKeys, keyboard, commits, arrivals, lostSecret, lostChoice>>

Commit ==
    /\ waitingText
    /\ PhoneKeysOpen
    /\ waitingText' = FALSE
    /\ commits' = commits + 1
    /\ arrivals' = arrivals + 1
    /\ UNCHANGED <<focus, shown, opener, closedFor, refused, hardware, heldKeys, keyboard, lostSecret, lostChoice, events>>

HoldKey ==
    /\ events < EventLimit
    /\ PhoneKeysOpen
    /\ heldKeys = 0
    /\ heldKeys' = 1
    /\ events' = events + 1
    /\ UNCHANGED <<focus, shown, opener, closedFor, refused, hardware, waitingText, keyboard, commits, arrivals, lostSecret, lostChoice>>

SwapToMacKeys ==
    /\ events < EventLimit
    /\ PhoneKeysOpen
    /\ keyboard' = "mac"
    /\ heldKeys' = 0
    /\ waitingText' = FALSE
    /\ commits' = IF waitingText THEN commits + 1 ELSE commits
    /\ arrivals' = IF waitingText THEN arrivals + 1 ELSE arrivals
    /\ events' = events + 1
    /\ UNCHANGED <<focus, shown, opener, closedFor, refused, hardware, lostSecret, lostChoice>>

SwapToPhoneKeys ==
    /\ events < EventLimit
    /\ shown
    /\ keyboard = "mac"
    /\ keyboard' = "phone"
    /\ events' = events + 1
    /\ UNCHANGED <<focus, shown, opener, closedFor, refused, hardware, waitingText, heldKeys, commits, arrivals, lostSecret, lostChoice>>

MacRefuses ==
    /\ events < EventLimit
    /\ ~refused
    /\ refused' = TRUE
    /\ waitingText' = FALSE
    /\ heldKeys' = 0
    /\ events' = events + 1
    /\ UNCHANGED <<focus, shown, opener, closedFor, hardware, keyboard, commits, arrivals, lostSecret, lostChoice>>

MacAccepts ==
    /\ refused
    /\ refused' = FALSE
    /\ UNCHANGED <<focus, shown, opener, closedFor, hardware, waitingText, heldKeys, keyboard, commits, arrivals, lostSecret, lostChoice, events>>

TypeWhileRefused ==
    /\ refused
    /\ shown
    /\ lostSecret' = lostSecret
    /\ UNCHANGED <<focus, shown, opener, closedFor, refused, hardware, waitingText, heldKeys, keyboard, commits, arrivals, lostChoice, events>>

ConnectHardwareKeys ==
    /\ events < EventLimit
    /\ ~hardware
    /\ hardware' = TRUE
    /\ heldKeys' = 0
    /\ waitingText' = FALSE
    /\ commits' = IF waitingText THEN commits + 1 ELSE commits
    /\ arrivals' = IF waitingText THEN arrivals + 1 ELSE arrivals
    /\ events' = events + 1
    /\ UNCHANGED <<focus, shown, opener, closedFor, refused, keyboard, lostSecret, lostChoice>>

Rest ==
    /\ events = EventLimit
    /\ UNCHANGED vars

Next ==
    \/ \E field \in 0..Fields : FocusField(field)
    \/ OpenByItself
    \/ CloseByItself
    \/ PersonOpens
    \/ PersonCloses
    \/ Compose
    \/ Commit
    \/ HoldKey
    \/ SwapToMacKeys
    \/ SwapToPhoneKeys
    \/ MacRefuses
    \/ MacAccepts
    \/ TypeWhileRefused
    \/ ConnectHardwareKeys
    \/ Rest

Spec == Init /\ [][Next]_vars /\ WF_vars(OpenByItself) /\ WF_vars(CloseByItself) /\ WF_vars(MacAccepts)

TypeOK ==
    /\ focus \in 0..Fields
    /\ shown \in BOOLEAN
    /\ opener \in {"nobody", "itself", "person"}
    /\ closedFor \in 0..Fields
    /\ heldKeys \in 0..1
    /\ keyboard \in {"mac", "phone"}
    /\ commits \in 0..EventLimit
    /\ arrivals \in 0..(2 * EventLimit)
    /\ events \in 0..EventLimit

ACompositionArrivesOneTime == arrivals = commits

ARefusingMacGetsNoText == ~lostSecret

AClosedKeyboardStaysClosed == (closedFor # NoField /\ closedFor = focus) => ~shown

TheMacKeysHoldNoOldKey == keyboard = "mac" => heldKeys = 0

AKeyboardOfThePersonStays == ~lostChoice

AFieldGetsAKeyboard ==
    (focus # NoField /\ ~shown /\ ~hardware /\ closedFor = NoField /\ events = EventLimit) ~> (shown \/ hardware)
====

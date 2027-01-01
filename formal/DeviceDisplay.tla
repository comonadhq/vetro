---- MODULE DeviceDisplay ----
EXTENDS Naturals

CONSTANTS ShapeLimit, EventLimit

Shapes == 1..ShapeLimit
Requests == {"none", "size", "choice", "end"}
Pictures == {"on", "starting", "off"}
Windows == {"none", "asked", "known", "moving", "placed"}

VARIABLES shape, timer, allowed, due, sent, open, shown, checkDue, picture, stopped,
          events, takenAway, repeated, lostAnswer, window, ending

vars == <<shape, timer, allowed, due, sent, open, shown, checkDue, picture, stopped,
          events, takenAway, repeated, lostAnswer, window, ending>>

Init ==
    /\ shape = 1
    /\ timer = TRUE
    /\ allowed \in BOOLEAN
    /\ due \in BOOLEAN
    /\ sent = 0
    /\ open = "none"
    /\ shown = "other"
    /\ checkDue = FALSE
    /\ picture = "on"
    /\ stopped = FALSE
    /\ events = 0
    /\ takenAway = FALSE
    /\ repeated = FALSE
    /\ lostAnswer = FALSE
    /\ window = "none"
    /\ ending = FALSE

Turn(s) ==
    /\ events < EventLimit
    /\ s # shape
    /\ shape' = s
    /\ timer' = TRUE
    /\ events' = events + 1
    /\ UNCHANGED <<allowed, due, sent, open, shown, checkDue, picture, stopped, takenAway, repeated, lostAnswer,
                   window, ending>>

ChangeAllowed ==
    /\ events < EventLimit
    /\ allowed' = ~allowed
    /\ timer' = TRUE
    /\ events' = events + 1
    /\ UNCHANGED <<shape, due, sent, open, shown, checkDue, picture, stopped, takenAway, repeated, lostAnswer,
                   window, ending>>

MayAsk == allowed /\ open = "none" /\ ~ending /\ (shown = "vetro" \/ due) /\ sent # shape

Settle ==
    /\ timer
    /\ timer' = FALSE
    /\ IF MayAsk /\ (shown = "vetro" \/ window = "known")
       THEN /\ open' = "size"
            /\ sent' = shape
            /\ due' = FALSE
            /\ takenAway' = (takenAway \/ (shown = "other" /\ ~due))
            /\ repeated' = (repeated \/ sent = shape)
            /\ lostAnswer' = (lostAnswer \/ open # "none")
       ELSE UNCHANGED <<open, sent, due, takenAway, repeated, lostAnswer>>
    /\ window' = IF MayAsk /\ shown = "other" /\ window = "none" THEN "asked" ELSE window
    /\ UNCHANGED <<shape, allowed, shown, checkDue, picture, stopped, events, ending>>

ListWindows(hasWindow) ==
    /\ window = "asked"
    /\ hasWindow => ~stopped
    /\ window' = IF hasWindow THEN "known" ELSE "none"
    /\ timer' = (timer \/ hasWindow)
    /\ UNCHANGED <<shape, allowed, due, sent, open, shown, checkDue, picture, stopped, events, takenAway, repeated,
                   lostAnswer, ending>>

MoveWindow(isDone) ==
    /\ window = "moving"
    /\ isDone => ~stopped
    /\ window' = IF isDone THEN "placed" ELSE "none"
    /\ ending' = ~isDone
    /\ UNCHANGED <<shape, timer, allowed, due, sent, open, shown, checkDue, picture, stopped, events, takenAway,
                   repeated, lostAnswer>>

EndDisplay ==
    /\ ending
    /\ open = "none"
    /\ open' = "end"
    /\ sent' = 0
    /\ UNCHANGED <<shape, timer, allowed, due, shown, checkDue, picture, stopped, events, takenAway, repeated,
                   lostAnswer, window, ending>>

ChooseOther ==
    /\ events < EventLimit
    /\ open = "none"
    /\ ~ending
    /\ open' = "choice"
    /\ due' = FALSE
    /\ window' = IF shown = "other" THEN "none" ELSE window
    /\ events' = events + 1
    /\ UNCHANGED <<shape, timer, allowed, sent, shown, checkDue, picture, stopped, takenAway, repeated, lostAnswer,
                   ending>>

Answer(isAccepted) ==
    /\ open # "none"
    /\ isAccepted => ~(stopped /\ open = "size")
    /\ open = "end" => isAccepted
    /\ open' = "none"
    /\ shown' = IF ~isAccepted THEN shown ELSE IF open = "size" THEN "vetro" ELSE "other"
    /\ window' = CASE shown' = "other" -> "none"
                   [] shown = "other" /\ shown' = "vetro" -> "moving"
                   [] OTHER -> window
    /\ ending' = (ending /\ shown' = "vetro")
    /\ timer' = TRUE
    /\ picture' = IF isAccepted /\ ~(stopped /\ open = "end") THEN "on" ELSE picture
    /\ stopped' = (stopped /\ (~isAccepted \/ open = "end"))
    /\ UNCHANGED <<shape, allowed, due, sent, checkDue, events, takenAway, repeated, lostAnswer>>

DisplaysChange ==
    /\ events < EventLimit
    /\ checkDue' = TRUE
    /\ events' = events + 1
    /\ UNCHANGED <<shape, timer, allowed, due, sent, open, shown, picture, stopped, takenAway, repeated, lostAnswer,
                   window, ending>>

CheckDisplays ==
    /\ checkDue
    /\ open = "none"
    /\ checkDue' = FALSE
    /\ lostAnswer' = (lostAnswer \/ open # "none")
    /\ picture' = IF stopped THEN picture ELSE "starting"
    /\ UNCHANGED <<shape, timer, allowed, due, sent, open, shown, stopped, events, takenAway, repeated, window,
                   ending>>

PictureStarts ==
    /\ picture = "starting"
    /\ picture' = IF stopped THEN "off" ELSE "on"
    /\ UNCHANGED <<shape, timer, allowed, due, sent, open, shown, checkDue, stopped, events, takenAway, repeated,
                   lostAnswer, window, ending>>

StopAtTheMac ==
    /\ events < EventLimit
    /\ ~stopped
    /\ stopped' = TRUE
    /\ picture' = IF picture = "starting" THEN picture ELSE "off"
    /\ events' = events + 1
    /\ UNCHANGED <<shape, timer, allowed, due, sent, open, shown, checkDue, takenAway, repeated, lostAnswer,
                   window, ending>>

Rest ==
    /\ ~timer
    /\ open = "none"
    /\ ~checkDue
    /\ picture # "starting"
    /\ window \notin {"asked", "moving"}
    /\ ~ending
    /\ UNCHANGED vars

Next ==
    \/ \E s \in Shapes : Turn(s)
    \/ ChangeAllowed
    \/ Settle
    \/ \E hasWindow \in BOOLEAN : ListWindows(hasWindow)
    \/ \E isDone \in BOOLEAN : MoveWindow(isDone)
    \/ EndDisplay
    \/ ChooseOther
    \/ \E isAccepted \in BOOLEAN : Answer(isAccepted)
    \/ DisplaysChange
    \/ CheckDisplays
    \/ PictureStarts
    \/ StopAtTheMac
    \/ Rest

Spec ==
    /\ Init
    /\ [][Next]_vars
    /\ WF_vars(Settle)
    /\ WF_vars(\E hasWindow \in BOOLEAN : ListWindows(hasWindow))
    /\ WF_vars(\E isDone \in BOOLEAN : MoveWindow(isDone))
    /\ WF_vars(EndDisplay)
    /\ WF_vars(\E isAccepted \in BOOLEAN : Answer(isAccepted))
    /\ WF_vars(CheckDisplays)
    /\ WF_vars(PictureStarts)

TypeOK ==
    /\ shape \in Shapes
    /\ timer \in BOOLEAN
    /\ allowed \in BOOLEAN
    /\ due \in BOOLEAN
    /\ sent \in 0..ShapeLimit
    /\ open \in Requests
    /\ shown \in {"vetro", "other"}
    /\ checkDue \in BOOLEAN
    /\ picture \in Pictures
    /\ stopped \in BOOLEAN
    /\ events \in 0..EventLimit
    /\ takenAway \in BOOLEAN
    /\ repeated \in BOOLEAN
    /\ lostAnswer \in BOOLEAN
    /\ window \in Windows
    /\ ending \in BOOLEAN

NobodyIsTakenAway == ~takenAway
ASizeGoesOutOneTime == ~repeated
EachRequestKeepsItsAnswer == ~lostAnswer
AStopKeepsThePictureOff == stopped => picture # "on"
AFirstDisplayHasAWindow == open = "size" /\ shown = "other" => window = "known"
AnEmptyDisplayIsOnItsWayOut == shown = "vetro" /\ window = "none" => ending
NoDisplayStaysEmpty == (shown = "vetro" /\ window = "moving") ~> (window = "placed" \/ shown = "other")
TheLastShapeGoesOut == <>[](shown = "vetro" /\ allowed => sent = shape)

====

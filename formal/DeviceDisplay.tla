---- MODULE DeviceDisplay ----
EXTENDS Naturals

CONSTANTS ShapeLimit, EventLimit

Shapes == 1..ShapeLimit
Requests == {"none", "size", "choice"}
Pictures == {"on", "starting", "off"}

VARIABLES shape, timer, allowed, due, sent, open, shown, checkDue, picture, stopped,
          events, takenAway, repeated, lostAnswer

vars == <<shape, timer, allowed, due, sent, open, shown, checkDue, picture, stopped,
          events, takenAway, repeated, lostAnswer>>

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

Turn(s) ==
    /\ events < EventLimit
    /\ s # shape
    /\ shape' = s
    /\ timer' = TRUE
    /\ events' = events + 1
    /\ UNCHANGED <<allowed, due, sent, open, shown, checkDue, picture, stopped, takenAway, repeated, lostAnswer>>

ChangeAllowed ==
    /\ events < EventLimit
    /\ allowed' = ~allowed
    /\ timer' = TRUE
    /\ events' = events + 1
    /\ UNCHANGED <<shape, due, sent, open, shown, checkDue, picture, stopped, takenAway, repeated, lostAnswer>>

Settle ==
    /\ timer
    /\ timer' = FALSE
    /\ IF /\ allowed
          /\ open = "none"
          /\ shown = "vetro" \/ due
          /\ sent # shape
       THEN /\ open' = "size"
            /\ sent' = shape
            /\ due' = FALSE
            /\ takenAway' = (takenAway \/ (shown = "other" /\ ~due))
            /\ repeated' = (repeated \/ sent = shape)
            /\ lostAnswer' = (lostAnswer \/ open # "none")
       ELSE UNCHANGED <<open, sent, due, takenAway, repeated, lostAnswer>>
    /\ UNCHANGED <<shape, allowed, shown, checkDue, picture, stopped, events>>

ChooseOther ==
    /\ events < EventLimit
    /\ open = "none"
    /\ open' = "choice"
    /\ due' = FALSE
    /\ events' = events + 1
    /\ UNCHANGED <<shape, timer, allowed, sent, shown, checkDue, picture, stopped, takenAway, repeated, lostAnswer>>

Answer(isAccepted) ==
    /\ open # "none"
    /\ isAccepted => ~(stopped /\ open = "size")
    /\ open' = "none"
    /\ shown' = IF ~isAccepted THEN shown ELSE IF open = "size" THEN "vetro" ELSE "other"
    /\ timer' = TRUE
    /\ picture' = IF isAccepted THEN "on" ELSE picture
    /\ stopped' = (stopped /\ ~isAccepted)
    /\ UNCHANGED <<shape, allowed, due, sent, checkDue, events, takenAway, repeated, lostAnswer>>

DisplaysChange ==
    /\ events < EventLimit
    /\ checkDue' = TRUE
    /\ events' = events + 1
    /\ UNCHANGED <<shape, timer, allowed, due, sent, open, shown, picture, stopped, takenAway, repeated, lostAnswer>>

CheckDisplays ==
    /\ checkDue
    /\ open = "none"
    /\ checkDue' = FALSE
    /\ lostAnswer' = (lostAnswer \/ open # "none")
    /\ picture' = IF stopped THEN picture ELSE "starting"
    /\ UNCHANGED <<shape, timer, allowed, due, sent, open, shown, stopped, events, takenAway, repeated>>

PictureStarts ==
    /\ picture = "starting"
    /\ picture' = IF stopped THEN "off" ELSE "on"
    /\ UNCHANGED <<shape, timer, allowed, due, sent, open, shown, checkDue, stopped, events, takenAway, repeated,
                   lostAnswer>>

StopAtTheMac ==
    /\ events < EventLimit
    /\ ~stopped
    /\ stopped' = TRUE
    /\ picture' = IF picture = "starting" THEN picture ELSE "off"
    /\ events' = events + 1
    /\ UNCHANGED <<shape, timer, allowed, due, sent, open, shown, checkDue, takenAway, repeated, lostAnswer>>

Rest ==
    /\ ~timer
    /\ open = "none"
    /\ ~checkDue
    /\ picture # "starting"
    /\ UNCHANGED vars

Next ==
    \/ \E s \in Shapes : Turn(s)
    \/ ChangeAllowed
    \/ Settle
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

NobodyIsTakenAway == ~takenAway
ASizeGoesOutOneTime == ~repeated
EachRequestKeepsItsAnswer == ~lostAnswer
AStopKeepsThePictureOff == stopped => picture # "on"
TheLastShapeGoesOut == <>[](shown = "vetro" /\ allowed => sent = shape)

====

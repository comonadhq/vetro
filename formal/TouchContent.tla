---- MODULE TouchContent ----
EXTENDS Naturals, Sequences

CONSTANTS MaxTouches, MaxLane

Kinds == {"page", "text", "handle", "movable"}
Stages == {"up", "landed", "waiting", "scrolling", "guess", "held", "selecting", "dragging", "suppressed"}
Holding == {"selecting", "dragging"}
Scrolling == {"scrolling", "guess"}

VARIABLES
    stage,
    touch,
    kind,
    questions,
    answers,
    events,
    otherHolds,
    macLeft,
    macScroll,
    badPress,
    badAnswer,
    badOrder

vars == <<stage, touch, kind, questions, answers, events, otherHolds, macLeft, macScroll, badPress, badAnswer, badOrder>>

None == "none"
Unknown == "unknown"

TypeOK ==
    /\ stage \in Stages
    /\ touch \in 0..MaxTouches
    /\ kind \in Kinds \cup {None, Unknown}
    /\ Len(questions) <= MaxLane
    /\ Len(answers) <= MaxLane
    /\ Len(events) <= MaxLane
    /\ otherHolds \in BOOLEAN
    /\ macLeft \in {None, "picture", "other"}
    /\ macScroll \in BOOLEAN
    /\ badPress \in BOOLEAN
    /\ badAnswer \in BOOLEAN
    /\ badOrder \in BOOLEAN

Init ==
    /\ stage = "up"
    /\ touch = 0
    /\ kind = None
    /\ questions = <<>>
    /\ answers = <<>>
    /\ events = <<>>
    /\ otherHolds = FALSE
    /\ macLeft = None
    /\ macScroll = FALSE
    /\ badPress = FALSE
    /\ badAnswer = FALSE
    /\ badOrder = FALSE

HasRoom(count) == Len(events) + count <= MaxLane

Send(list) == events' = events \o list

Land ==
    /\ stage = "up"
    /\ touch < MaxTouches
    /\ Len(questions) < MaxLane
    /\ stage' = "landed"
    /\ touch' = touch + 1
    /\ kind' = None
    /\ questions' = Append(questions, <<touch + 1, FALSE>>)
    /\ UNCHANGED <<answers, events, otherHolds, macLeft, macScroll, badPress, badAnswer, badOrder>>

StartPress(known) ==
    IF otherHolds
    THEN /\ stage' = "suppressed"
         /\ UNCHANGED <<events, badPress>>
    ELSE /\ stage' = "dragging"
         /\ Send(<<"left down">>)
         /\ badPress' = (badPress \/ (known \notin {"handle", "movable"} /\ stage # "held"))

Slide ==
    /\ stage = "landed"
    /\ HasRoom(1)
    /\ IF kind \in {"handle", "movable"}
       THEN StartPress(kind)
       ELSE /\ stage' = IF kind = None THEN "waiting" ELSE "scrolling"
            /\ IF kind = None THEN UNCHANGED events ELSE Send(<<"scroll began">>)
            /\ UNCHANGED badPress
    /\ UNCHANGED <<touch, kind, questions, answers, otherHolds, macLeft, macScroll, badAnswer, badOrder>>

WaitEnds ==
    /\ stage = "waiting"
    /\ HasRoom(1)
    /\ stage' = "guess"
    /\ Send(<<"scroll began">>)
    /\ UNCHANGED <<touch, kind, questions, answers, otherHolds, macLeft, macScroll, badPress, badAnswer, badOrder>>

StartSelection ==
    IF otherHolds
    THEN /\ stage' = "suppressed"
         /\ UNCHANGED events
    ELSE /\ stage' = "selecting"
         /\ Send(<<"left down">>)

HoldCounts ==
    /\ stage = "landed"
    /\ HasRoom(1)
    /\ IF kind = "text"
       THEN StartSelection
       ELSE /\ stage' = "held"
            /\ UNCHANGED events
    /\ UNCHANGED <<touch, kind, questions, answers, otherHolds, macLeft, macScroll, badPress, badAnswer, badOrder>>

SlideAfterAHold ==
    /\ stage = "held"
    /\ HasRoom(1)
    /\ StartPress(kind)
    /\ UNCHANGED <<touch, kind, questions, answers, otherHolds, macLeft, macScroll, badAnswer, badOrder>>

MacAnswers ==
    /\ questions # <<>>
    /\ Len(answers) < MaxLane
    /\ LET number == Head(questions)[1]
           isSecond == Head(questions)[2]
       IN \/ /\ questions' = Tail(questions)
             /\ \/ \E found \in Kinds : answers' = Append(answers, <<number, found>>)
                \/ UNCHANGED answers
          \/ /\ ~isSecond
             /\ questions' = <<<<number, TRUE>>>> \o Tail(questions)
             /\ answers' = Append(answers, <<number, Unknown>>)
    /\ UNCHANGED <<stage, touch, kind, events, otherHolds, macLeft, macScroll, badPress, badAnswer, badOrder>>

TakeAnswer ==
    /\ answers # <<>>
    /\ HasRoom(2)
    /\ answers' = Tail(answers)
    /\ LET number == Head(answers)[1]
           found == Head(answers)[2]
           isMine == number = touch /\ kind \in {None, Unknown} /\ stage \notin {"up", "dragging", "suppressed"}
       IN IF ~isMine
          THEN UNCHANGED <<stage, kind, events, badPress, badAnswer>>
          ELSE /\ kind' = found
               /\ badAnswer' = (badAnswer \/ number # touch)
               /\ CASE stage = "waiting" /\ found \in {"handle", "movable"} -> StartPress(found)
                    [] stage = "waiting" /\ found \in {"page", "text"} ->
                        /\ stage' = "scrolling"
                        /\ Send(<<"scroll began">>)
                        /\ UNCHANGED badPress
                    [] stage = "waiting" /\ found = Unknown ->
                        /\ stage' = "guess"
                        /\ Send(<<"scroll began">>)
                        /\ UNCHANGED badPress
                    [] stage = "guess" /\ found = Unknown -> UNCHANGED <<stage, events, badPress>>
                    [] stage = "guess" /\ found = "handle" /\ ~otherHolds ->
                        /\ stage' = "dragging"
                        /\ Send(<<"scroll cancelled", "left down">>)
                        /\ UNCHANGED badPress
                    [] stage = "guess" /\ (found # "handle" \/ otherHolds) ->
                        /\ stage' = "scrolling"
                        /\ UNCHANGED <<events, badPress>>
                    [] stage = "held" /\ found = "text" ->
                        /\ StartSelection
                        /\ UNCHANGED badPress
                    [] OTHER -> UNCHANGED <<stage, events, badPress>>
    /\ UNCHANGED <<touch, questions, otherHolds, macLeft, macScroll, badOrder>>

End ==
    /\ stage # "up"
    /\ HasRoom(1)
    /\ stage' = "up"
    /\ IF stage \in Holding THEN Send(<<"left up">>)
       ELSE IF stage \in Scrolling THEN Send(<<"scroll ended">>)
       ELSE UNCHANGED events
    /\ UNCHANGED <<touch, kind, questions, answers, otherHolds, macLeft, macScroll, badPress, badAnswer, badOrder>>

OtherSource ==
    /\ stage \notin Holding
    /\ macLeft # "picture"
    /\ \A i \in 1..Len(events) : events[i] \notin {"left down", "left up"}
    /\ otherHolds' = ~otherHolds
    /\ macLeft' = IF otherHolds THEN None ELSE "other"
    /\ UNCHANGED <<stage, touch, kind, questions, answers, events, macScroll, badPress, badAnswer, badOrder>>

MacInjects ==
    /\ events # <<>>
    /\ events' = Tail(events)
    /\ LET event == Head(events)
       IN /\ macLeft' = CASE event = "left down" -> "picture"
                          [] event = "left up" -> None
                          [] OTHER -> macLeft
          /\ macScroll' = CASE event = "scroll began" -> TRUE
                            [] event \in {"scroll ended", "scroll cancelled"} -> FALSE
                            [] OTHER -> macScroll
          /\ badOrder' = (badOrder \/ (event \in {"left down", "left up"} /\ macLeft = "other"))
    /\ UNCHANGED <<stage, touch, kind, questions, answers, otherHolds, badPress, badAnswer>>

Next ==
    \/ Land
    \/ Slide
    \/ WaitEnds
    \/ HoldCounts
    \/ SlideAfterAHold
    \/ MacAnswers
    \/ TakeAnswer
    \/ End
    \/ OtherSource
    \/ MacInjects

Spec == Init /\ [][Next]_vars /\ WF_vars(WaitEnds) /\ WF_vars(MacInjects) /\ WF_vars(End) /\ WF_vars(TakeAnswer)

NeverBoth == ~(macLeft = "picture" /\ macScroll)

NoPressWithoutAReason == ~badPress

OldAnswerChangesNothing == ~badAnswer

OneOwner == ~badOrder

NothingAfterTheLift == (stage = "up" /\ events = <<>>) => (macLeft # "picture" /\ ~macScroll)

EachWaitEnds == (stage = "waiting") ~> (stage # "waiting")

====

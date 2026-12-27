---------------------------- MODULE HeldTouches ----------------------------
EXTENDS Sequences, Integers

CONSTANTS Touches, MaxWire

VARIABLES owner, first, isDown, tool, wire, held, isLinked, watch, silence, told

vars == <<owner, first, isDown, tool, wire, held, isLinked, watch, silence, told>>

Tools == {"none", "simulator", "pencil", "gamepad"}
Owners == {"picture", "trackpad", "simulator", "pencil", "gamepad"}
Surfaces == {"picture", "trackpad"}
Limit == 2

TypeOK ==
    /\ owner \in [Touches -> Owners \cup {"none"}]
    /\ first \in [Touches -> Owners \cup {"none"}]
    /\ isDown \in [Touches -> BOOLEAN]
    /\ tool \in Tools
    /\ wire \in Seq([kind : {"press", "lift", "on", "off"}, by : Owners])
    /\ held \subseteq Owners
    /\ isLinked \in BOOLEAN
    /\ watch \in BOOLEAN
    /\ silence \in 0..Limit
    /\ told \in BOOLEAN

Init ==
    /\ owner = [t \in Touches |-> "none"]
    /\ first = owner
    /\ isDown = [t \in Touches |-> FALSE]
    /\ tool = "none"
    /\ wire = <<>>
    /\ held = {}
    /\ isLinked = TRUE
    /\ watch = FALSE
    /\ silence = 0
    /\ told = FALSE

Active(o) == \E t \in Touches : owner[t] = o

Wanted(surface) ==
    IF tool = "gamepad" THEN "gamepad"
    ELSE IF surface = "trackpad" THEN "trackpad"
    ELSE IF tool = "none" THEN "picture"
    ELSE tool

Permits(this, that) == this = that \/ {this, that} = {"picture", "trackpad"}

IsFree(wanted) == \A t \in Touches : owner[t] = "none" \/ Permits(owner[t], wanted)

Send(messages) == IF isLinked THEN wire \o messages ELSE wire

FirstSign(o) == IF told THEN <<>> ELSE <<[kind |-> "on", by |-> o]>>

Start(t, surface) ==
    /\ ~isDown[t]
    /\ Len(wire) < MaxWire
    /\ isDown' = [isDown EXCEPT ![t] = TRUE]
    /\ LET wanted == Wanted(surface)
       IN IF IsFree(wanted)
          THEN /\ owner' = [owner EXCEPT ![t] = wanted]
               /\ first' = [first EXCEPT ![t] = wanted]
               /\ told' = TRUE
               /\ wire' = IF Active(wanted) THEN wire
                          ELSE Send(FirstSign(wanted) \o <<[kind |-> "press", by |-> wanted]>>)
          ELSE UNCHANGED <<owner, first, wire, told>>
    /\ UNCHANGED <<tool, held, isLinked, watch, silence>>

Lift(t) ==
    /\ isDown[t]
    /\ Len(wire) < MaxWire
    /\ isDown' = [isDown EXCEPT ![t] = FALSE]
    /\ owner' = [owner EXCEPT ![t] = "none"]
    /\ first' = [first EXCEPT ![t] = "none"]
    /\ LET mine == owner[t]
           isLast == mine # "none" /\ \A other \in Touches \ {t} : owner[other] # mine
       IN wire' = IF isLast THEN Send(<<[kind |-> "lift", by |-> mine]>>) ELSE wire
    /\ UNCHANGED <<tool, held, isLinked, watch, silence, told>>

Release ==
    /\ owner' = [t \in Touches |-> "none"]
    /\ LET active == {o \in Owners : Active(o)}
           lifts == IF active = {} THEN <<>>
                    ELSE IF "picture" \in active /\ "trackpad" \in active
                    THEN <<[kind |-> "lift", by |-> "picture"], [kind |-> "lift", by |-> "trackpad"]>>
                    ELSE <<[kind |-> "lift", by |-> CHOOSE o \in active : TRUE]>>
       IN wire' = Send(lifts)

ChangeTool(next) ==
    /\ next # tool
    /\ Len(wire) < MaxWire
    /\ tool' = next
    /\ Release
    /\ UNCHANGED <<first, isDown, held, isLinked, watch, silence, told>>

LoseASurface ==
    /\ \E t \in Touches : owner[t] # "none"
    /\ Len(wire) < MaxWire
    /\ Release
    /\ UNCHANGED <<first, isDown, tool, held, isLinked, watch, silence, told>>

Sign ==
    /\ isLinked
    /\ told
    /\ wire = <<>>
    /\ LET isHolding == \E t \in Touches : owner[t] # "none"
       IN /\ told' = isHolding
          /\ wire' = <<[kind |-> IF isHolding THEN "on" ELSE "off", by |-> "picture"]>>
    /\ UNCHANGED <<owner, first, isDown, tool, held, isLinked, watch, silence>>

Arrive ==
    /\ wire # <<>>
    /\ wire' = Tail(wire)
    /\ LET message == Head(wire)
       IN /\ held' = IF message.kind = "press" THEN held \cup {message.by}
                     ELSE IF message.kind = "lift" THEN held \ {message.by}
                     ELSE held
          /\ watch' = IF message.kind = "on" THEN TRUE ELSE IF message.kind = "off" THEN FALSE ELSE watch
    /\ silence' = 0
    /\ UNCHANGED <<owner, first, isDown, tool, isLinked, told>>

LoseThePhone ==
    /\ isLinked
    /\ isLinked' = FALSE
    /\ wire' = <<>>
    /\ UNCHANGED <<owner, first, isDown, tool, held, watch, silence, told>>

Wait ==
    /\ watch
    /\ ~isLinked
    /\ wire = <<>>
    /\ silence < Limit
    /\ silence' = silence + 1
    /\ UNCHANGED <<owner, first, isDown, tool, wire, held, isLinked, watch, told>>

LetGo ==
    /\ watch
    /\ silence = Limit
    /\ held # {}
    /\ held' = {}
    /\ UNCHANGED <<owner, first, isDown, tool, wire, isLinked, watch, silence, told>>

Next ==
    \/ \E t \in Touches, surface \in Surfaces : Start(t, surface)
    \/ \E t \in Touches : Lift(t)
    \/ \E next \in Tools : ChangeTool(next)
    \/ LoseASurface
    \/ Sign
    \/ Arrive
    \/ LoseThePhone
    \/ Wait
    \/ LetGo

Spec ==
    /\ Init
    /\ [][Next]_vars
    /\ WF_vars(Arrive)
    /\ WF_vars(Wait)
    /\ WF_vars(LetGo)

AnOwnerStaysTheFirstOne == \A t \in Touches : owner[t] \in {"none", first[t]}

WithNoFingerTheMacHoldsNothing ==
    (\A t \in Touches : ~isDown[t]) /\ isLinked /\ wire = <<>> => held = {}

OnePointerOwner ==
    \A this, that \in Touches :
        owner[this] = "none" \/ owner[that] = "none" \/ Permits(owner[this], owner[that])

OnlyTheToolThatIsOn ==
    \A t \in Touches : owner[t] \in {"simulator", "pencil", "gamepad"} => owner[t] = tool

EachHoldHasAWatch == isLinked /\ held # {} => watch \/ wire # <<>>

ALostPhoneHoldsNothing == ~isLinked ~> held = {}

=============================================================================

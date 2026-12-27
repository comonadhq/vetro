--------------------------- MODULE GamepadHold ---------------------------
EXTENDS Sequences, Integers, FiniteSets

CONSTANTS Controls, MaxWire, MaxChanges

VARIABLES sendsReports, formIsOpen, hasPicture, fingers, held, wire, mac, takesInput, isConnected, changes

vars == <<sendsReports, formIsOpen, hasPicture, fingers, held, wire, mac, takesInput, isConnected, changes>>

Down(control) == [kind |-> "down", controls |-> {control}]
Up(control) == [kind |-> "up", controls |-> {control}]
Report(controls) == [kind |-> "report", controls |-> controls]

Messages == [kind : {"down", "up", "report"}, controls : SUBSET Controls]

HasRoom == Len(wire) < MaxWire

TypeOK ==
    /\ sendsReports \in BOOLEAN
    /\ formIsOpen \in BOOLEAN
    /\ hasPicture \in BOOLEAN
    /\ fingers \subseteq Controls
    /\ held \subseteq Controls
    /\ wire \in Seq(Messages)
    /\ mac \subseteq Controls
    /\ takesInput \in BOOLEAN
    /\ isConnected \in BOOLEAN
    /\ changes \in 0..MaxChanges

Init ==
    /\ sendsReports \in BOOLEAN
    /\ formIsOpen = TRUE
    /\ hasPicture = TRUE
    /\ fingers = {}
    /\ held = {}
    /\ wire = <<>>
    /\ mac = {}
    /\ takesInput = TRUE
    /\ isConnected = TRUE
    /\ changes = 0

RECURSIVE Lifts(_)
Lifts(controls) ==
    IF controls = {} THEN <<>>
    ELSE LET control == CHOOSE c \in controls : TRUE
         IN <<Up(control)>> \o Lifts(controls \ {control})

AllLifts == IF held = {} THEN <<>> ELSE IF sendsReports THEN <<Report({})>> ELSE Lifts(held)

Press(control) ==
    /\ formIsOpen
    /\ isConnected
    /\ HasRoom
    /\ control \notin fingers
    /\ fingers' = fingers \cup {control}
    /\ held' = IF hasPicture THEN held \cup {control} ELSE held
    /\ wire' = IF hasPicture THEN Append(wire, IF sendsReports THEN Report(held') ELSE Down(control)) ELSE wire
    /\ UNCHANGED <<sendsReports, formIsOpen, hasPicture, mac, takesInput, isConnected, changes>>

Lift(control) ==
    /\ control \in fingers
    /\ fingers' = fingers \ {control}
    /\ held' = held \ {control}
    /\ wire' = IF control \in held
               THEN Append(wire, IF sendsReports THEN Report(held') ELSE Up(control)) ELSE wire
    /\ UNCHANGED <<sendsReports, formIsOpen, hasPicture, mac, takesInput, isConnected, changes>>

LosePicture ==
    /\ hasPicture
    /\ changes < MaxChanges
    /\ hasPicture' = FALSE
    /\ changes' = changes + 1
    /\ UNCHANGED <<sendsReports, formIsOpen, fingers, held, wire, mac, takesInput, isConnected>>

ShowPicture ==
    /\ ~hasPicture
    /\ hasPicture' = TRUE
    /\ UNCHANGED <<sendsReports, formIsOpen, fingers, held, wire, mac, takesInput, isConnected, changes>>

LeaveForm ==
    /\ formIsOpen
    /\ changes < MaxChanges
    /\ formIsOpen' = FALSE
    /\ fingers' = {}
    /\ held' = {}
    /\ wire' = wire \o AllLifts
    /\ changes' = changes + 1
    /\ UNCHANGED <<sendsReports, hasPicture, mac, takesInput, isConnected>>

OpenForm ==
    /\ ~formIsOpen
    /\ isConnected
    /\ formIsOpen' = TRUE
    /\ UNCHANGED <<sendsReports, hasPicture, fingers, held, wire, mac, takesInput, isConnected, changes>>

Deliver ==
    /\ wire # <<>>
    /\ wire' = Tail(wire)
    /\ LET message == Head(wire)
       IN mac' = IF ~takesInput THEN mac
                 ELSE CASE message.kind = "down" -> mac \cup message.controls
                        [] message.kind = "up" -> mac \ message.controls
                        [] OTHER -> message.controls
    /\ UNCHANGED <<sendsReports, formIsOpen, hasPicture, fingers, held, takesInput, isConnected, changes>>

Block ==
    /\ takesInput
    /\ changes < MaxChanges
    /\ takesInput' = FALSE
    /\ mac' = {}
    /\ changes' = changes + 1
    /\ UNCHANGED <<sendsReports, formIsOpen, hasPicture, fingers, held, wire, isConnected>>

Unblock ==
    /\ ~takesInput
    /\ isConnected
    /\ takesInput' = TRUE
    /\ UNCHANGED <<sendsReports, formIsOpen, hasPicture, fingers, held, wire, mac, isConnected, changes>>

Disconnect ==
    /\ isConnected
    /\ isConnected' = FALSE
    /\ formIsOpen' = FALSE
    /\ fingers' = {}
    /\ held' = {}
    /\ wire' = <<>>
    /\ takesInput' = FALSE
    /\ mac' = {}
    /\ UNCHANGED <<sendsReports, hasPicture, changes>>

Reconnect ==
    /\ ~isConnected
    /\ isConnected' = TRUE
    /\ takesInput' = TRUE
    /\ UNCHANGED <<sendsReports, formIsOpen, hasPicture, fingers, held, wire, mac, changes>>

Next ==
    \/ \E control \in Controls : Press(control) \/ Lift(control)
    \/ LosePicture
    \/ ShowPicture
    \/ LeaveForm
    \/ OpenForm
    \/ Deliver
    \/ Block
    \/ Unblock
    \/ Disconnect
    \/ Reconnect

Spec ==
    /\ Init
    /\ [][Next]_vars
    /\ WF_vars(Deliver)

ABlockedMacHoldsNothing == ~takesInput => mac = {}

NothingStaysPressed == fingers = {} /\ wire = <<>> => mac = {}

ALostPhoneHoldsNothing == ~isConnected => mac = {} /\ held = {}

EachLiftArrives == (fingers = {}) ~> (fingers # {} \/ mac = {})

=============================================================================

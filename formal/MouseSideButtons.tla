------------------------- MODULE MouseSideButtons -------------------------
EXTENDS Sequences, Integers

CONSTANTS MaxWire, MaxChanges

VARIABLES agreed, session, viewOnly, mouse, sent, wire, mac, changes

vars == <<agreed, session, viewOnly, mouse, sent, wire, mac, changes>>

Buttons == {"left", "back", "sixth"}

Known(button) == button = "left" \/ (button = "back" /\ agreed)

RECURSIVE Releases(_)
Releases(held) ==
    IF held = {} THEN <<>>
    ELSE LET button == CHOOSE one \in held : TRUE
         IN <<[button |-> button, down |-> FALSE]>> \o Releases(held \ {button})

TypeOK ==
    /\ agreed \in BOOLEAN
    /\ session \in {"none", "open"}
    /\ viewOnly \in BOOLEAN
    /\ mouse \subseteq Buttons
    /\ sent \subseteq Buttons
    /\ wire \in Seq([button : Buttons, down : BOOLEAN])
    /\ mac \subseteq Buttons
    /\ changes \in 0..MaxChanges

Init ==
    /\ agreed = FALSE
    /\ session = "none"
    /\ viewOnly = FALSE
    /\ mouse = {}
    /\ sent = {}
    /\ wire = <<>>
    /\ mac = {}
    /\ changes = 0

OpenSession ==
    /\ session = "none"
    /\ session' = "open"
    /\ agreed' \in BOOLEAN
    /\ viewOnly' = FALSE
    /\ UNCHANGED <<mouse, sent, wire, mac, changes>>

Press(button) ==
    /\ button \notin mouse
    /\ Len(wire) < MaxWire
    /\ mouse' = mouse \cup {button}
    /\ IF session = "open" /\ ~viewOnly /\ Known(button)
       THEN /\ sent' = sent \cup {button}
            /\ wire' = Append(wire, [button |-> button, down |-> TRUE])
       ELSE UNCHANGED <<sent, wire>>
    /\ UNCHANGED <<agreed, session, viewOnly, mac, changes>>

LiftButton(button) ==
    /\ button \in mouse
    /\ mouse' = mouse \ {button}
    /\ IF button \in sent
       THEN /\ sent' = sent \ {button}
            /\ wire' = Append(wire, [button |-> button, down |-> FALSE])
       ELSE UNCHANGED <<sent, wire>>
    /\ UNCHANGED <<agreed, session, viewOnly, mac, changes>>

Deliver ==
    /\ wire # <<>>
    /\ wire' = Tail(wire)
    /\ mac' = IF viewOnly THEN mac
              ELSE IF Head(wire).down THEN mac \cup {Head(wire).button}
              ELSE mac \ {Head(wire).button}
    /\ UNCHANGED <<agreed, session, viewOnly, mouse, sent, changes>>

StartViewOnly ==
    /\ session = "open"
    /\ ~viewOnly
    /\ changes < MaxChanges
    /\ viewOnly' = TRUE
    /\ mac' = {}
    /\ sent' = {}
    /\ wire' = wire \o Releases(sent)
    /\ changes' = changes + 1
    /\ UNCHANGED <<agreed, session, mouse>>

EndViewOnly ==
    /\ viewOnly
    /\ viewOnly' = FALSE
    /\ UNCHANGED <<agreed, session, mouse, sent, wire, mac, changes>>

EndSession ==
    /\ session = "open"
    /\ changes < MaxChanges
    /\ session' = "none"
    /\ agreed' = FALSE
    /\ viewOnly' = FALSE
    /\ mac' = {}
    /\ sent' = {}
    /\ wire' = <<>>
    /\ changes' = changes + 1
    /\ UNCHANGED mouse

Next ==
    \/ OpenSession
    \/ \E button \in Buttons : Press(button)
    \/ \E button \in Buttons : LiftButton(button)
    \/ Deliver
    \/ StartViewOnly
    \/ EndViewOnly
    \/ EndSession

Spec == Init /\ [][Next]_vars /\ WF_vars(Deliver)

AnOlderMacGetsNoSideButton ==
    ~agreed => /\ "back" \notin mac
               /\ \A place \in 1..Len(wire) : wire[place].button # "back"

AnUnknownButtonDoesNothing == sent \subseteq mouse \ {"sixth"}

ABlockedMacHoldsNoButton == session = "none" \/ viewOnly => mac = {}

NoButtonStaysDown == mouse = {} /\ wire = <<>> => mac = {}

ALiftedButtonGoesUp == (mouse = {}) ~> (mouse # {} \/ mac = {})

=============================================================================

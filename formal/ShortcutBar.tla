---------------------------- MODULE ShortcutBar ----------------------------
EXTENDS Naturals, Sequences

CONSTANT EventLimit

VARIABLES lists, saved, inSession, pins, pinRemoved, editor, front, editorSent, otherChanged, events

vars == <<lists, saved, inSession, pins, pinRemoved, editor, front, editorSent, otherChanged, events>>

Scopes == {"browser", "notes", "general"}

Keys == {"default", "own", "pin"}

NoList == <<"none">>

Shown(all, scope) ==
    IF all[scope] # NoList THEN all[scope]
    ELSE IF scope = "notes" /\ all["general"] # NoList THEN all["general"]
    ELSE <<"default">>

Without(keys, key) == SelectSeq(keys, LAMBDA one: one # key)

Has(keys, key) == \E place \in 1..Len(keys) : keys[place] = key

Added(keys, key) == <<key>> \o Without(keys, key)

TypeOK ==
    /\ \A scope \in Scopes : lists[scope] = NoList \/ \A place \in 1..Len(lists[scope]) : lists[scope][place] \in Keys
    /\ inSession \in BOOLEAN
    /\ pins \in BOOLEAN
    /\ pinRemoved \in BOOLEAN
    /\ editor \in Scopes \cup {"closed"}
    /\ front \in Scopes
    /\ editorSent \in BOOLEAN
    /\ otherChanged \in BOOLEAN
    /\ events \in 0..EventLimit

Init ==
    /\ lists = [scope \in Scopes |-> NoList]
    /\ saved = lists
    /\ inSession = FALSE
    /\ pins = TRUE
    /\ pinRemoved = FALSE
    /\ editor = "closed"
    /\ front \in Scopes
    /\ editorSent = FALSE
    /\ otherChanged = FALSE
    /\ events = 0

StartSession ==
    /\ events < EventLimit
    /\ LET moved == IF pins THEN [saved EXCEPT !["notes"] = Added(Shown(saved, "notes"), "pin")] ELSE saved
       IN  /\ lists' = moved
           /\ saved' = moved
    /\ inSession' = TRUE
    /\ pins' = FALSE
    /\ editor' = "closed"
    /\ events' = events + 1
    /\ UNCHANGED <<pinRemoved, front, editorSent, otherChanged>>

OpenEditor ==
    /\ events < EventLimit
    /\ inSession
    /\ editor = "closed"
    /\ editor' = front
    /\ events' = events + 1
    /\ UNCHANGED <<lists, saved, inSession, pins, pinRemoved, front, editorSent, otherChanged>>

CloseEditor ==
    /\ editor # "closed"
    /\ editor' = "closed"
    /\ UNCHANGED <<lists, saved, inSession, pins, pinRemoved, front, editorSent, otherChanged, events>>

ChangeFrontApp ==
    /\ events < EventLimit
    /\ front' \in Scopes \ {front}
    /\ events' = events + 1
    /\ UNCHANGED <<lists, saved, inSession, pins, pinRemoved, editor, editorSent, otherChanged>>

Change(next) ==
    /\ events < EventLimit
    /\ lists' = [lists EXCEPT ![editor] = next]
    /\ saved' = lists'
    /\ otherChanged' = (otherChanged \/ \E other \in Scopes \ {editor} :
        /\ ~(editor = "general" /\ other = "notes" /\ lists["notes"] = NoList)
        /\ Shown(lists', other) # Shown(lists, other))
    /\ events' = events + 1
    /\ UNCHANGED <<inSession, pins, editor, front, editorSent>>

AddKey ==
    /\ editor # "closed"
    /\ Change(Added(Shown(lists, editor), "own"))
    /\ UNCHANGED pinRemoved

RemoveKey ==
    /\ editor # "closed"
    /\ \E key \in Keys :
        /\ Has(Shown(lists, editor), key)
        /\ Change(Without(Shown(lists, editor), key))
        /\ pinRemoved' = (pinRemoved \/ (key = "pin" /\ editor = "notes"))

ResetKeys ==
    /\ editor # "closed"
    /\ lists[editor] # NoList
    /\ Change(NoList)
    /\ pinRemoved' = (pinRemoved \/ editor = "notes")

PressKey ==
    /\ events < EventLimit
    /\ editor = "closed"
    /\ editorSent' = (editorSent \/ editor # "closed")
    /\ events' = events + 1
    /\ UNCHANGED <<lists, saved, inSession, pins, pinRemoved, editor, front, otherChanged>>

Rest ==
    /\ events = EventLimit
    /\ UNCHANGED vars

Next ==
    \/ StartSession
    \/ OpenEditor
    \/ CloseEditor
    \/ ChangeFrontApp
    \/ AddKey
    \/ RemoveKey
    \/ ResetKeys
    \/ PressKey
    \/ Rest

Spec == Init /\ [][Next]_vars

NoKeyIsThereTwice ==
    \A scope \in Scopes : \A one, two \in 1..Len(lists[scope]) :
        one # two => lists[scope][one] # lists[scope][two]

AChangeStaysInItsList == ~otherChanged

EachChangeIsSaved == saved = lists

OldPinsMoveOneTime == pinRemoved => ~Has(lists["notes"], "pin")

TheEditorSendsNothing == ~editorSent
=============================================================================

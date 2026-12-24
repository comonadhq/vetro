--------------------------- MODULE CleanMacSafety ---------------------------
EXTENDS Integers, FiniteSets

CONSTANTS Lifetime, MaxScans

Items == {"cache", "photo", "trash"}
MadeAgain == {"cache"}

VARIABLES
    phase,
    scan,
    age,
    listed,
    choice,
    confirmed,
    control,
    stopped,
    busy,
    removed,
    faults

vars == <<phase, scan, age, listed, choice, confirmed, control, stopped, busy, removed, faults>>

TypeOK ==
    /\ phase \in {"idle", "scanning", "ready", "cleaning", "done"}
    /\ scan \in 0..MaxScans
    /\ age \in 0..Lifetime
    /\ listed \subseteq Items
    /\ choice \subseteq Items
    /\ confirmed \subseteq Items
    /\ control \in BOOLEAN
    /\ stopped \in BOOLEAN
    /\ busy \subseteq Items
    /\ removed \subseteq Items
    /\ faults \subseteq {"unlisted", "unchosen", "noControl", "afterStop", "old", "busy", "untapped"}

Init ==
    /\ phase = "idle"
    /\ scan = 0
    /\ age = 0
    /\ listed = {}
    /\ choice = {}
    /\ confirmed = {}
    /\ control = TRUE
    /\ stopped = FALSE
    /\ busy = {}
    /\ removed = {}
    /\ faults = {}

StartScan ==
    /\ phase \in {"idle", "ready", "done"}
    /\ control
    /\ scan < MaxScans
    /\ phase' = "scanning"
    /\ scan' = scan + 1
    /\ age' = 0
    /\ listed' = {}
    /\ choice' = {}
    /\ confirmed' = {}
    /\ stopped' = FALSE
    /\ UNCHANGED <<control, busy, removed, faults>>

ListItem(item) ==
    /\ phase = "scanning"
    /\ ~stopped
    /\ item \notin listed \cup removed \cup busy
    /\ listed' = listed \cup {item}
    /\ choice' = choice \cup ({item} \cap MadeAgain)
    /\ faults' = IF choice' \ choice \subseteq MadeAgain THEN faults ELSE faults \cup {"untapped"}
    /\ UNCHANGED <<phase, scan, age, confirmed, control, stopped, busy, removed>>

FinishScan ==
    /\ phase = "scanning"
    /\ phase' = "ready"
    /\ stopped' = FALSE
    /\ UNCHANGED <<scan, age, listed, choice, confirmed, control, busy, removed, faults>>

Choose(item) ==
    /\ phase \in {"scanning", "ready"}
    /\ item \in listed
    /\ choice' = IF item \in choice THEN choice \ {item} ELSE choice \cup {item}
    /\ UNCHANGED <<phase, scan, age, listed, confirmed, control, stopped, busy, removed, faults>>

Confirm ==
    /\ phase = "ready"
    /\ control
    /\ age < Lifetime
    /\ choice # {}
    /\ confirmed' = choice
    /\ phase' = "cleaning"
    /\ faults' = IF age >= Lifetime THEN faults \cup {"old"} ELSE faults
    /\ UNCHANGED <<scan, age, listed, choice, control, stopped, busy, removed>>

RemoveItem(item) ==
    /\ phase = "cleaning"
    /\ item \in confirmed \ removed
    /\ control
    /\ ~stopped
    /\ item \notin busy
    /\ removed' = removed \cup {item}
    /\ faults' = faults
        \cup (IF item \in listed THEN {} ELSE {"unlisted"})
        \cup (IF item \in choice THEN {} ELSE {"unchosen"})
        \cup (IF control THEN {} ELSE {"noControl"})
        \cup (IF stopped THEN {"afterStop"} ELSE {})
        \cup (IF item \in busy THEN {"busy"} ELSE {})
    /\ UNCHANGED <<phase, scan, age, listed, choice, confirmed, control, stopped, busy>>

EndClean ==
    /\ phase = "cleaning"
    /\ \/ stopped
       \/ ~control
       \/ (confirmed \ removed) \subseteq busy
    /\ phase' = "done"
    /\ stopped' = FALSE
    /\ listed' = {}
    /\ choice' = {}
    /\ confirmed' = {}
    /\ UNCHANGED <<scan, age, control, busy, removed, faults>>

Stop ==
    /\ phase \in {"scanning", "cleaning"}
    /\ stopped' = TRUE
    /\ UNCHANGED <<phase, scan, age, listed, choice, confirmed, control, busy, removed, faults>>

LoseControl ==
    /\ control
    /\ control' = FALSE
    /\ phase' = IF phase = "cleaning" THEN phase ELSE "idle"
    /\ listed' = IF phase = "cleaning" THEN listed ELSE {}
    /\ choice' = IF phase = "cleaning" THEN choice ELSE {}
    /\ UNCHANGED <<scan, age, confirmed, stopped, busy, removed, faults>>

RegainControl ==
    /\ ~control
    /\ phase # "cleaning"
    /\ control' = TRUE
    /\ UNCHANGED <<phase, scan, age, listed, choice, confirmed, stopped, busy, removed, faults>>

AppOpens(item) ==
    /\ item \in MadeAgain
    /\ busy' = IF item \in busy THEN busy \ {item} ELSE busy \cup {item}
    /\ UNCHANGED <<phase, scan, age, listed, choice, confirmed, control, stopped, removed, faults>>

PassTime ==
    /\ phase = "ready"
    /\ age < Lifetime
    /\ age' = age + 1
    /\ UNCHANGED <<phase, scan, listed, choice, confirmed, control, stopped, busy, removed, faults>>

Next ==
    \/ StartScan
    \/ \E item \in Items : ListItem(item)
    \/ FinishScan
    \/ \E item \in Items : Choose(item)
    \/ Confirm
    \/ \E item \in Items : RemoveItem(item)
    \/ EndClean
    \/ Stop
    \/ LoseControl
    \/ RegainControl
    \/ \E item \in Items : AppOpens(item)
    \/ PassTime

Spec == Init /\ [][Next]_vars

OnlyTheListGoes == faults \cap {"unlisted", "unchosen"} = {}

NothingGoesWithNoControl == "noControl" \notin faults

NothingGoesAfterStop == "afterStop" \notin faults

AnOldListRemovesNothing == "old" \notin faults

AnOpenAppKeepsItsFiles == "busy" \notin faults

PersonalFilesNeedATap == "untapped" \notin faults

=============================================================================

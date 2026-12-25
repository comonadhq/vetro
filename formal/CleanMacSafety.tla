--------------------------- MODULE CleanMacSafety ---------------------------
EXTENDS Integers, FiniteSets

CONSTANTS Lifetime, MaxScans

Items == {"cache", "photo", "trash"}
MadeAgain == {"cache"}
Personal == Items \ MadeAgain

NoFile == 0
FirstFile == 1
NewFile == 2
Files == {FirstFile, NewFile}

NoUse == <<"none", "none">>
Uses == ({"app", "tool"} \X MadeAgain) \cup ({"program"} \X Items)

VARIABLES
    phase,
    scan,
    age,
    listed,
    choice,
    asked,
    confirmed,
    control,
    grant,
    stopped,
    use,
    file,
    seen,
    memory,
    tapped,
    removed,
    faults

phone == <<listed, choice, asked, seen, memory, tapped>>

mac == <<confirmed, grant, stopped, removed>>

world == <<control, use, file>>

vars == <<phase, scan, age, phone, mac, world, faults>>

TypeOK ==
    /\ phase \in {"idle", "scanning", "ready", "cleaning", "done"}
    /\ scan \in 0..MaxScans
    /\ age \in 0..Lifetime
    /\ listed \subseteq Items
    /\ choice \subseteq listed
    /\ asked \subseteq listed
    /\ confirmed \subseteq Items
    /\ control \in BOOLEAN
    /\ grant \in BOOLEAN
    /\ stopped \in BOOLEAN
    /\ use \in Uses \cup {NoUse}
    /\ file \in [Personal -> Files]
    /\ seen \in [Personal -> Files \cup {NoFile}]
    /\ memory \in [Personal -> Files \cup {NoFile}]
    /\ tapped \in [Personal -> Files \cup {NoFile}]
    /\ removed \subseteq Items
    /\ faults \subseteq {"unlisted", "unchosen", "noControl", "afterStop", "old", "app", "program", "tool",
                         "different", "untapped", "oldTap"}

Nothing == [own \in Personal |-> NoFile]

Init ==
    /\ phase = "idle"
    /\ scan = 0
    /\ age = 0
    /\ listed = {}
    /\ choice = {}
    /\ asked = {}
    /\ confirmed = {}
    /\ control = TRUE
    /\ grant = FALSE
    /\ stopped = FALSE
    /\ use = NoUse
    /\ file = [own \in Personal |-> FirstFile]
    /\ seen = Nothing
    /\ memory = Nothing
    /\ tapped = Nothing
    /\ removed = {}
    /\ faults = {}

IsUsed(item) == use[2] = item

IsDifferent(item) == item \in Personal /\ seen[item] # file[item]

Remembered ==
    [own \in Personal |->
        IF own \notin listed THEN memory[own] ELSE IF own \in choice THEN seen[own] ELSE NoFile]

StartScan ==
    /\ phase \in {"idle", "ready", "done"}
    /\ control
    /\ scan < MaxScans
    /\ phase' = "scanning"
    /\ scan' = scan + 1
    /\ age' = 0
    /\ listed' = {}
    /\ choice' = {}
    /\ asked' = {}
    /\ seen' = Nothing
    /\ memory' = Remembered
    /\ UNCHANGED <<tapped, mac, world, faults>>

ListItem(item) ==
    /\ phase = "scanning"
    /\ item \notin listed \cup removed
    /\ ~IsUsed(item)
    /\ listed' = listed \cup {item}
    /\ seen' = [own \in Personal |-> IF own = item THEN file[own] ELSE seen[own]]
    /\ memory' = [own \in Personal |-> IF own = item THEN NoFile ELSE memory[own]]
    /\ choice' = choice
        \cup ({item} \cap MadeAgain)
        \cup {own \in {item} \cap Personal : memory[own] = file[own]}
    /\ LET on == (choice' \ choice) \cap Personal IN
        faults' = faults
            \cup (IF \E own \in on : tapped[own] = NoFile THEN {"untapped"} ELSE {})
            \cup (IF \E own \in on : tapped[own] \notin {NoFile, file[own]} THEN {"oldTap"} ELSE {})
    /\ UNCHANGED <<phase, scan, age, asked, tapped, mac, world>>

FinishScan ==
    /\ phase = "scanning"
    /\ phase' = "ready"
    /\ stopped' = FALSE
    /\ UNCHANGED <<scan, age, phone, confirmed, grant, removed, world, faults>>

Choose(item) ==
    /\ phase \in {"scanning", "ready"}
    /\ asked = {}
    /\ item \in listed
    /\ choice' = IF item \in choice THEN choice \ {item} ELSE choice \cup {item}
    /\ tapped' = [own \in Personal |->
        IF own # item THEN tapped[own] ELSE IF own \in choice THEN NoFile ELSE seen[own]]
    /\ UNCHANGED <<phase, scan, age, listed, asked, seen, memory, mac, world, faults>>

DeleteInScan ==
    /\ phase = "scanning"
    /\ control
    /\ asked = {}
    /\ choice # {}
    /\ asked' = choice
    /\ stopped' = TRUE
    /\ UNCHANGED <<phase, scan, age, listed, choice, seen, memory, tapped, confirmed, grant, removed, world, faults>>

Confirm ==
    /\ phase = "ready"
    /\ control
    /\ age < Lifetime
    /\ choice # {}
    /\ asked' = IF asked = {} THEN choice ELSE asked
    /\ confirmed' = asked'
    /\ grant' = TRUE
    /\ phase' = "cleaning"
    /\ age' = 0
    /\ faults' = IF age >= Lifetime THEN faults \cup {"old"} ELSE faults
    /\ UNCHANGED <<scan, listed, choice, seen, memory, tapped, stopped, removed, world>>

RemoveItem(item) ==
    /\ phase = "cleaning"
    /\ item \in confirmed \ removed
    /\ grant
    /\ ~stopped
    /\ use # <<"app", item>>
    /\ use # <<"program", item>>
    /\ use # <<"tool", item>>
    /\ ~IsDifferent(item)
    /\ removed' = removed \cup {item}
    /\ faults' = faults
        \cup (IF item \in listed THEN {} ELSE {"unlisted"})
        \cup (IF item \in asked THEN {} ELSE {"unchosen"})
        \cup (IF control /\ grant THEN {} ELSE {"noControl"})
        \cup (IF stopped THEN {"afterStop"} ELSE {})
        \cup (IF IsUsed(item) THEN {use[1]} ELSE {})
        \cup (IF IsDifferent(item) THEN {"different"} ELSE {})
    /\ UNCHANGED <<phase, scan, age, phone, confirmed, grant, stopped, world>>

EndClean ==
    /\ phase = "cleaning"
    /\ \/ stopped
       \/ ~grant
       \/ \A item \in confirmed \ removed : IsUsed(item) \/ IsDifferent(item)
    /\ phase' = "done"
    /\ stopped' = FALSE
    /\ grant' = FALSE
    /\ listed' = {}
    /\ choice' = {}
    /\ asked' = {}
    /\ confirmed' = {}
    /\ seen' = Nothing
    /\ memory' = IF grant THEN Remembered ELSE Nothing
    /\ UNCHANGED <<scan, age, tapped, removed, world, faults>>

Stop ==
    /\ phase \in {"scanning", "cleaning"}
    /\ stopped' = TRUE
    /\ UNCHANGED <<phase, scan, age, phone, confirmed, grant, removed, world, faults>>

LoseControl ==
    /\ control
    /\ control' = FALSE
    /\ grant' = FALSE
    /\ phase' = IF phase = "cleaning" THEN phase ELSE "idle"
    /\ age' = 0
    /\ listed' = IF phase = "cleaning" THEN listed ELSE {}
    /\ choice' = IF phase = "cleaning" THEN choice ELSE {}
    /\ asked' = IF phase = "cleaning" THEN asked ELSE {}
    /\ seen' = IF phase = "cleaning" THEN seen ELSE Nothing
    /\ stopped' = IF phase = "cleaning" THEN stopped ELSE FALSE
    /\ memory' = Nothing
    /\ tapped' = Nothing
    /\ UNCHANGED <<scan, confirmed, use, file, removed, faults>>

RegainControl ==
    /\ ~control
    /\ control' = TRUE
    /\ UNCHANGED <<phase, scan, age, phone, mac, use, file, faults>>

StartUse(next) ==
    /\ use = NoUse
    /\ next[2] \notin removed
    /\ use' = next
    /\ UNCHANGED <<phase, scan, age, phone, mac, control, file, faults>>

EndUse ==
    /\ use # NoUse
    /\ use' = NoUse
    /\ UNCHANGED <<phase, scan, age, phone, mac, control, file, faults>>

ChangeItem(own) ==
    /\ \A other \in Personal : file[other] = FirstFile
    /\ file' = [file EXCEPT ![own] = NewFile]
    /\ removed' = removed \ {own}
    /\ UNCHANGED <<phase, scan, age, phone, confirmed, grant, stopped, control, use, faults>>

PassTime ==
    /\ phase = "ready"
    /\ age < Lifetime
    /\ age' = age + 1
    /\ UNCHANGED <<phase, scan, phone, mac, world, faults>>

Next ==
    \/ StartScan
    \/ \E item \in Items : ListItem(item)
    \/ FinishScan
    \/ \E item \in Items : Choose(item)
    \/ DeleteInScan
    \/ Confirm
    \/ \E item \in Items : RemoveItem(item)
    \/ EndClean
    \/ Stop
    \/ LoseControl
    \/ RegainControl
    \/ \E next \in Uses : StartUse(next)
    \/ EndUse
    \/ \E own \in Personal : ChangeItem(own)
    \/ PassTime

Spec == Init /\ [][Next]_vars

OnlyTheListGoes == asked \subseteq choice /\ faults \cap {"unlisted", "unchosen"} = {}

NothingGoesWithNoControl == "noControl" \notin faults

NothingGoesAfterStop == "afterStop" \notin faults

AnOldListRemovesNothing == "old" \notin faults

AnOpenAppKeepsItsFiles == "app" \notin faults

PersonalFilesNeedATap == "untapped" \notin faults

ARunningProgramKeepsItsItem == "program" \notin faults

ABuildToolKeepsItsCaches == "tool" \notin faults

AChangedPersonalItemStays == "different" \notin faults

AnOldTapSelectsNothingNew == "oldTap" \notin faults

=============================================================================

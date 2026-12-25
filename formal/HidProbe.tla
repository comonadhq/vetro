---- MODULE HidProbe ----
EXTENDS Integers

VARIABLES mayRun, control, row, part, cells, finished, device, key, wasPressed,
    isThere, wasBlind

vars == <<mayRun, control, row, part, cells, finished, device, key, wasPressed, isThere, wasBlind>>

Parts == {1, 2}
NoCells == [p \in Parts |-> "empty"]

TypeOK ==
    /\ mayRun \in BOOLEAN
    /\ control \in {"open", "passed", "failed"}
    /\ row \in {"control", "other"}
    /\ part \in {0, 1, 2}
    /\ cells \in [Parts -> {"empty", "cause", "good", "bad"}]
    /\ finished \subseteq Parts
    /\ device \in BOOLEAN
    /\ key \in {"up", "down"}
    /\ wasPressed \in BOOLEAN
    /\ isThere \in BOOLEAN
    /\ wasBlind \in BOOLEAN

Init ==
    /\ mayRun \in BOOLEAN
    /\ control = "open"
    /\ row = "control"
    /\ part = 0
    /\ cells = NoCells
    /\ finished = {}
    /\ device = FALSE
    /\ key = "up"
    /\ wasPressed = FALSE
    /\ isThere = FALSE
    /\ wasBlind = FALSE

TargetChanges ==
    /\ isThere' = ~isThere
    /\ UNCHANGED <<mayRun, control, row, part, cells, finished, device, key, wasPressed, wasBlind>>

ChooseOtherRow ==
    /\ part = 0
    /\ row = "control"
    /\ LET isTooEarly == control # "passed"
       IN ~isTooEarly
    /\ row' = "other"
    /\ cells' = NoCells
    /\ finished' = {}
    /\ UNCHANGED <<mayRun, control, part, device, key, wasPressed, isThere, wasBlind>>

StartPart ==
    /\ part = 0
    /\ mayRun
    /\ part' \in Parts
    /\ UNCHANGED <<mayRun, control, row, cells, finished, device, key, wasPressed, isThere, wasBlind>>

OpenDevice ==
    /\ part # 0
    /\ ~device
    /\ ~wasPressed
    /\ device' = TRUE
    /\ UNCHANGED <<mayRun, control, row, part, cells, finished, key, wasPressed, isThere, wasBlind>>

PressKey ==
    /\ device
    /\ ~wasPressed
    /\ isThere
    /\ key' \in {"up", "down"}
    /\ wasPressed' = TRUE
    /\ wasBlind' = ~isThere
    /\ UNCHANGED <<mayRun, control, row, part, cells, finished, device, isThere>>

CloseWithNoKey ==
    /\ device
    /\ ~wasPressed
    /\ ~isThere
    /\ device' = FALSE
    /\ UNCHANGED <<mayRun, control, row, part, cells, finished, key, wasPressed, isThere, wasBlind>>

ReleaseAndClose ==
    /\ device
    /\ wasPressed
    /\ key' = "up"
    /\ device' = FALSE
    /\ UNCHANGED <<mayRun, control, row, part, cells, finished, wasPressed, isThere, wasBlind>>

ControlOf(newCells) ==
    IF \E p \in Parts : newCells[p] \in {"empty", "cause"} THEN "open"
    ELSE IF \A p \in Parts : newCells[p] = "good" THEN "passed"
    ELSE "failed"

FinishPart ==
    /\ part # 0
    /\ wasPressed
    /\ ~device
    /\ cells' \in {[cells EXCEPT ![part] = result] : result \in {"good", "bad"}}
    /\ finished' = finished \cup {part}
    /\ control' = IF row = "control" THEN ControlOf(cells') ELSE control
    /\ part' = 0
    /\ wasPressed' = FALSE
    /\ UNCHANGED <<mayRun, row, device, key, isThere, wasBlind>>

GiveCause ==
    /\ part # 0
    /\ ~wasPressed
    /\ ~device
    /\ cells' = [cells EXCEPT ![part] = IF part \in finished THEN cells[part] ELSE "cause"]
    /\ part' = 0
    /\ UNCHANGED <<mayRun, control, row, finished, device, key, wasPressed, isThere, wasBlind>>

Next ==
    \/ TargetChanges
    \/ ChooseOtherRow
    \/ StartPart
    \/ OpenDevice
    \/ PressKey
    \/ CloseWithNoKey
    \/ ReleaseAndClose
    \/ FinishPart
    \/ GiveCause
    \/ UNCHANGED vars

Spec == Init /\ [][Next]_vars

NoDeviceWithoutTheRight == device => mayRun

NoOtherRowBeforeTheControl == row = "other" => control = "passed"

NoKeyStaysDown == ~device => key = "up"

NoDeviceBetweenParts == part = 0 => ~device

NoKeyWithoutItsTarget == ~wasBlind

AFinishedPartStays == \A p \in finished : cells[p] \in {"good", "bad"}
====

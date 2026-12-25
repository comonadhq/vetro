---- MODULE HidProbe ----
VARIABLES mayRun, control, row, device, key, wasPressed

vars == <<mayRun, control, row, device, key, wasPressed>>

TypeOK ==
    /\ mayRun \in BOOLEAN
    /\ control \in {"open", "passed", "failed"}
    /\ row \in {"none", "control", "other"}
    /\ device \in BOOLEAN
    /\ key \in {"up", "down"}
    /\ wasPressed \in BOOLEAN

Init ==
    /\ mayRun \in BOOLEAN
    /\ control = "open"
    /\ row = "none"
    /\ device = FALSE
    /\ key = "up"
    /\ wasPressed = FALSE

StartRow ==
    /\ row = "none"
    /\ mayRun
    /\ row' \in {"control", "other"}
    /\ LET isTooEarly == row' = "other" /\ control # "passed"
       IN ~isTooEarly
    /\ UNCHANGED <<mayRun, control, device, key, wasPressed>>

OpenDevice ==
    /\ row # "none"
    /\ ~device
    /\ ~wasPressed
    /\ device' = TRUE
    /\ UNCHANGED <<mayRun, control, row, key, wasPressed>>

PressKey ==
    /\ device
    /\ ~wasPressed
    /\ key' \in {"up", "down"}
    /\ wasPressed' = TRUE
    /\ UNCHANGED <<mayRun, control, row, device>>

ReleaseAndClose ==
    /\ device
    /\ wasPressed
    /\ key' = "up"
    /\ device' = FALSE
    /\ UNCHANGED <<mayRun, control, row, wasPressed>>

FinishRow ==
    /\ row # "none"
    /\ wasPressed
    /\ ~device
    /\ row' = "none"
    /\ wasPressed' = FALSE
    /\ control' \in IF row = "control" THEN {"passed", "failed"} ELSE {control}
    /\ UNCHANGED <<mayRun, device, key>>

Next ==
    \/ StartRow
    \/ OpenDevice
    \/ PressKey
    \/ ReleaseAndClose
    \/ FinishRow
    \/ UNCHANGED vars

Spec == Init /\ [][Next]_vars

NoDeviceWithoutTheRight == device => mayRun

NoOtherRowBeforeTheControl == row = "other" => control = "passed"

NoKeyStaysDown == ~device => key = "up"

NoDeviceBetweenRows == row = "none" => ~device
====

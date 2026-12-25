---- MODULE FailedTestFilm ----
VARIABLES
    stage,
    tests,
    disk,
    kept

vars == <<stage, tests, disk, kept>>

TypeOK ==
    /\ stage \in {"built", "tested", "uploaded", "freed"}
    /\ tests \in {"none", "passed", "failed"}
    /\ disk \in BOOLEAN
    /\ kept \in BOOLEAN

Init ==
    /\ stage = "built"
    /\ tests = "none"
    /\ disk = FALSE
    /\ kept = FALSE

RunTests ==
    /\ stage = "built"
    /\ tests' \in {"passed", "failed"}
    /\ disk' = TRUE
    /\ stage' = "tested"
    /\ UNCHANGED kept

UploadFilm ==
    /\ stage = "tested"
    /\ kept' = (tests = "failed")
    /\ stage' = "uploaded"
    /\ UNCHANGED <<tests, disk>>

FreeSpace ==
    /\ stage = "uploaded"
    /\ disk' = FALSE
    /\ stage' = "freed"
    /\ UNCHANGED <<tests, kept>>

End ==
    /\ stage = "freed"
    /\ UNCHANGED vars

Next == RunTests \/ UploadFilm \/ FreeSpace \/ End

Spec == Init /\ [][Next]_vars

AFailedTestKeepsItsFilm == stage = "freed" /\ tests = "failed" => kept
APassedRunKeepsNothing == tests # "failed" => ~kept
TheDiskIsFreeAtTheEnd == stage = "freed" => ~disk
====

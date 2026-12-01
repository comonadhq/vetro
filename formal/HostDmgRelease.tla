---- MODULE HostDmgRelease ----
EXTENDS Naturals

VARIABLES
    stage,
    signed,
    hardenedRuntime,
    timestamped,
    notarized,
    checksumWritten

vars == <<stage, signed, hardenedRuntime, timestamped, notarized, checksumWritten>>

TypeOK ==
    /\ stage \in {"init", "archived", "packaged", "notarized", "rejected"}
    /\ signed \in BOOLEAN
    /\ hardenedRuntime \in BOOLEAN
    /\ timestamped \in BOOLEAN
    /\ notarized \in BOOLEAN
    /\ checksumWritten \in BOOLEAN

Init ==
    /\ stage = "init"
    /\ signed = FALSE
    /\ hardenedRuntime = FALSE
    /\ timestamped = FALSE
    /\ notarized = FALSE
    /\ checksumWritten = FALSE

ArchiveSigned ==
    /\ stage = "init"
    /\ stage' = "archived"
    /\ signed' = TRUE
    /\ hardenedRuntime' = TRUE
    /\ timestamped' = TRUE
    /\ UNCHANGED <<notarized, checksumWritten>>

ArchiveUnsigned ==
    /\ stage = "init"
    /\ stage' = "archived"
    /\ signed' = FALSE
    /\ hardenedRuntime' = TRUE
    /\ timestamped' = FALSE
    /\ UNCHANGED <<notarized, checksumWritten>>

PackageDmg ==
    /\ stage = "archived"
    /\ stage' = "packaged"
    /\ checksumWritten' = TRUE
    /\ UNCHANGED <<signed, hardenedRuntime, timestamped, notarized>>

NotarizeDmg ==
    /\ stage = "packaged"
    /\ LET canNotarize == (signed /\ hardenedRuntime /\ timestamped)
       IN /\ canNotarize = TRUE
          /\ stage' = "notarized"
          /\ notarized' = TRUE
    /\ UNCHANGED <<signed, hardenedRuntime, timestamped, checksumWritten>>

RejectUnsignedNotarize ==
    /\ stage = "packaged"
    /\ ~signed
    /\ stage' = "rejected"
    /\ UNCHANGED <<signed, hardenedRuntime, timestamped, notarized, checksumWritten>>

Stutter == UNCHANGED vars

Next ==
    \/ ArchiveSigned
    \/ ArchiveUnsigned
    \/ PackageDmg
    \/ NotarizeDmg
    \/ RejectUnsignedNotarize
    \/ Stutter

Spec == Init /\ [][Next]_vars

NotarizedRequiresSignedHardened ==
    notarized => (signed /\ hardenedRuntime /\ timestamped)

PackagedHasChecksum ==
    stage \in {"packaged", "notarized"} => checksumWritten

====

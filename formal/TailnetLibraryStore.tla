---- MODULE TailnetLibraryStore ----
EXTENDS Integers

VARIABLES
    stage,
    store,
    library,
    builds,
    newChecksum

vars == <<stage, store, library, builds, newChecksum>>

Content == {"none", "committed", "other"}

TypeOK ==
    /\ stage \in {"start", "fetched", "checked", "used", "setUp", "failed"}
    /\ store \in Content
    /\ library \in Content \cup {"twoResults"}
    /\ builds \in 0..2
    /\ newChecksum \in Content

Init ==
    /\ stage = "start"
    /\ store \in Content
    /\ library = "none"
    /\ builds = 0
    /\ newChecksum = "none"

RestoreLibrary ==
    /\ stage = "start"
    /\ store # "none"
    /\ library' = store
    /\ stage' = "fetched"
    /\ UNCHANGED <<store, builds, newChecksum>>

BuildLibrary ==
    /\ stage = "start"
    /\ store = "none"
    /\ library' \in {"committed", "other", "twoResults"}
    /\ builds' = builds + 1
    /\ stage' = "fetched"
    /\ UNCHANGED <<store, newChecksum>>

CheckLibrary ==
    /\ stage = "fetched"
    /\ stage' = IF library = "committed" THEN "checked" ELSE "failed"
    /\ newChecksum' = IF library = "other" /\ builds > 0 THEN library ELSE "none"
    /\ UNCHANGED <<store, library, builds>>

UseLibrary ==
    /\ stage = "checked"
    /\ stage' = "used"
    /\ UNCHANGED <<store, library, builds, newChecksum>>

SetUpXcodeCloud ==
    /\ stage = "used"
    /\ stage' = "setUp"
    /\ builds' = IF library = "committed" THEN builds ELSE builds + 1
    /\ UNCHANGED <<store, library, newChecksum>>

SaveLibrary ==
    /\ stage = "checked"
    /\ store = "none"
    /\ store' = library
    /\ UNCHANGED <<stage, library, builds, newChecksum>>

ReplaceStoredLibrary ==
    /\ store' \in Content
    /\ UNCHANGED <<stage, library, builds, newChecksum>>

NextJob ==
    /\ stage \in {"used", "setUp", "failed"}
    /\ stage' = "start"
    /\ library' = "none"
    /\ builds' = 0
    /\ newChecksum' = "none"
    /\ UNCHANGED store

Next ==
    \/ RestoreLibrary
    \/ BuildLibrary
    \/ CheckLibrary
    \/ UseLibrary
    \/ SetUpXcodeCloud
    \/ SaveLibrary
    \/ ReplaceStoredLibrary
    \/ NextJob

Spec == Init /\ [][Next]_vars

UsesOnlyTheCommittedLibrary ==
    stage \in {"checked", "used", "setUp"} => library = "committed"

AFailedJobHasNoCommittedLibrary ==
    stage = "failed" => library # "committed"

OneBuildForEachJob ==
    builds <= 1

ANewChecksumNamesABuiltLibrary ==
    newChecksum # "none" => library = newChecksum /\ builds > 0

AnEqualBuildGetsAChecksum ==
    stage = "failed" /\ builds > 0 /\ library = "other" => newChecksum = library

====

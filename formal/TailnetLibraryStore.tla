---- MODULE TailnetLibraryStore ----
EXTENDS Integers

VARIABLES
    stage,
    store,
    library,
    builds

vars == <<stage, store, library, builds>>

Content == {"none", "committed", "other"}

TypeOK ==
    /\ stage \in {"start", "fetched", "checked", "used", "setUp", "failed"}
    /\ store \in Content
    /\ library \in Content
    /\ builds \in 0..2

Init ==
    /\ stage = "start"
    /\ store \in Content
    /\ library = "none"
    /\ builds = 0

RestoreLibrary ==
    /\ stage = "start"
    /\ store # "none"
    /\ library' = store
    /\ stage' = "fetched"
    /\ UNCHANGED <<store, builds>>

BuildLibrary ==
    /\ stage = "start"
    /\ store = "none"
    /\ library' \in {"committed", "other"}
    /\ builds' = builds + 1
    /\ stage' = "fetched"
    /\ UNCHANGED store

CheckLibrary ==
    /\ stage = "fetched"
    /\ stage' = IF library = "committed" THEN "checked" ELSE "failed"
    /\ UNCHANGED <<store, library, builds>>

UseLibrary ==
    /\ stage = "checked"
    /\ stage' = "used"
    /\ UNCHANGED <<store, library, builds>>

SetUpXcodeCloud ==
    /\ stage = "used"
    /\ stage' = "setUp"
    /\ builds' = IF library = "committed" THEN builds ELSE builds + 1
    /\ UNCHANGED <<store, library>>

SaveLibrary ==
    /\ stage = "checked"
    /\ store = "none"
    /\ store' = library
    /\ UNCHANGED <<stage, library, builds>>

ReplaceStoredLibrary ==
    /\ store' \in Content
    /\ UNCHANGED <<stage, library, builds>>

NextJob ==
    /\ stage \in {"used", "setUp", "failed"}
    /\ stage' = "start"
    /\ library' = "none"
    /\ builds' = 0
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
    stage = "failed" => library = "other"

OneBuildForEachJob ==
    builds <= 1

====

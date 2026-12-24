---- MODULE TailnetLibraryStore ----

VARIABLES
    stage,
    store,
    library

vars == <<stage, store, library>>

Content == {"none", "committed", "other"}

TypeOK ==
    /\ stage \in {"start", "fetched", "checked", "used", "failed"}
    /\ store \in Content
    /\ library \in Content

Init ==
    /\ stage = "start"
    /\ store \in Content
    /\ library = "none"

RestoreLibrary ==
    /\ stage = "start"
    /\ store # "none"
    /\ library' = store
    /\ stage' = "fetched"
    /\ UNCHANGED store

BuildLibrary ==
    /\ stage = "start"
    /\ store = "none"
    /\ library' \in {"committed", "other"}
    /\ stage' = "fetched"
    /\ UNCHANGED store

CheckLibrary ==
    /\ stage = "fetched"
    /\ stage' = IF library = "committed" THEN "checked" ELSE "failed"
    /\ UNCHANGED <<store, library>>

UseLibrary ==
    /\ stage = "checked"
    /\ stage' = "used"
    /\ UNCHANGED <<store, library>>

SaveLibrary ==
    /\ stage = "checked"
    /\ store = "none"
    /\ store' = library
    /\ UNCHANGED <<stage, library>>

ReplaceStoredLibrary ==
    /\ store' \in Content
    /\ UNCHANGED <<stage, library>>

NextJob ==
    /\ stage \in {"used", "failed"}
    /\ stage' = "start"
    /\ library' = "none"
    /\ UNCHANGED store

Next ==
    \/ RestoreLibrary
    \/ BuildLibrary
    \/ CheckLibrary
    \/ UseLibrary
    \/ SaveLibrary
    \/ ReplaceStoredLibrary
    \/ NextJob

Spec == Init /\ [][Next]_vars

UsesOnlyTheCommittedLibrary ==
    stage \in {"checked", "used"} => library = "committed"

AFailedJobHasNoCommittedLibrary ==
    stage = "failed" => library = "other"

====

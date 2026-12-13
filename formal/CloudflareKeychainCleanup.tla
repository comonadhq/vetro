---- MODULE CloudflareKeychainCleanup ----
VARIABLES paired, routes, creds, removing, phase, mustKeep
vars == <<paired, routes, creds, removing, phase, mustKeep>>

Hosts == {"h1", "h2"}
Names == {"a", "b"}

ActiveNames(p) == UNION {routes[h] : h \in p}

Init ==
    /\ paired \in SUBSET Hosts
    /\ routes \in [Hosts -> SUBSET Names]
    /\ creds \in SUBSET ActiveNames(paired)
    /\ removing = "none"
    /\ phase = "idle"
    /\ mustKeep = creds

SaveCredential ==
    /\ phase = "idle"
    /\ \E n \in ActiveNames(paired) :
        /\ creds' = creds \cup {n}
        /\ mustKeep' = mustKeep \cup {n}
        /\ UNCHANGED <<paired, routes, removing, phase>>

BeginRemoveHost ==
    /\ phase = "idle"
    /\ \E h \in paired :
        /\ removing' = h
        /\ phase' = "clearing"
        /\ UNCHANGED <<paired, routes, creds, mustKeep>>

RemoveAbsentHost ==
    /\ phase = "idle"
    /\ \E h \in Hosts \ paired :
        /\ UNCHANGED vars

ClearOrphanedSuccess ==
    /\ phase = "clearing"
    /\ removing \in paired
    /\ LET remaining == paired \ {removing}
           orphaned == routes[removing] \ ActiveNames(remaining)
       IN  /\ creds' = creds \ orphaned
           /\ mustKeep' = mustKeep \cap ActiveNames(remaining)
           /\ phase' = "cleared"
           /\ UNCHANGED <<paired, routes, removing>>

ClearOrphanedFail ==
    /\ phase = "clearing"
    /\ removing \in paired
    /\ removing' = "none"
    /\ phase' = "idle"
    /\ UNCHANGED <<paired, routes, creds, mustKeep>>

DeleteHostSuccess ==
    /\ phase = "cleared"
    /\ removing \in paired
    /\ paired' = paired \ {removing}
    /\ removing' = "none"
    /\ phase' = "idle"
    /\ UNCHANGED <<routes, creds, mustKeep>>

DeleteHostFail ==
    /\ phase = "cleared"
    /\ removing \in paired
    /\ removing' = "none"
    /\ phase' = "idle"
    /\ UNCHANGED <<paired, routes, creds, mustKeep>>

Next ==
    \/ SaveCredential
    \/ BeginRemoveHost
    \/ RemoveAbsentHost
    \/ ClearOrphanedSuccess
    \/ ClearOrphanedFail
    \/ DeleteHostSuccess
    \/ DeleteHostFail
    \/ UNCHANGED vars

Spec == Init /\ [][Next]_vars

TypeOK ==
    /\ paired \in SUBSET Hosts
    /\ routes \in [Hosts -> SUBSET Names]
    /\ creds \in SUBSET Names
    /\ removing \in Hosts \cup {"none"}
    /\ phase \in {"idle", "clearing", "cleared"}
    /\ mustKeep \in SUBSET Names

ActiveCredentialsPreserved == mustKeep \subseteq creds

NoOrphanedCredentialAtRest ==
    phase = "idle" => creds \subseteq ActiveNames(paired)
====

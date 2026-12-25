---- MODULE HostProfile ----
VARIABLES purpose, profile, hasKeychainRule, stage, signer, ran

vars == <<purpose, profile, hasKeychainRule, stage, signer, ran>>

TypeOK ==
    /\ purpose \in {"release", "test"}
    /\ profile \in {"none", "good", "bad"}
    /\ hasKeychainRule \in BOOLEAN
    /\ stage \in {"start", "checked", "built", "signed", "started", "published", "kept", "refused"}
    /\ signer \in {"nobody", "release", "older"}
    /\ ran \in BOOLEAN

Init ==
    /\ purpose \in {"release", "test"}
    /\ profile \in {"none", "good", "bad"}
    /\ purpose = "release" => profile = "none"
    /\ purpose = "test" => profile # "none"
    /\ hasKeychainRule \in BOOLEAN
    /\ stage = "start"
    /\ signer = "nobody"
    /\ ran = FALSE

CheckProfile ==
    /\ stage = "start"
    /\ LET isRefused == profile = "bad"
       IN stage' = IF isRefused THEN "refused" ELSE "checked"
    /\ UNCHANGED <<purpose, profile, hasKeychainRule, signer, ran>>

BuildApp ==
    /\ stage = "checked"
    /\ LET losesPairings == profile # "none" /\ ~hasKeychainRule
       IN stage' = IF losesPairings THEN "refused" ELSE "built"
    /\ UNCHANGED <<purpose, profile, hasKeychainRule, signer, ran>>

SignApp ==
    /\ stage = "built"
    /\ signer' \in {"release", "older"}
    /\ LET isRefused == profile # "none" /\ signer' # "release"
       IN stage' = IF isRefused THEN "refused" ELSE "signed"
    /\ UNCHANGED <<purpose, profile, hasKeychainRule, ran>>

StartApp ==
    /\ stage = "signed"
    /\ ran' \in BOOLEAN
    /\ stage' = IF ran' THEN "started" ELSE "refused"
    /\ UNCHANGED <<purpose, profile, hasKeychainRule, signer>>

Finish ==
    /\ stage = "started"
    /\ stage' = IF purpose = "release" THEN "published" ELSE "kept"
    /\ UNCHANGED <<purpose, profile, hasKeychainRule, signer, ran>>

Next == CheckProfile \/ BuildApp \/ SignApp \/ StartApp \/ Finish \/ UNCHANGED vars

Spec == Init /\ [][Next]_vars

IsSigned == stage \in {"signed", "started", "published", "kept"}

ABadProfileIsNeverSigned == IsSigned => profile # "bad"

AProfileNeverLosesAPairing == IsSigned /\ profile # "none" => hasKeychainRule

TheProfileListsTheSigner == IsSigned /\ profile # "none" => signer = "release"

OnlyAnAppThatRanLeaves == stage \in {"published", "kept"} => ran

NoReleaseHasAProfile == stage = "published" => profile = "none"
====
